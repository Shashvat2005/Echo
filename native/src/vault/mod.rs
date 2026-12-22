// Vault is independent of the duplicate index. Never treat an imported manifest
// or a discovery result as authority to change a source tree.
use super::*;
use rusqlite::{Connection, params};
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, BTreeSet, HashSet},
    fs::{self, File},
    io::{Read, Write},
    path::{Path, PathBuf},
};
use unicode_normalization::UnicodeNormalization;
use walkdir::WalkDir;
mod archive;
mod dependencies;
mod plan;
mod rules;

const MAX_ENTRIES: usize = 100_000;
const MAX_BYTES: u64 = 512 * 1024 * 1024 * 1024;
const MAX_NAMES: usize = 16 * 1024 * 1024;
const MAX_PROJECTS: usize = 5000;
const MAX_MANIFEST: u64 = 48 * 1024 * 1024;
const MAX_DEPTH: usize = 100;
const REPRO: &str = "Registry access, private packages and SDK availability are unverified. Check commands before running them.";
const SECRET: &str = "May contain credentials or keys. ZIP files are not encrypted.";
const METADATA: &str = "ZIP cannot fully preserve filesystem relationships, ACLs or extended metadata. Keep the original.";

fn text(p: &Path) -> Result<&str> {
    p.to_str()
        .ok_or_else(|| anyhow::anyhow!("Unsupported filename encoding"))
}
fn input(p: &str) -> Result<PathBuf> {
    let path = Path::new(p);
    ensure!(
        path.is_absolute() && !files::invalid(&fs::symlink_metadata(path)?, true),
        "Unavailable or linked location"
    );
    let full = fs::canonicalize(path)?;
    files::safe_path(&full)?;
    Ok(full)
}
fn dir(p: &str) -> Result<PathBuf> {
    let root = input(p)?;
    ensure!(root.is_dir(), "Select a folder");
    Ok(root)
}
fn relative(root: &Path, path: &Path) -> Result<String> {
    let p = path.strip_prefix(root)?;
    #[cfg(unix)]
    ensure!(
        !text(p)?.contains('\\'),
        "Backslash in filename is not portable"
    );
    Ok(text(p)?.replace('\\', "/"))
}
fn portable(p: &str) -> Result<String> {
    ensure!(
        !p.is_empty() && p.len() <= 2048 && p.split('/').count() <= MAX_DEPTH,
        "Invalid path length"
    );
    for name in p.split('/') {
        let upper = name.split('.').next().unwrap().trim().to_ascii_uppercase();
        ensure!(
            !name.is_empty()
                && name.len() <= 255
                && !name.ends_with([' ', '.'])
                && !name
                    .chars()
                    .any(|c| c.is_control() || "<>:\"\\|?*".contains(c))
                && !matches!(
                    upper.as_str(),
                    "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$"
                )
                && !((upper.starts_with("COM") || upper.starts_with("LPT"))
                    && upper.len() == 4
                    && upper.as_bytes()[3].is_ascii_digit())
                && !managed(name)
                && !name.to_lowercase().ends_with(".photoslibrary")
                && !name.to_lowercase().ends_with(".photolibrary"),
            "Unportable, managed or unsafe archive path"
        );
    }
    Ok(p.nfc().collect::<String>().to_lowercase())
}
fn sensitive(name: &str) -> bool {
    let n = name.to_lowercase();
    [
        ".env",
        ".npmrc",
        ".pypirc",
        ".netrc",
        "id_rsa",
        "id_ed25519",
        "credentials",
        "service-account",
        "service_account",
        "google-services.json",
        "key.properties",
        "secrets.",
        "auth.json",
    ]
    .iter()
    .any(|s| n.contains(s))
        || [
            ".pem",
            ".key",
            ".p12",
            ".pfx",
            ".cer",
            ".crt",
            ".keystore",
            ".jks",
            ".mobileprovision",
        ]
        .iter()
        .any(|s| n.ends_with(s))
}
fn artifact(name: &str) -> bool {
    matches!(
        name,
        "node_modules"
            | ".next"
            | ".nuxt"
            | ".turbo"
            | ".vite"
            | "dist"
            | "build"
            | ".dart_tool"
            | "ephemeral"
            | "Pods"
            | "target"
            | ".gradle"
            | ".venv"
            | "venv"
            | "__pycache__"
            | ".pytest_cache"
            | ".mypy_cache"
            | ".ruff_cache"
            | ".build"
            | "obj"
            | "bin"
            | "Library"
            | "Temp"
            | "Logs"
            | "DerivedData"
            | "CMakeFiles"
    )
}
fn suppressed(s: &str) -> bool {
    artifact(s)
        || matches!(
            s,
            ".git"
                | "vendor"
                | "third_party"
                | "third-party"
                | ".yarn"
                | ".pnpm-store"
                | "site-packages"
        )
        || s.ends_with(".xcodeproj")
        || s.ends_with(".xcworkspace")
}
#[derive(PartialEq, Eq)]
enum MarkerStatus {
    Present,
    Unknown,
}

