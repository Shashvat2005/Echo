use super::*;
use std::io::{Seek, SeekFrom};
use zip::{CompressionMethod, ZipArchive, ZipWriter, write::SimpleFileOptions};

const MANIFEST: &str = "Echo/manifest.json";
const GUIDE: &str = "Echo/RESTORE.md";
const SOURCE: &str = "Project/";
const MARGIN: u64 = 8 * 1024 * 1024;

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Manifest {
    format: u32,
    name: String,
    date: String,
    original: u64,
    excluded: u64,
    source_only: bool,
    root_mode: u32,
    components: Vec<Component>,
    warnings: BTreeSet<String>,
    inventory: Vec<Item>,
    guide_hash: String,
}
#[derive(Serialize, Deserialize)]
struct Component {
    path: String,
    technologies: BTreeSet<String>,
    versions: BTreeSet<String>,
    commands: Vec<String>,
}
fn guide(components: &[Component], warnings: &BTreeSet<String>) -> String {
    let mut s = String::from(
        "# Restore this project\n\nProject/ contains the preserved files. Check the source and local settings first. Install the matching SDKs. Review each command in its component folder before running it. Installation may run scripts. Echo never runs these commands. Activate the new Python environment before using pip.\n",
    );
    for w in warnings {
        s.push_str(&format!("\n- {w}"));
    }
    for c in components {
        s.push_str(&format!(
            "\n\n## {}\n\n{}\n",
            if c.path.is_empty() {
                "Project"
            } else {
                &c.path
            },
            c.technologies
                .iter()
                .cloned()
                .collect::<Vec<_>>()
                .join(", ")
        ));
        for version in &c.versions {
            s.push_str(&format!("\n- {version}"));
        }
        for cmd in &c.commands {
            s.push_str(&format!("\n- `{cmd}`"));
        }
    }
    s
}
pub(super) fn date() -> String {
    time::OffsetDateTime::now_utc().date().to_string()
}
pub(super) fn space(path: &Path, need: u64) -> Result<()> {
    ensure!(
        fs2::available_space(path)? >= need.saturating_add(MARGIN),
        "Not enough free space at the destination"
    );
    Ok(())
}
pub(super) fn bound(tree: &Tree) -> u64 {
    let n = tree.total - tree.excluded;
    n + n / 100
        + tree
            .items
            .iter()
            .map(|f| 1024 + f.path.len() as u64 * 5)
            .sum::<u64>()
        + 1024 * 1024
}
fn pump(mut r: impl Read, mut w: impl Write, size: u64) -> Result<String> {
    let mut h = blake3::Hasher::new();
    let mut buf = vec![0; size.clamp(1, 262144) as usize];
    let mut remaining = size;
    while remaining > 0 {
        check()?;
        let n = (remaining as usize).min(buf.len());
        r.read_exact(&mut buf[..n])?;
        h.update(&buf[..n]);
        w.write_all(&buf[..n])?;
        remaining -= n as u64;
        progress().read += n as u64;
    }
    ensure!(r.read(&mut [0])? == 0, "Unexpected file size");
    Ok(h.finalize().to_hex().to_string())
}
pub(super) fn source(tree: &Tree, i: &Item) -> Result<File> {
    let path = tree.root.join(i.copy_from.as_ref().unwrap_or(&i.path));
    let name = text(&path)?;
    for p in path.ancestors().take_while(|p| *p != tree.root) {
        ensure!(
            !files::invalid(&fs::symlink_metadata(p)?, true),
            "Linked or unavailable source"
        );
    }
    let f = files::open(name)?;
    let m = f.metadata()?;
    ensure!(
        m.is_file() && files::details(name, &m, Some(&f))?.stamp == i.stamp,
        "Source changed. Start again."
    );
    Ok(f)
}
pub(super) fn digest(tree: &Tree, i: &Item) -> Result<String> {
    pump(source(tree, i)?, std::io::sink(), i.size)
}
pub(super) fn unchanged(tree: &Tree, rehash: bool) -> Result<()> {
    stage("Rechecking original files", tree.items.len() as u64);
    let fresh = inventory(&tree.root, tree.projects.clone(), true, tree.copy_links)?;
    ensure!(
        tree.surrounding == fresh.surrounding && (tree.blocked || !fresh.blocked),
        "Project context changed. Review the project again."
    );
    ensure!(
        fresh.identity == tree.identity
            && tree.root_stamp == fresh.root_stamp
            && fresh.items.len() == tree.items.len(),
        "Source tree changed"
    );
    for (a, b) in tree.items.iter().zip(&fresh.items) {
        check()?;
        ensure!(
            a.path == b.path
                && a.stamp == b.stamp
                && a.copy_from == b.copy_from
                && a.link_stamp == b.link_stamp
                && a.mode == b.mode
                && a.directory == b.directory
                && a.metadata_loss == b.metadata_loss,
            "Source changed. Review the project again."
        );
        if rehash && !a.directory {
            ensure!(
                a.hash.as_ref() == Some(&digest(tree, a)?),
                "Source checksum changed"
            );
        }
        progress().done += 1;
    }
    Ok(())
}

