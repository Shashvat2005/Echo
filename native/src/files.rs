use super::*;
use std::{
    fs::{self, File, Metadata},
    io::{Read, Seek, SeekFrom},
    path::Path,
};
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize)]
pub struct Entry {
    pub path: String,
    pub stamp: String,
    pub size: u64,
    pub identity: String,
    pub modified: i64,
    pub allocated: u64,
    pub links: u64,
}
pub fn category(path: &str) -> &'static str {
    match Path::new(path)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_lowercase()
        .as_str()
    {
        "jpg" | "jpeg" | "png" | "gif" | "webp" | "bmp" | "tiff" | "tif" | "heic" | "heif"
        | "avif" | "raw" | "dng" | "nef" | "nrw" | "cr2" | "cr3" | "arw" | "orf" | "rw2"
        | "raf" | "pef" | "srw" | "svg" => "Images",
        "mov" | "mp4" | "avi" | "wmv" | "mkv" | "webm" | "m4v" => "Videos",
        "ogg" | "flac" | "mp3" | "wav" | "aac" | "m4a" | "aiff" => "Music",
        "rar" | "gz" | "zip" | "7z" | "tar" | "dmg" | "bz2" | "xz" => "Archives",
        "md" | "txt" | "pdf" | "doc" | "docx" | "odt" | "xls" | "xlsx" | "csv" | "ppt" | "pptx"
        | "rtf" => "Documents",
        _ => "Other",
    }
}
pub fn protected(p: &Path) -> bool {
    p.components().any(|c| {
        let n = c.as_os_str().to_string_lossy().to_lowercase();
        [
            ".app",
            ".framework",
            ".bundle",
            ".photoslibrary",
            ".photolibrary",
            ".musiclibrary",
            ".imovielibrary",
            ".fcpbundle",
            ".aplibrary",
            ".lrdata",
            ".plugin",
            ".kext",
            ".sparsebundle",
            ".backupbundle",
            ".xcodeproj",
        ]
        .iter()
        .any(|s| n.ends_with(s))
            || matches!(
                n.as_str(),
                ".trash"
                    | ".trashes"
                    | "$recycle.bin"
                    | "system volume information"
                    | "windows"
                    | "program files"
                    | "program files (x86)"
                    | "programdata"
                    | "appdata"
                    | "library"
                    | ".timemachine"
                    | "backups.backupdb"
            )
    }) || [
        "/System",
        "/Applications",
        "/usr",
        "/bin",
        "/sbin",
        "/etc",
        "/dev",
        "/private/etc",
        "/private/var/db",
    ]
    .iter()
    .any(|s| p.starts_with(s))
}
#[cfg(unix)]
pub fn invalid(m: &Metadata, hidden: bool) -> bool {
    #[cfg(target_os = "macos")]
    {
        use std::os::macos::fs::MetadataExt;
        if m.st_flags() & (0x40000000 | if hidden { 0 } else { 0x8000 }) != 0 {
            return true;
        }
    }
    m.is_symlink()
}
#[cfg(windows)]
pub fn invalid(m: &Metadata, hidden: bool) -> bool {
    use std::os::windows::fs::MetadataExt;
    invalid_attributes(m.file_attributes(), hidden)
}
#[cfg(windows)]
pub(super) fn invalid_attributes(attributes: u32, hidden: bool) -> bool {
    attributes & (0x400 | 0x1000 | 0x40000 | 0x400000 | if hidden { 0 } else { 2 }) != 0
}
/// Reject Windows reparse points before canonicalization can hide the hop.
/// macOS has system aliases such as /var, so inspect its resolved tree.
pub fn selected_path(p: &Path) -> Result<std::path::PathBuf> {
    #[cfg(windows)]
    safe_path(p)?;
    let resolved = fs::canonicalize(p)?;
    safe_path(&resolved)?;
    Ok(resolved)
}