// Never follow a parent marker. Only a definite absence rules out a workspace.
fn marker_status(path: &Path) -> Option<MarkerStatus> {
    match fs::symlink_metadata(path) {
        Ok(_) => Some(MarkerStatus::Present),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
        Err(_) => Some(MarkerStatus::Unknown),
    }
}

fn git_context(path: &Path) -> bool {
    path.ancestors()
        .any(|p| marker_status(&p.join(".git")).is_some())
}

fn surrounding(root: &Path) -> BTreeMap<PathBuf, MarkerStatus> {
    let mut found = BTreeMap::new();
    for parent in root.ancestors().skip(1) {
        for name in [
            ".git",
            "Cargo.toml",
            "pnpm-workspace.yaml",
            "package.json",
            "go.work",
            "pubspec.yaml",
            "pom.xml",
            "settings.gradle",
            "settings.gradle.kts",
        ] {
            let path = parent.join(name);
            if let Some(status) = marker_status(&path) {
                found.insert(path, status);
            }
        }
    }
    found
}
fn markers(root: &Path) -> Result<BTreeSet<String>> {
    let mut names = BTreeSet::new();
    for f in fs::read_dir(root)? {
        check()?;
        let f = f?;
        if let Some(s) = f.file_name().to_str()
            && rules::marker(s)
            && !f.file_type()?.is_symlink()
        {
            names.insert(s.to_string());
        }
        ensure!(names.len() < MAX_ENTRIES, "Too many project markers");
    }
    Ok(names)
}
fn managed(name: &str) -> bool {
    let s = name.to_lowercase();
    [
        ".photoslibrary",
        ".photolibrary",
        ".musiclibrary",
        ".aplibrary",
        ".sparsebundle",
        ".backupbundle",
        ".fcpbundle",
        ".app",
    ]
    .iter()
    .any(|ext| s.ends_with(ext))
        || matches!(
            s.as_str(),
            ".trash"
                | ".trashes"
                | "$recycle.bin"
                | "system volume information"
                | "backups.backupdb"
                | ".timemachine"
        )
}
fn roots(
    selected: &[String],
    strict: bool,
    deep: bool,
) -> Result<BTreeMap<PathBuf, rules::Detection>> {
    let mut out = BTreeMap::new();
    let mut visited = Vec::<PathBuf>::new();
    let mut paths = Vec::new();
    for s in selected {
        match dir(s) {
            Ok(p) => paths.push(p),
            Err(e) if strict || selected.len() == 1 => return Err(e),
            Err(_) => progress().skipped += 1,
        }
    }
    ensure!(!paths.is_empty(), "All selected folders are unavailable");
    paths.sort();
    for root in paths {
        if visited
            .iter()
            .any(|p| root == *p || deep && root.starts_with(p))
        {
            continue;
        }
        visited.push(root.clone());
        let mut walk = WalkDir::new(&root)
            .follow_root_links(false)
            .max_open(16)
            .max_depth(if deep { MAX_DEPTH } else { 0 })
            .into_iter();
        while let Some(next) = walk.next() {
            check()?;
            let f = match next {
                Ok(f) => f,
                Err(e) => {
                    if strict {
                        return Err(e.into());
                    }
                    progress().skipped += 1;
                    continue;
                }
            };
            if !f.file_type().is_dir() {
                continue;
            }
            let p = f.path();
            if f.depth() > 0
                && (suppressed(f.file_name().to_str().unwrap_or(""))
                    || files::protected(p)
                    || fs::symlink_metadata(p).map_or(true, |m| files::invalid(&m, true)))
            {
                walk.skip_current_dir();
                continue;
            }
            {
                let mut s = progress();
                s.path = p.to_string_lossy().into_owned();
                s.files += 1;
            }
            let names = match markers(p) {
                Ok(n) => n,
                Err(e) => {
                    if strict {
                        return Err(e);
                    }
                    progress().skipped += 1;
                    walk.skip_current_dir();
                    continue;
                }
            };
            if f.depth() > 0 && names.contains("pyvenv.cfg") {
                walk.skip_current_dir();
                continue;
            }
            if let Some(d) = rules::detect(p, &names) {
                ensure!(
                    out.len() < MAX_PROJECTS,
                    "Too many projects. Choose a smaller location."
                );
                out.insert(p.to_path_buf(), d);
            }
        }
    }
    Ok(out)
}
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Item {
    path: String,
    size: u64,
    directory: bool,
    mode: u32,
    modified: i64,
    #[serde(skip)]
    stamp: String,
    #[serde(skip)]
    id: String,
    #[serde(skip)]
    metadata_loss: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    copy_from: Option<String>,
    #[serde(skip)]
    link_stamp: String,
    #[serde(skip)]
    category: String,
    #[serde(skip)]
    artifact: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    reason: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    hash: Option<String>,
    #[serde(default)]
    sensitive: bool,
}
impl Item {
    fn excluded(&self) -> bool {
        self.reason.is_some()
    }
}
struct Tree {
    root: PathBuf,
    surrounding: BTreeMap<PathBuf, MarkerStatus>,
    identity: (u64, u64),
    root_stamp: String,
    copy_links: bool,
    items: Vec<Item>,
    projects: BTreeMap<PathBuf, rules::Detection>,
    warnings: BTreeSet<String>,
    blocked: bool,
    total: u64,
    excluded: u64,
}
#[cfg(unix)]
fn mode(m: &fs::Metadata) -> u32 {
    use std::os::unix::fs::PermissionsExt;
    m.permissions().mode() & 0o777
}
#[cfg(windows)]
fn mode(m: &fs::Metadata) -> u32 {
    if m.is_dir() { 0o755 } else { 0o644 }
}