pub(super) fn create(
    db: &Connection,
    tree: &mut Tree,
    out: &Path,
    level: i64,
    source_only: bool,
    dest_id: (u64, u64),
) -> Result<Value> {
    let dest = out.parent().unwrap();
    ensure!(
        files::directory_identity(dest)? == dest_id,
        "Archive destination changed"
    );
    safety::allow_write(db, out)?;
    ensure!(!out.try_exists()?, "Archive already exists");
    space(dest, bound(tree))?;
    unchanged(tree, false)?;
    let mut tmp = tempfile::Builder::new()
        .prefix(".echo-vault-")
        .suffix(".partial")
        .tempfile_in(dest)?;
    let mut writer = ZipWriter::new(tmp.as_file_mut());
    stage("Writing ZIP", tree.items.len() as u64);
    for (index, i) in tree.items.iter().enumerate() {
        check()?;
        progress().path = i.path.clone();
        if i.excluded() {
            progress().done += 1;
            continue;
        }
        let path = format!("{SOURCE}{}", i.path);
        let store = level == 0
            || matches!(
                files::category(&path),
                "Videos" | "Music" | "Archives" | "Images"
            );
        // The manifest records POSIX mode and type bits on every platform.
        // The writer otherwise emits a DOS header on Windows, losing those
        // bits when a reader interprets the attributes.
        let opt = SimpleFileOptions::default()
            .system(zip::System::Unix)
            .unix_permissions(i.mode)
            .large_file(i.size >= u32::MAX as u64 - 1024 * 1024 * 8)
            .compression_method(if store {
                CompressionMethod::Stored
            } else {
                CompressionMethod::Deflated
            })
            .compression_level(if store { None } else { Some(level) });
        if i.directory {
            writer.add_directory(format!("{path}/"), opt)?;
        } else {
            writer.start_file(path, opt)?;
            let hash = pump(source(tree, i)?, &mut writer, i.size)?;
            ensure!(
                Some(&hash) == i.hash.as_ref(),
                "Source changed during compression"
            );
        }
        if index % 16 == 0 {
            progress().archive_bytes = writer.get_ref().unwrap().metadata()?.len();
        }
        progress().done += 1;
    }
    let components = tree
        .projects
        .iter()
        .map(|(path, d)| {
            Ok(Component {
                path: relative(&tree.root, path)?,
                technologies: d.technologies.clone(),
                commands: d.commands.clone(),
                versions: d.versions.clone(),
            })
        })
        .collect::<Result<Vec<_>>>()?;
    let instructions = guide(&components, &tree.warnings);
    let manifest = Manifest {
        format: 1,
        name: text(tree.root.file_name().map(Path::new).unwrap())?.into(),
        date: date(),
        original: tree.total,
        excluded: tree.excluded,
        source_only,
        root_mode: mode(&fs::symlink_metadata(&tree.root)?),
        components,
        warnings: tree.warnings.clone(),
        inventory: std::mem::take(&mut tree.items),
        guide_hash: blake3::hash(instructions.as_bytes()).to_hex().to_string(),
    };
    let json = serde_json::to_vec(&manifest)?;
    tree.items = manifest.inventory;
    ensure!(
        json.len() as u64 <= MAX_MANIFEST && instructions.len() <= 4 * 1024 * 1024,
        "Manifest too large"
    );
    for (name, bytes) in [
        (MANIFEST, json.as_slice()),
        (GUIDE, instructions.as_bytes()),
    ] {
        writer.start_file(
            name,
            SimpleFileOptions::default()
                .system(zip::System::Unix)
                .compression_method(CompressionMethod::Deflated)
                .unix_permissions(0o600),
        )?;
        writer.write_all(bytes)?;
    }
    writer.finish()?.sync_all()?;
    progress().archive_bytes = tmp.as_file().metadata()?.len();
    let written = files::inspect(text(tmp.path())?)?;
    let (verified, _) = verify(tmp.path(), None, Some(&json))?;
    unchanged(tree, true)?;
    check()?;
    ensure!(
        files::directory_identity(dest)? == dest_id,
        "Archive destination changed"
    );
    let candidate = files::inspect(text(tmp.path())?)?;
    ensure!(
        files::details(
            text(tmp.path())?,
            &tmp.as_file().metadata()?,
            Some(tmp.as_file())
        )?
        .identity
            == candidate.identity
            && candidate.stamp == written.stamp
            && !CANCEL.load(Relaxed),
        "Temporary archive changed"
    );
    safety::allow_write(db, out)?;
    tmp.persist_noclobber(out)?.sync_all()?;
    record(db, out, &verified)
}