pub fn safe_path(p: &Path) -> Result<()> {
    ensure!(
        p.is_absolute()
            && !protected(p)
            && !p
                .components()
                .any(|c| matches!(c, std::path::Component::ParentDir)),
        "Protected or relative path"
    );
    for a in p.ancestors() {
        let m = fs::symlink_metadata(a)?;
        ensure!(!invalid(&m, true), "Link or offline file");
    }
    Ok(())
}
#[cfg(unix)]
pub(crate) fn details(path: &str, m: &Metadata, _f: Option<&File>) -> Result<Entry> {
    use std::os::unix::fs::MetadataExt;
    let identity = format!("{}:{}", m.dev(), m.ino());
    let stamp = format!(
        "{identity}:{}:{}:{}:{}:{}",
        m.len(),
        m.mtime(),
        m.mtime_nsec(),
        m.ctime(),
        m.ctime_nsec()
    );
    Ok(Entry {
        path: path.into(),
        stamp,
        identity,
        size: m.len(),
        modified: m.mtime() * 1000 + m.mtime_nsec() / 1000000,
        allocated: m.blocks() * 512,
        links: m.nlink(),
    })
}
#[cfg(windows)]
pub(crate) fn details(path: &str, m: &Metadata, f: Option<&File>) -> Result<Entry> {
    use windows_sys::Win32::Storage::FileSystem::*;
    let opened;
    let file = match f {
        Some(f) => f,
        None => {
            opened = if m.is_dir() {
                use std::os::windows::fs::OpenOptionsExt;
                fs::OpenOptions::new()
                    .access_mode(FILE_READ_ATTRIBUTES)
                    .custom_flags(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT)
                    .open(path)?
            } else {
                open(path)?
            };
            &opened
        }
    };
    use std::os::windows::fs::MetadataExt;
    handle_details(
        path,
        file,
        m.len(),
        m.creation_time(),
        m.last_write_time(),
        None,
    )
}

// Discovery needs a durable ID and change stamp even for a unique-size
// file. Ask for attributes only. Never request data or follow a reparse point.
#[cfg(windows)]
pub(super) fn discovery_entry(path: &str, enumerated: &walkdir::Metadata) -> Result<Entry> {
    use std::os::windows::fs::OpenOptionsExt;
    use windows_sys::Win32::Storage::FileSystem::*;
    let start = Instant::now();
    let opened = fs::OpenOptions::new()
        .access_mode(FILE_READ_ATTRIBUTES)
        .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_OPEN_NO_RECALL)
        .open(path);
    let us = start.elapsed().as_micros() as u64;
    metrics::record(|m| {
        m.open_us += us;
        m.max_open_us = m.max_open_us.max(us);
    });
    use walkdir::os::windows::MetadataExt;
    handle_details(
        path,
        &opened?,
        enumerated.len(),
        enumerated.creation_time(),
        enumerated.last_write_time(),
        Some(enumerated.file_attributes()),
    )
}