#[cfg(target_os = "macos")]
fn extra(p: &Path, m: &fs::Metadata) -> bool {
    use std::os::macos::fs::MetadataExt;
    use std::os::unix::ffi::OsStrExt;
    use std::os::unix::fs::MetadataExt as UnixMetadata;
    if m.st_flags() != 0
        || UnixMetadata::mode(m) & 0o7000 != 0
        || UnixMetadata::uid(m) != unsafe { libc::geteuid() }
    {
        return true;
    }
    let Ok(c) = CString::new(p.as_os_str().as_bytes()) else {
        return true;
    };
    // macOS extended ACLs are independent of POSIX permissions.
    unsafe extern "C" {
        fn acl_get_file(path: *const libc::c_char, kind: i32) -> *mut libc::c_void;
        fn acl_get_entry(acl: *mut libc::c_void, id: i32, entry: *mut *mut libc::c_void) -> i32;
        fn acl_free(obj: *mut libc::c_void) -> i32;
    }
    unsafe {
        if libc::listxattr(c.as_ptr(), std::ptr::null_mut(), 0, libc::XATTR_NOFOLLOW) != 0 {
            return true;
        }
        let acl = acl_get_file(c.as_ptr(), 0x100);
        if acl.is_null() {
            return std::io::Error::last_os_error().raw_os_error() != Some(libc::ENOENT);
        }
        let mut entry = std::ptr::null_mut();
        let has = acl_get_entry(acl, 0, &mut entry) == 0;
        acl_free(acl);
        has
    }
}
#[cfg(not(target_os = "macos"))]
fn extra(_p: &Path, _m: &fs::Metadata) -> bool {
    true
}