// Echo writes single-disk, comment-free ZIP/ZIP64. Check the bounded central
// directory before handing an imported file to the general ZIP reader.
fn preflight(f: &mut File) -> Result<usize> {
    let len = f.metadata()?.len();
    ensure!(len >= 22, "Truncated ZIP");
    f.seek(SeekFrom::End(-22))?;
    let mut end = [0; 22];
    f.read_exact(&mut end)?;
    ensure!(
        &end[..4] == b"PK\x05\x06" && end[4..8] == [0; 4] && end[20..] == [0; 2],
        "Expected a single-volume Echo ZIP"
    );
    let mut count = u16::from_le_bytes(end[10..12].try_into()?) as u64;
    let mut size = u32::from_le_bytes(end[12..16].try_into()?) as u64;
    let mut offset = u32::from_le_bytes(end[16..20].try_into()?) as u64;
    let mut limit = len - 22;
    if count == 65535 || size == u32::MAX as u64 || offset == u32::MAX as u64 {
        f.seek(SeekFrom::End(-42))?;
        let mut locator = [0; 20];
        f.read_exact(&mut locator)?;
        ensure!(&locator[..4] == b"PK\x06\x07", "Missing ZIP64 locator");
        limit = u64::from_le_bytes(locator[8..16].try_into()?);
        ensure!(
            limit.checked_add(56) == len.checked_sub(42),
            "Invalid ZIP64 trailer"
        );
        f.seek(SeekFrom::Start(limit))?;
        let mut block = [0; 56];
        f.read_exact(&mut block)?;
        ensure!(&block[..4] == b"PK\x06\x06", "Invalid ZIP64 end");
        count = u64::from_le_bytes(block[32..40].try_into()?);
        size = u64::from_le_bytes(block[40..48].try_into()?);
        offset = u64::from_le_bytes(block[48..56].try_into()?);
    }
    ensure!(
        count <= MAX_ENTRIES as u64 + 2
            && size <= 64 * 1024 * 1024
            && offset.checked_add(size) == Some(limit),
        "Invalid or oversized central directory"
    );
    f.rewind()?;
    Ok(count as usize)
}
fn read_meta(z: &mut ZipArchive<File>, name: &str, limit: u64) -> Result<Vec<u8>> {
    let mut file = z.by_name(name)?;
    ensure!(
        file.is_file() && !file.is_symlink() && file.size() <= limit,
        "Unsafe metadata entry"
    );
    let mut bytes = Vec::new();
    let size = file.size();
    pump(&mut file, &mut bytes, size)?;
    Ok(bytes)
}
fn verify(
    path: &Path,
    destination: Option<(&Path, &str, (u64, u64))>,
    expected: Option<&[u8]>,
) -> Result<(Manifest, Option<PathBuf>)> {
    stage("Verifying every entry", 0);
    let original = files::inspect(text(path)?)?;
    if let Some((dest, expected_stamp, id)) = destination {
        ensure!(
            expected_stamp == original.stamp && files::directory_identity(dest)? == id,
            "Restore inputs changed"
        );
    }
    let mut f = files::checked(&original.path, &original.stamp)?;
    let count = preflight(&mut f)?;
    let mut z = ZipArchive::new(f)?;
    ensure!(
        z.len() == count && !z.has_overlapping_entries()?,
        "Duplicate or overlapping ZIP entries"
    );
    let raw = read_meta(&mut z, MANIFEST, MAX_MANIFEST)?;
    ensure!(
        expected.is_none_or(|e| e == raw),
        "Archive manifest changed during creation"
    );
    let m: Manifest = serde_json::from_slice(&raw)?;
    ensure!(
        m.format == 1
            && m.name.len() <= 190
            && !m.name.contains('/')
            && m.inventory.len() <= MAX_ENTRIES
            && m.original <= MAX_BYTES
            && m.excluded <= m.original
            && m.components.len() <= MAX_PROJECTS
            && m.root_mode <= 0o777,
        "Invalid Echo manifest"
    );
    portable(&m.name)?;
    ensure!(!managed(&m.name), "Managed project name");
    let guide = read_meta(&mut z, GUIDE, 4 * 1024 * 1024)?;
    ensure!(
        blake3::hash(&guide).to_hex().as_str() == m.guide_hash,
        "Invalid restoration guide"
    );
    let mut names = HashSet::new();
    let mut directories = HashSet::new();
    let (mut total, mut omitted, mut entries) = (0u64, 0u64, 2usize);
    for i in &m.inventory {
        check()?;
        ensure!(
            names.insert(portable(&i.path)?) && i.mode <= 0o777 && (!i.directory || i.size == 0),
            "Invalid or duplicate inventory entry"
        );
        total = total
            .checked_add(i.size)
            .ok_or_else(|| anyhow::anyhow!("Invalid size"))?;
        ensure!(total <= MAX_BYTES, "Expansion exceeds safety limit");
        if i.excluded() {
            omitted += i.size;
            continue;
        }
        if let Some((parent, _)) = i.path.rsplit_once('/') {
            ensure!(directories.contains(parent), "Missing parent folder");
        }
        if i.directory {
            directories.insert(i.path.as_str());
        }
        ensure!(
            i.directory || i.hash.as_ref().is_some_and(|h| h.len() == 64),
            "Missing entry checksum"
        );
        entries += 1;
    }
    ensure!(
        entries == count && total == m.original && omitted == m.excluded,
        "Archive count or size mismatch"
    );
    // Limit summary data persisted in the library separately from the inventory.
    ensure!(
        serde_json::to_vec(&(&m.components, &m.warnings))?.len() <= 1024 * 1024,
        "Project guide exceeds the display limit"
    );
    let mut staging = None;
    let mut final_path = None;
    let mut dest_id = None;
    if let Some((dest, _, _)) = destination {
        space(dest, total - omitted)?;
        dest_id = Some(files::directory_identity(dest)?);
        let out = dest.join(&m.name);
        ensure!(
            !out.try_exists()?,
            "Destination already exists. Choose another folder."
        );
        staging = Some(
            tempfile::Builder::new()
                .prefix(".echo-restore-")
                .tempdir_in(dest)?,
        );
        final_path = Some(out);
    }
    stage(
        if staging.is_some() {
            "Restoring and verifying files"
        } else {
            "Verifying every entry"
        },
        (entries - 2) as u64,
    );
    #[cfg(target_os = "macos")]
    let mut last_output = None;
    for i in m.inventory.iter().filter(|i| !i.excluded()) {
        check()?;
        progress().path = i.path.clone();
        let name = format!("{SOURCE}{}{}", i.path, if i.directory { "/" } else { "" });
        let mut file = z.by_name(&name)?;
        ensure!(
            file.name_raw() == name.as_bytes()
                && file.enclosed_name().is_some()
                && !file.is_symlink()
                && file.is_dir() == i.directory
                && file.size() == i.size
                && file.unix_mode().is_some_and(|p| p & 0o7777 == i.mode
                    && (p & 0o170000) == if i.directory { 0o040000 } else { 0o100000 })
                && matches!(
                    file.compression(),
                    CompressionMethod::Stored | CompressionMethod::Deflated
                )
                && file.size()
                    <= file
                        .compressed_size()
                        .saturating_mul(1100)
                        .saturating_add(65536),
            "Unsafe entry or incorrect permissions, size or type"
        );
        let target = staging.as_ref().map(|d| d.path().join(&i.path));
        if i.directory {
            if let Some(p) = target {
                fs::create_dir(p)?;
            }
        } else {
            let hash = if let Some(p) = target {
                let mut out = File::create_new(&p)?;
                let hash = pump(&mut file, &mut out, i.size)?;
                out.set_modified(
                    std::time::UNIX_EPOCH
                        .checked_add(Duration::from_millis(i.modified.max(0) as u64))
                        .ok_or_else(|| anyhow::anyhow!("Invalid modification time"))?,
                )?;
                #[cfg(unix)]
                {
                    use std::os::unix::fs::PermissionsExt;
                    out.set_permissions(fs::Permissions::from_mode(i.mode))?;
                }
                #[cfg(target_os = "macos")]
                {
                    // Flush every file with fsync. Issue the device-wide cache
                    // barrier once for the staging volume before publication.
                    use std::os::fd::AsRawFd;
                    if unsafe { libc::fsync(out.as_raw_fd()) } != 0 {
                        return Err(std::io::Error::last_os_error().into());
                    }
                    last_output = Some(out);
                }
                #[cfg(not(target_os = "macos"))]
                out.sync_all()?;
                hash
            } else {
                pump(&mut file, std::io::sink(), i.size)?
            };
            ensure!(Some(hash) == i.hash, "Entry checksum mismatch");
        }
        progress().done += 1;
    }
    ensure!(
        files::inspect(&original.path)?.stamp == original.stamp,
        "Archive changed during verification"
    );
    check()?;
    if let (Some(tmp), Some(out), Some((dest, _, _))) = (staging, &final_path, destination) {
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            for dir in m
                .inventory
                .iter()
                .rev()
                .filter(|i| i.directory && !i.excluded())
            {
                fs::set_permissions(
                    tmp.path().join(&dir.path),
                    fs::Permissions::from_mode(dir.mode),
                )?;
            }
            fs::set_permissions(tmp.path(), fs::Permissions::from_mode(m.root_mode))?;
        }
        #[cfg(target_os = "macos")]
        if let Some(file) = last_output {
            file.sync_all()?;
        }
        ensure!(
            Some(files::directory_identity(dest)?) == dest_id
                && files::inspect(&original.path)?.stamp == original.stamp
                && !CANCEL.load(Relaxed),
            "Restore destination changed"
        );
        publish_dir(tmp.path(), out)?;
        let _ = tmp.keep();
    }
    Ok((m, final_path))
}
#[cfg(target_os = "macos")]
fn publish_dir(from: &Path, to: &Path) -> Result<()> {
    use std::os::unix::ffi::OsStrExt;
    let a = CString::new(from.as_os_str().as_bytes())?;
    let b = CString::new(to.as_os_str().as_bytes())?;
    if unsafe { libc::renamex_np(a.as_ptr(), b.as_ptr(), libc::RENAME_EXCL) } != 0 {
        return Err(std::io::Error::last_os_error().into());
    }
    Ok(())
}
#[cfg(windows)]
fn publish_dir(from: &Path, to: &Path) -> Result<()> {
    use std::os::windows::ffi::OsStrExt;
    let a: Vec<_> = from.as_os_str().encode_wide().chain(Some(0)).collect();
    let b: Vec<_> = to.as_os_str().encode_wide().chain(Some(0)).collect();
    if unsafe { windows_sys::Win32::Storage::FileSystem::MoveFileW(a.as_ptr(), b.as_ptr()) } == 0 {
        return Err(std::io::Error::last_os_error().into());
    }
    Ok(())
}
#[cfg(not(any(target_os = "macos", windows)))]
fn publish_dir(_from: &Path, _to: &Path) -> Result<()> {
    bail!("Exclusive restore unavailable on this platform")
}