#[cfg(windows)]
fn handle_details(
    path: &str,
    file: &File,
    size: u64,
    created: u64,
    modified: u64,
    enumerated: Option<u32>,
) -> Result<Entry> {
    use std::os::windows::io::AsRawHandle;
    use windows_sys::Win32::Storage::FileSystem::*;
    let mut info = BY_HANDLE_FILE_INFORMATION::default();
    let mut basic = FILE_BASIC_INFO::default();
    let mut stdinfo = FILE_STANDARD_INFO::default();
    let h = file.as_raw_handle();
    unsafe {
        if GetFileInformationByHandle(h, &mut info) == 0
            || GetFileInformationByHandleEx(
                h,
                FileBasicInfo,
                (&raw mut basic).cast(),
                size_of::<FILE_BASIC_INFO>() as _,
            ) == 0
            || GetFileInformationByHandleEx(
                h,
                FileStandardInfo,
                (&raw mut stdinfo).cast(),
                size_of::<FILE_STANDARD_INFO>() as _,
            ) == 0
        {
            bail!(std::io::Error::last_os_error())
        }
    }
    if let Some(attributes) = enumerated {
        // Reject stale directory records, including a newly hidden, offline
        // or linked item. All destructive operations still reopen and verify.
        ensure!(
            basic.FileAttributes == attributes
                && info.dwFileAttributes == basic.FileAttributes
                && basic.FileAttributes
                    & (FILE_ATTRIBUTE_DIRECTORY
                        | FILE_ATTRIBUTE_REPARSE_POINT
                        | FILE_ATTRIBUTE_OFFLINE
                        | 0x40000
                        | 0x400000)
                    == 0
                && stdinfo.EndOfFile as u64 == size
                && basic.CreationTime as u64 == created
                && basic.LastWriteTime as u64 == modified,
            "File changed during enumeration"
        );
    }
    let identity = format!(
        "{}:{}:{}",
        info.dwVolumeSerialNumber, info.nFileIndexHigh, info.nFileIndexLow
    );
    let stamp = format!(
        "{identity}:{}:{}:{}:{}",
        size, created, modified, basic.ChangeTime
    );
    Ok(Entry {
        path: path.into(),
        stamp,
        identity,
        size,
        modified: (modified / 10000) as i64 - 11644473600000,
        allocated: stdinfo.AllocationSize.max(0) as u64,
        links: info.nNumberOfLinks as u64,
    })
}
pub fn inspect(path: &str) -> Result<Entry> {
    let m = fs::symlink_metadata(path)?;
    ensure!(m.is_file() && !invalid(&m, true), "Unavailable file");
    inspected(path, &m)
}
pub fn inspected(path: &str, m: &Metadata) -> Result<Entry> {
    details(path, m, None)
}
pub fn open(path: &str) -> Result<File> {
    let mut o = fs::OpenOptions::new();
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        o.custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK);
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        o.custom_flags(0x00200000 | 0x00100000);
    }
    Ok(o.read(true).open(path)?)
}
pub fn checked(path: &str, stamp: &str) -> Result<File> {
    safe_path(Path::new(path))?;
    let f = open(path)?;
    let m = f.metadata()?;
    ensure!(
        m.is_file() && !invalid(&m, true) && details(path, &m, Some(&f))?.stamp == stamp,
        "File changed"
    );
    Ok(f)
}
pub fn digest(path: &str, stamp: &str, partial: bool) -> Result<String> {
    let mut f = checked(path, stamp)?;
    let mut h = blake3::Hasher::new();
    let len = if partial {
        16384
    } else {
        f.metadata()?.len().clamp(1, 262144) as usize
    };
    let mut buf = vec![0; len];
    if partial {
        for pos in [SeekFrom::Start(0), SeekFrom::End(-16384)] {
            f.seek(pos)?;
            f.read_exact(&mut buf[..16384])?;
            h.update(&buf[..16384]);
            progress().read += 16384;
        }
    } else {
        loop {
            check()?;
            let n = f.read(&mut buf)?;
            if n == 0 {
                break;
            }
            h.update(&buf[..n]);
            progress().read += n as u64;
        }
    }
    ensure!(inspect(path)?.stamp == stamp, "Changed during hashing");
    Ok(h.finalize().to_hex().to_string())
}
pub fn equal(a: &Entry, b: &Entry, expected: Option<&str>) -> Result<()> {
    ensure!(
        a.identity != b.identity && a.size == b.size,
        "Invalid copy pair"
    );
    let mut x = checked(&a.path, &a.stamp)?;
    let mut y = checked(&b.path, &b.stamp)?;
    let (mut left, mut right) = (vec![0; 262144], vec![0; 262144]);
    let mut hash = blake3::Hasher::new();
    let mut remaining = a.size;
    while remaining > 0 {
        check()?;
        let n = remaining.min(left.len() as u64) as usize;
        x.read_exact(&mut left[..n])?;
        y.read_exact(&mut right[..n])?;
        ensure!(left[..n] == right[..n], "File contents differ");
        hash.update(&left[..n]);
        remaining -= n as u64;
    }
    if let Some(want) = expected {
        ensure!(hash.finalize().to_hex().as_str() == want, "Hash changed");
    }
    // A pause may last indefinitely. Always wait before binding both paths again.
    loop {
        check()?;
        for e in [b, a] {
            safe_path(Path::new(&e.path))?;
            ensure!(
                inspect(&e.path)?.stamp == e.stamp,
                "Changed during comparison"
            );
        }
        if !PAUSE.load(Relaxed) {
            ensure!(!CANCEL.load(Relaxed), "Cancelled");
            return Ok(());
        }
    }
}

pub fn compare(q: &Value) -> Result<Value> {
    let load = |key: &str| -> Result<Entry> {
        let p = Path::new(string(q, key)?);
        ensure!(
            !invalid(&fs::symlink_metadata(p)?, true),
            "Select a local regular file"
        );
        let full = selected_path(p)?;
        inspect(
            full.to_str()
                .ok_or_else(|| anyhow::anyhow!("Unsupported path"))?,
        )
    };
    let a = load("left")?;
    let b = load("right")?;
    let mut x = checked(&a.path, &a.stamp)?;
    let mut y = checked(&b.path, &b.stamp)?;
    stage("Comparing bytes", a.size.max(b.size));
    let same = a.identity == b.identity;
    let mut identical = a.size == b.size;
    let mut compared = 0u64;
    if identical && !same {
        let (mut first, mut second) = (vec![0; 262144], vec![0; 262144]);
        while compared < a.size {
            check()?;
            let n = (a.size - compared).min(first.len() as u64) as usize;
            x.read_exact(&mut first[..n])?;
            y.read_exact(&mut second[..n])?;
            if let Some(index) = first[..n]
                .iter()
                .zip(&second[..n])
                .position(|(x, y)| x != y)
            {
                compared += index as u64 + 1;
                identical = false;
                break;
            }
            compared += n as u64;
            progress().done = compared;
        }
    }
    for e in [&a, &b] {
        ensure!(
            inspect(&e.path)?.stamp == e.stamp,
            "Changed during comparison"
        );
    }
    check()?;
    Ok(
        json!({"identical":identical,"sameObject":same,"aSize":a.size,"bSize":b.size,"compared":compared}),
    )
}