fn classification(
    owner: &Path,
    path: &Path,
    tech: &BTreeSet<String>,
    git: bool,
) -> Result<(&'static str, Option<String>, Option<String>)> {
    let rel = relative(owner, path)?;
    let name = path.file_name().unwrap().to_string_lossy();
    if rel.split('/').any(|s| s == ".git") {
        return Ok(("Git history", None, None));
    }
    if sensitive(&name)
        || rel.split('/').any(|s| {
            matches!(
                s,
                "vendor"
                    | "third_party"
                    | "third-party"
                    | "patches"
                    | ".idea"
                    | ".vscode"
                    | ".yarn"
            )
        })
        || matches!(
            name.as_ref(),
            "Cargo.lock"
                | "pubspec.lock"
                | "package.json"
                | "pubspec.yaml"
                | "Cargo.toml"
                | "pom.xml"
                | "gradlew"
                | "mvnw"
                | "build.gradle"
                | "build.gradle.kts"
                | "go.mod"
                | "go.sum"
                | "yarn.lock"
                | "package-lock.json"
                | "pnpm-lock.yaml"
                | "pyproject.toml"
                | "requirements.txt"
                | "Podfile.lock"
        )
    {
        return Ok(("Protected", None, None));
    }
    let mut key = PathBuf::new();
    for part in rel.split('/').take(rel.split('/').count() - 1) {
        key.push(part);
        if !artifact(part) {
            continue;
        }
        let folder = owner.join(&key);
        let bucket = if matches!(part, "node_modules" | "Pods" | "venv" | ".venv") {
            "Dependencies"
        } else if matches!(
            part,
            ".next"
                | ".vite"
                | ".nuxt"
                | ".turbo"
                | ".gradle"
                | ".dart_tool"
                | "__pycache__"
                | ".pytest_cache"
                | ".mypy_cache"
                | ".ruff_cache"
        ) {
            "Caches"
        } else {
            "Build output"
        };
        let rest = path.strip_prefix(&folder)?;
        let ext = path.extension().and_then(|v| v.to_str()).unwrap_or("");
        let mut rule = None;
        if !git {
            if part == "target"
                && tech.contains("Cargo")
                && folder.join(".rustc_info.json").is_file()
                && rules::read(&folder, "CACHEDIR.TAG")
                    .starts_with("Signature: 8a477f597d28d172789f06886806bc55")
                && (rest.starts_with("debug/deps") || rest.starts_with("release/deps"))
                && matches!(ext, "rmeta" | "rlib" | "o" | "d")
                && name.rsplit_once('-').is_some_and(|(_, s)| {
                    s.split('.')
                        .next()
                        .is_some_and(|h| h.len() >= 8 && h.chars().all(|c| c.is_ascii_hexdigit()))
                })
            {
                rule = Some("Cargo cache signature and fingerprinted compiler output");
            } else if part == "__pycache__"
                && tech.contains("Python")
                && ext == "pyc"
                && let Some((stem, suffix)) = name.split_once(".cpython-")
                && suffix.ends_with(".pyc")
                && folder
                    .parent()
                    .unwrap()
                    .join(format!("{stem}.py"))
                    .is_file()
            {
                let mut header = [0u8; 16];
                if files::open(text(path)?)?.read_exact(&mut header).is_ok()
                    && header[2..4] == [13, 10]
                {
                    rule = Some("Python bytecode header with matching source");
                }
            } else if part == ".dart_tool"
                && tech.contains("Flutter")
                && rest.starts_with("flutter_build")
                && matches!(name.as_ref(), "app.dill" | "kernel_blob.bin")
                && rest
                    .parent()
                    .and_then(Path::file_name)
                    .and_then(|s| s.to_str())
                    .is_some_and(|v| v.len() == 32 && v.bytes().all(|b| b.is_ascii_hexdigit()))
            {
                let mut magic = [0u8; 4];
                if files::open(text(path)?)?.read_exact(&mut magic).is_ok()
                    && magic == [0x90, 0xab, 0xcd, 0xef]
                {
                    rule = Some("Flutter kernel signature inside a fingerprinted build");
                }
            } else if part == ".dart_tool"
                && tech.contains("Dart")
                && rest == Path::new("package_config.json")
                && serde_json::from_str::<Value>(&rules::read(&folder, "package_config.json"))
                    .is_ok_and(|v| v["generator"] == "pub" && v["packages"].is_array())
            {
                rule = Some("Generated Dart package resolution with pub signature");
            } else if ((part == "target" && tech.contains("Maven") && rest.starts_with("classes"))
                || (part == "build" && tech.contains("Gradle") && rest.starts_with("classes")))
                && ext == "class"
                && let Some(stem) = path.file_stem().and_then(|s| s.to_str())
                && owner.join("src/main/java").is_dir()
                && !stem.contains('$')
            {
                let mut magic = [0u8; 4];
                if files::open(text(path)?)?.read_exact(&mut magic).is_ok()
                    && magic == [202, 254, 186, 190]
                    && rest.ancestors().any(|a| a == Path::new("classes"))
                    && owner
                        .join("src/main/java")
                        .join(rest.strip_prefix("classes").unwrap())
                        .with_extension("java")
                        .is_file()
                {
                    rule = Some("Java compiler output with matching source");
                }
            }
        }
        return Ok((
            bucket,
            Some(text(&folder)?.to_owned()),
            rule.map(str::to_owned),
        ));
    }
    let ext = path.extension().and_then(|s| s.to_str()).unwrap_or("");
    let bucket = match ext {
        "rs" | "dart" | "c" | "cpp" | "py" | "js" | "ts" | "kt" | "java" | "swift" | "cs"
        | "go" | "h" | "rb" | "php" | "tsx" | "jsx" | "html" | "css" | "vue" | "svelte" => {
            "Source code"
        }
        "db" | "sqlite" | "sqlite3" | "ipynb" | "pt" | "bin" | "pth" | "ckpt" | "safetensors"
        | "onnx" | "lock" | "toml" | "yml" | "yaml" | "md" | "json" | "sh" | "bat" | "ps1" => {
            "Protected"
        }
        _ if matches!(files::category(&name), "Images" | "Videos" | "Music")
            || matches!(ext, "ttf" | "otf" | "woff" | "cr2" | "nef" | "arw") =>
        {
            "Assets"
        }
        _ => "Unknown",
    };
    Ok((bucket, None, None))
}