fn record(db: &Connection, path: &Path, m: &Manifest) -> Result<Value> {
    let actual = files::inspect(text(path)?)?;
    let summary = json!({"path":path,"name":m.name,"date":m.date,"original":m.original,"size":actual.size,"excluded":m.excluded,"sourceOnly":m.source_only,
        "files":m.inventory.iter().filter(|i|!i.excluded()&&!i.directory).count(),"warnings":m.warnings,"components":m.components,"stamp":actual.stamp,"verified":true});
    db.execute(
        "INSERT OR REPLACE INTO vault_archives VALUES(?,?,unixepoch())",
        params![text(path)?, summary.to_string()],
    )?;
    Ok(summary)
}
pub(super) fn check_again(path: &Path, tree: &Tree) -> Result<()> {
    let (m, _) = verify(path, None, None)?;
    ensure!(
        m.original == tree.total
            && m.excluded == tree.excluded
            && !m.source_only
            && m.inventory.len() == tree.items.len(),
        "Archive differs from verified plan"
    );
    for (a, b) in m.inventory.iter().zip(&tree.items) {
        ensure!(
            a.path == b.path
                && a.hash == b.hash
                && a.size == b.size
                && a.mode == b.mode
                && a.reason == b.reason
                && a.directory == b.directory,
            "Manifest changed"
        );
    }
    Ok(())
}
pub(super) fn access(db: &Connection, q: &Value) -> Result<Value> {
    let path = input(string(q, "path")?)?;
    let dest = if q["cmd"] == "vaultRestore" {
        let d = dir(string(q, "destination")?)?;
        safety::allow_write(db, &d)?;
        Some(d)
    } else {
        None
    };
    let action = || -> Result<Value> {
        let stamp = files::inspect(text(&path)?)?.stamp;
        let target = dest
            .as_deref()
            .map(|d| files::directory_identity(d).map(|id| (d, stamp.as_str(), id)))
            .transpose()?;
        if let Some(dest) = &dest {
            let (manifest, _) = verify(&path, None, None)?;
            ensure!(
                files::inspect(text(&path)?)?.stamp == stamp,
                "Archive changed"
            );
            safety::allow_write(db, &dest.join(&manifest.name))?;
        }
        let (m, restored) = verify(&path, target, None)?;
        ensure!(
            files::inspect(text(&path)?)?.stamp == stamp,
            "Archive changed"
        );
        let mut result = record(db, &path, &m)?;
        if let Some(restored) = restored {
            result["archive"] = json!(path);
            result["path"] = json!(restored);
            result["restored"] = json!(true);
        }
        Ok(result)
    };
    if let Some(dest) = &dest {
        plan::journal(db, "Restore project", &path, dest, action)
    } else {
        action()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn refuses_unportable_names_and_impossible_space() -> Result<()> {
        for p in [
            "../outside",
            "a/../../b",
            "/abs",
            "x//y",
            "C:/file",
            "bad\\name",
            "./file",
            "CON.txt",
            "file:stream",
            "name. ",
            "data.photoslibrary/file",
        ] {
            assert!(portable(p).is_err(), "{p}");
        }
        assert_eq!(portable("café")?, portable("CAFE\u{301}")?);
        let root = tempfile::tempdir()?;
        assert!(space(root.path(), u64::MAX).is_err());
        Ok(())
    }
}