/// Match the same device identity used during indexing even when the chosen
/// folder is several levels below the volume's mount point.
pub fn volume(path: &str) -> Result<Value> {
    let root = selected_path(Path::new(path))?;
    let (id, _) = directory_identity(&root)?;
    Ok(json!({"volume":id.to_string()}))
}

pub fn directory_identity(root: &Path) -> Result<(u64, u64)> {
    safe_path(root)?;
    let metadata = fs::symlink_metadata(root)?;
    ensure!(
        metadata.is_dir() && !invalid(&metadata, true),
        "Choose an available folder"
    );
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        Ok((metadata.dev(), metadata.ino()))
    }
    #[cfg(windows)]
    {
        use std::os::windows::{fs::OpenOptionsExt, io::AsRawHandle};
        use windows_sys::Win32::Storage::FileSystem::*;
        let handle = fs::OpenOptions::new()
            .access_mode(FILE_READ_ATTRIBUTES)
            .custom_flags(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT)
            .open(root)?;
        let mut info = BY_HANDLE_FILE_INFORMATION::default();
        if unsafe { GetFileInformationByHandle(handle.as_raw_handle(), &mut info) } == 0 {
            return Err(std::io::Error::last_os_error().into());
        }
        Ok((
            u64::from(info.dwVolumeSerialNumber),
            (u64::from(info.nFileIndexHigh) << 32) | u64::from(info.nFileIndexLow),
        ))
    }
}

/// BLAKE3 and equal() cover the main byte stream. Refuse destructive use of
/// that evidence if the platform exposes another stream we did not compare.
pub fn require_single_stream(entry: &Entry) -> Result<()> {
    let file = checked(&entry.path, &entry.stamp)?;
    #[cfg(target_os = "macos")]
    {
        use std::os::fd::AsRawFd;
        // A null destination requests only the resource fork's length.
        let len = unsafe {
            libc::fgetxattr(
                file.as_raw_fd(),
                c"com.apple.ResourceFork".as_ptr(),
                std::ptr::null_mut(),
                0,
                0,
                0,
            )
        };
        if len < 0 {
            let e = std::io::Error::last_os_error();
            if e.raw_os_error() != Some(libc::ENOATTR) {
                return Err(e.into());
            }
        }
        ensure!(
            len <= 0,
            "This file contains a resource fork. Keep it for manual review."
        );
    }
    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStrExt;
        use windows_sys::Win32::{
            Foundation::{ERROR_HANDLE_EOF, INVALID_HANDLE_VALUE},
            Storage::FileSystem::*,
        };
        struct Search(windows_sys::Win32::Foundation::HANDLE);
        impl Drop for Search {
            fn drop(&mut self) {
                unsafe {
                    FindClose(self.0);
                }
            }
        }
        let path: Vec<u16> = Path::new(&entry.path)
            .as_os_str()
            .encode_wide()
            .chain(Some(0))
            .collect();
        let mut data = WIN32_FIND_STREAM_DATA::default();
        let handle = unsafe {
            FindFirstStreamW(
                path.as_ptr(),
                FindStreamInfoStandard,
                (&raw mut data).cast(),
                0,
            )
        };
        if handle == INVALID_HANDLE_VALUE {
            return Err(std::io::Error::last_os_error().into());
        }
        let handle = Search(handle);
        loop {
            let end = data
                .cStreamName
                .iter()
                .position(|&v| v == 0)
                .unwrap_or(data.cStreamName.len());
            ensure!(
                data.cStreamName[..end]
                    .iter()
                    .copied()
                    .eq("::$DATA".encode_utf16()),
                "This file has an alternate data stream. Keep it for manual review."
            );
            if unsafe { FindNextStreamW(handle.0, (&raw mut data).cast()) } == 0 {
                let e = std::io::Error::last_os_error();
                if e.raw_os_error() != Some(ERROR_HANDLE_EOF as i32) {
                    return Err(e.into());
                }
                break;
            }
        }
    }
    drop(file);
    Ok(())
}