// Resolve only lexical paths into the already inventoried regular files.
// Never open the link itself or canonicalize a user-supplied target.
fn link_name(root: &Path, path: &Path) -> Result<String> {
    use std::path::Component;
    let mut rel = path.strip_prefix(root)?.parent().unwrap().to_path_buf();
    let mut normal = false;
    let raw = fs::read_link(path)?;
    ensure!(
        !text(&raw)?.ends_with('/') && !text(&raw)?.ends_with("/."),
        "Directory link"
    );
    for c in raw.components() {
        match c {
            Component::CurDir => (),
            Component::Normal(n) => {
                normal = true;
                rel.push(n);
            }
            Component::ParentDir if !normal && rel.pop() => (),
            _ => bail!("Only relative, internal file links can be copied"),
        }
    }
    let target = relative(root, &root.join(rel))?;
    portable(&target)?;
    ensure!(
        !target.split('/').any(|p| p.eq_ignore_ascii_case(".git")),
        "Git metadata link"
    );
    Ok(target)
}
fn inventory(
    root: &Path,
    projects: BTreeMap<PathBuf, rules::Detection>,
    strict: bool,
    copy_links: bool,
) -> Result<Tree> {
    let identity = files::directory_identity(root)?;
    let root_stamp = files::inspected(text(root)?, &fs::symlink_metadata(root)?)?.stamp;
    let mut warnings = BTreeSet::from([REPRO.to_owned()]);
    let mut blocked = false;
    let mut items = Vec::new();
    let mut links = Vec::new();
    let mut bytes = 0usize;
    let mut names = HashSet::new();
    let mut total = 0u64;
    let mut excluded = 0;
    let surrounding = surrounding(root);
    let git = marker_status(&root.join(".git")).is_some()
        || surrounding.keys().any(|p| p.ends_with(".git"))
        || projects.values().any(|p| !p.git.is_empty());
    if git {
        warnings.insert("Git context detected or uncertain. All potential artifacts are retained to protect tracked and local changes.".into());
    }
    if !surrounding.is_empty() {
        warnings.insert(
            "A parent project or workspace may be outside this archive. Keep the original.".into(),
        );
        blocked = true;
    }
    for p in projects.values() {
        warnings.extend(p.warnings.clone());
        if p.confidence != "High" || p.git == "Linked Git" {
            blocked = true;
        }
    }
    if warnings.iter().any(|s| {
        s.contains("outside")
            || s.contains("external")
            || s.contains("local") && !s.starts_with("Git context")
            || s.contains("Local,")
            || s.contains("Submodules")
            || s.contains("LFS")
            || s.contains("patched")
            || s.contains("workspace")
    }) {
        blocked = true;
    }
    if strict && extra(root, &fs::symlink_metadata(root)?) {
        blocked = true;
        warnings.insert(METADATA.into());
    }
    let mut nested_git = false;
    let mut walker = WalkDir::new(root)
        .min_depth(1)
        .follow_root_links(false)
        .max_open(24)
        .into_iter();
    while let Some(next) = walker.next() {
        check()?;
        let entry = match next {
            Ok(e) => e,
            Err(e) => {
                if strict {
                    return Err(e.into());
                }
                blocked = true;
                warnings.insert("Incomplete inventory. An entry was inaccessible.".into());
                continue;
            }
        };
        let path = entry.path();
        let file_name = entry.file_name().to_string_lossy();
        nested_git |= file_name.eq_ignore_ascii_case(".git");
        if entry.file_type().is_symlink() && !managed(&file_name) && !file_name.ends_with(".icloud")
        {
            if !strict {
                warnings.insert("Contains links. Only internal file links can be copied as regular files with explicit approval.".into());
                blocked = true;
                continue;
            }
            ensure!(
                copy_links && cfg!(unix),
                "Link found. Review the internal file link option or keep this project intact."
            );
            let rel = relative(root, path)?;
            let stamp = files::inspected(text(path)?, &fs::symlink_metadata(path)?)?.stamp;
            let target = link_name(root, path)?;
            bytes += rel.len() + target.len();
            ensure!(
                items.len() + links.len() < MAX_ENTRIES
                    && bytes <= MAX_NAMES
                    && entry.depth() < MAX_DEPTH
                    && names.insert(portable(&rel)?)
                    && !rel.split('/').any(|p| p.eq_ignore_ascii_case(".git")),
                "Unsafe or excessive file links"
            );
            links.push((rel, target, stamp));
            continue;
        }
        if managed(&file_name)
            || file_name.ends_with(".icloud")
            || entry.file_type().is_symlink()
            || (!entry.file_type().is_dir() && !entry.file_type().is_file())
        {
            ensure!(
                !strict,
                "Contains a link, managed bundle, placeholder or special file. No archive was created."
            );
            if entry.file_type().is_dir() {
                walker.skip_current_dir();
            }
            blocked = true;
            warnings.insert(
                "Contains links, managed or unsupported items. Archiving is blocked.".into(),
            );
            continue;
        }
        let m = fs::symlink_metadata(path)?;
        if files::invalid(&m, true) {
            ensure!(!strict, "Linked or offline item");
            if entry.file_type().is_dir() {
                walker.skip_current_dir();
            }
            blocked = true;
            warnings.insert("Unavailable content. Reconnect the storage location.".into());
            continue;
        }
        let rel = relative(root, path)?;
        bytes += rel.len();
        ensure!(
            items.len() + links.len() < MAX_ENTRIES
                && bytes <= MAX_NAMES
                && entry.depth() < MAX_DEPTH,
            "Project exceeds the safe inventory limit. Select a smaller component."
        );
        if strict {
            ensure!(
                names.insert(portable(&rel)?),
                "Case or Unicode filename collision"
            );
        }
        let sensitive = sensitive(&file_name);
        if sensitive {
            warnings.insert(SECRET.into());
        }
        if file_name == "pyvenv.cfg"
            || file_name.ends_with(".egg-link")
            || file_name == "direct_url.json"
            || file_name.ends_with(".pth")
        {
            warnings.insert(
                "Environment or editable installation detected. Recreate it with the correct SDK."
                    .into(),
            );
            blocked = true;
        }
        let directory = m.is_dir();
        let e = files::inspected(text(path)?, &m)?;
        let (category, artifact, mut reason) = if directory {
            ("Folder", None, None)
        } else {
            let owner = path
                .ancestors()
                .skip(1)
                .find(|p| projects.contains_key(*p))
                .unwrap_or(root);
            classification(owner, path, &projects[owner].technologies, git)?
        };
        if e.identity.split(':').next() != Some(&identity.0.to_string()) {
            ensure!(!strict, "A mounted filesystem crosses the project boundary");
            blocked = true;
            warnings.insert("Project spans multiple filesystems.".into());
        }
        let metadata_loss = (!directory && e.links != 1) || strict && extra(path, &m);
        if metadata_loss {
            blocked = true;
            if e.links != 1 {
                reason = None;
            }
            warnings.insert(METADATA.into());
        }
        let size = if directory { 0 } else { m.len() };
        total = total
            .checked_add(size)
            .ok_or_else(|| anyhow::anyhow!("Size overflow"))?;
        if reason.is_some() {
            excluded += size;
        }
        if file_name == "vendor" || file_name == "patches" || file_name == "node_modules" {
            warnings.insert(
                "Installed and vendored packages can contain unique local edits. Review any proposed omissions."
                    .into(),
            );
        }
        if strict
            && !directory
            && (reason.is_some() || cfg!(windows))
            && files::require_single_stream(&e).is_err()
        {
            bail!("Cannot verify extra data streams. Keep this project intact.");
        }
        items.push(Item {
            path: rel,
            size,
            directory,
            mode: mode(&m),
            modified: e.modified,
            stamp: e.stamp,
            id: e.identity,
            metadata_loss,
            copy_from: None,
            link_stamp: String::new(),
            category: category.into(),
            artifact,
            reason,
            hash: None,
            sensitive,
        });
        let mut p = progress();
        p.files += 1;
        p.bytes += size;
        if p.files.is_multiple_of(100) {
            p.path = text(path)?.into();
        }
    }
    if !links.is_empty() {
        let mut regular = BTreeMap::new();
        for (index, item) in items.iter().enumerate().filter(|(_, i)| !i.directory) {
            regular.insert(item.path.clone(), index);
        }
        for (rel, target, stamp) in links {
            check()?;
            let Some(&index) = regular.get(&target) else {
                bail!(
                    "Link target must be an inventoried regular file. Chains and directory links are unsupported."
                );
            };
            let original = &mut items[index];
            if original.reason.take().is_some() {
                excluded -= original.size;
            }
            let mut copy = original.clone();
            copy.sensitive |= sensitive(&rel);
            if copy.sensitive {
                warnings.insert(SECRET.into());
            }
            copy.category = "Internal link copy".into();
            copy.artifact = None;
            copy.path = rel;
            copy.copy_from = Some(target);
            copy.link_stamp = stamp;
            total = total
                .checked_add(copy.size)
                .ok_or_else(|| anyhow::anyhow!("Size overflow"))?;
            items.push(copy);
        }
        blocked = true;
        warnings.insert("Internal file links become independent copies. Logical totals include those bytes. Keep the original for link semantics.".into());
    }
    if nested_git && !git {
        for i in &mut items {
            i.reason = None;
        }
        excluded = 0;
        blocked = true;
        warnings.insert("Nested Git data detected. Keep all artifacts and the original.".into());
    }
    items.sort_unstable_by(|a, b| a.path.cmp(&b.path));
    ensure!(
        files::directory_identity(root)? == identity,
        "Project location changed"
    );
    Ok(Tree {
        root: root.to_owned(),
        surrounding,
        identity,
        root_stamp,
        copy_links,
        items,
        projects,
        warnings,
        blocked,
        total,
        excluded,
    })
}

fn describe(tree: &Tree, owner: &Path, d: &rules::Detection) -> Result<Value> {
    let mut breakdown = BTreeMap::<String, u64>::new();
    let mut candidates = BTreeMap::<(String, bool), (u64, String)>::new();
    let (mut size, mut excluded, mut modified) = (0, 0, 0);
    let rel = owner.strip_prefix(&tree.root)?;
    for i in tree
        .items
        .iter()
        .filter(|i| Path::new(&i.path).starts_with(rel))
    {
        size += i.size;
        modified = modified.max(i.modified);
        if !i.directory {
            *breakdown.entry(i.category.clone()).or_default() += i.size;
        }
        if i.excluded() {
            excluded += i.size;
        }
        if let Some(folder) = &i.artifact {
            let a = candidates
                .entry((folder.clone(), i.excluded()))
                .or_default();
            a.0 += i.size;
            a.1 = i.reason.clone().unwrap_or_else(|| {
                "No reliable regeneration proof. Contents will be retained.".into()
            });
        }
    }
    let artifacts:Vec<_>=candidates.into_iter().take(256).map(|((p,high),(size,reason))|
        json!({"path":Path::new(&p).strip_prefix(owner).unwrap_or(Path::new(&p)),"key":p,"confidence":if high{"High"}else{"Review"},"size":size,"reason":reason})).collect();
    let parent = owner
        .ancestors()
        .skip(1)
        .find(|p| tree.projects.contains_key(*p));
    Ok(
        json!({"name":owner.file_name().unwrap_or_default().to_string_lossy(),"path":owner,"parent":parent,"size":size,"excluded":excluded,
        "modified":modified,"breakdown":breakdown,"technologies":d.technologies,"commands":d.commands,"versions":d.versions,
        "confidence":d.confidence,"git":d.git,"warnings":tree.warnings,"drive":tree.identity.0.to_string(),"artifacts":artifacts}),
    )
}
fn discover(q: &Value) -> Result<Value> {
    stage("Finding project roots", 0);
    let selected: Vec<String> = serde_json::from_value(q["roots"].clone())?;
    ensure!(
        !selected.is_empty() && selected.len() <= 64,
        "Choose up to 64 locations"
    );
    let mut found = roots(&selected, false, q["recursive"] != false)?;
    if q["hints"] == false {
        found.retain(|_, d| d.confidence != "Hint");
    }
    let mut projects = vec![];
    let mut total = 0;
    let mut excluded = 0;
    stage("Measuring project files", found.len() as u64);
    for root in found
        .keys()
        .filter(|p| !p.ancestors().skip(1).any(|a| found.contains_key(a)))
    {
        let group = found
            .range(root.clone()..)
            .take_while(|(p, _)| p.starts_with(root))
            .map(|(p, d)| (p.clone(), d.clone()))
            .collect();
        let tree = match inventory(root, group, false, false) {
            Ok(tree) => tree,
            Err(e) if CANCEL.load(Relaxed) || found.len() == 1 => return Err(e),
            Err(_) => {
                progress().skipped += 1;
                continue;
            }
        };
        total += tree.total;
        excluded += tree.excluded;
        for (owner, d) in &tree.projects {
            check()?;
            projects.push(describe(&tree, owner, d)?);
            progress().done += 1;
        }
    }
    Ok(json!({"projects":projects,"size":total,"excluded":excluded,"skipped":progress().skipped}))
}
pub fn handle(db: &Connection, q: &Value) -> Result<Value> {
    db.execute_batch("CREATE TABLE IF NOT EXISTS vault_archives(path TEXT PRIMARY KEY, summary TEXT NOT NULL, verified INTEGER NOT NULL)")?;
    match string(q, "cmd")? {
        "vaultDiscover" => {
            let found = discover(q)?;
            db.execute(
                "INSERT OR REPLACE INTO preferences(name,value) VALUES('vaultRecent',?)",
                [q["roots"].to_string()],
            )?;
            Ok(found)
        }
        "vaultPlan" => plan::prepare(db, q),
        "vaultPage" => plan::page(q),
        "vaultRun" => plan::run(db, q),
        "vaultRecycle" => plan::recycle(db, q),
        "vaultVerify" | "vaultRestore" => archive::access(db, q),
        "vaultForget" => {
            db.execute(
                "DELETE FROM vault_archives WHERE path=?",
                [string(q, "path")?],
            )?;
            Ok(json!({"forgotten":true}))
        }
        "vaultLibrary" => {
            let mut list = store::collect(
                db,
                "SELECT summary FROM vault_archives ORDER BY verified DESC,rowid DESC LIMIT 500",
                [],
                |r| Ok(serde_json::from_str::<Value>(&r.get::<_, String>(0)?).unwrap_or_default()),
            )?;
            for entry in &mut list {
                check()?;
                let same = entry["path"]
                    .as_str()
                    .and_then(|p| files::inspect(p).ok())
                    .is_some_and(|f| entry["stamp"] == f.stamp);
                entry["verified"] = json!(same);
            }
            let locations: String = db.query_row(
                "SELECT COALESCE((SELECT value FROM preferences WHERE name='vaultRecent'),'[]')",
                [],
                |r| r.get(0),
            )?;
            Ok(json!({"archives":list,"recent":serde_json::from_str::<Value>(&locations)?}))
        }
        _ => bail!("Unknown vault operation"),
    }
}

#[cfg(test)]
pub(crate) use plan::test_receipt_revalidation;
