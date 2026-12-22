use super::*;
use files::*;
use rusqlite::{Connection, OptionalExtension, params};
use std::{
    collections::{BTreeMap, HashSet},
    path::Path,
    sync::atomic::AtomicU64,
};

struct Action {
    target: Entry,
    keeper: Entry,
    hash: String,
}
struct Plan {
    token: u64,
    db: String,
    actions: Vec<Action>,
}
static PLAN: Mutex<Option<Plan>> = Mutex::new(None);
static NEXT: AtomicU64 = AtomicU64::new(1);
pub fn token() -> u64 {
    NEXT.fetch_add(1, Relaxed)
}
/// Older Echo instances may have stale confirmations. Serialize writes and
/// startup recovery for a database without blocking read-only history queries.
pub fn operation_lock(db_path: &str) -> Result<std::fs::File> {
    let file = std::fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .read(true)
        .write(true)
        .open(format!("{db_path}.operations"))?;
    file.try_lock()
        .map_err(|_| anyhow::anyhow!("Another Echo operation is active"))?;
    Ok(file)
}

pub fn allow_write(db: &Connection, path: &Path) -> Result<()> {
    let raw: Option<String> = db
        .query_row(
            "SELECT value FROM preferences WHERE name='protected'",
            [],
            |r| r.get(0),
        )
        .optional()?;
    if let Some(raw) = raw {
        let roots: Vec<String> = serde_json::from_str(&raw)?;
        let key = |p: &Path| {
            let s = p.to_string_lossy().to_lowercase();
            #[cfg(windows)]
            let s = if let Some(unc) = s.strip_prefix(r"\\?\unc\") {
                format!(r"\\{unc}")
            } else {
                s.strip_prefix(r"\\?\").unwrap_or(&s).to_owned()
            };
            std::path::PathBuf::from(s)
        };
        let lower = key(path);
        for root in roots {
            ensure!(
                !lower.starts_with(key(Path::new(&root)))
                    && !std::fs::canonicalize(&root)
                        .is_ok_and(|resolved| lower.starts_with(key(&resolved))),
                "This folder is protected in Preferences"
            );
        }
    }
    Ok(())
}

fn live(path: &str, stamp: &str) -> Result<Entry> {
    safe_path(Path::new(path))?;
    let e = inspect(path)?;
    ensure!(
        e.stamp == stamp,
        "Changed since scan. Rescan before cleanup."
    );
    Ok(e)
}
pub fn plan(db: &Connection, id: i64, q: &Value) -> Result<Value> {
    *PLAN.lock().unwrap() = None;
    let requested: Vec<i64> = serde_json::from_value(q["selected"].clone())?;
    let selected: HashSet<_> = requested.iter().copied().collect();
    ensure!(
        !selected.is_empty() && selected.len() == requested.len(),
        "Empty or overlapping selections"
    );
    ensure!(
        db.query_row("SELECT state FROM scans WHERE id=?", [id], |r| r
            .get::<_, String>(0))?
            == "Complete",
        "Incomplete scan"
    );
    // Resolve only selected targets plus one unselected survivor per group.
    // Keep ordering deterministic and avoid materializing a million-member set.
    let mut groups = BTreeMap::<i64, Vec<(Entry, String)>>::new();
    let mut lookup = db.prepare_cached(
        "SELECT gid,path,stamp,hash FROM files WHERE id=? AND scan=? AND gid IS NOT NULL",
    )?;
    for key in requested {
        check()?;
        let (group, path, stamp, hash): (i64, String, String, String) = lookup
            .query_row(params![key, id], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?))
            })?;
        allow_write(db, Path::new(&path))?;
        let e = live(&path, &stamp)?;
        require_single_stream(&e)?;
        ensure!(e.links == 1, "Hard-linked files cannot be removed");
        groups.entry(group).or_default().push((e, hash));
    }
    let mut actions = vec![];
    let mut rows = vec![];
    for (group, targets) in groups {
        let mut stmt = db.prepare_cached(
            "SELECT id,path,stamp FROM files WHERE gid=? AND scan=? ORDER BY path,id",
        )?;
        let mut candidates = stmt.query(params![group, id])?;
        let keeper = loop {
            check()?;
            let row = candidates
                .next()?
                .ok_or_else(|| anyhow::anyhow!("Keep at least one copy in every group"))?;
            if !selected.contains(&row.get::<_, i64>(0)?) {
                break live(&row.get::<_, String>(1)?, &row.get::<_, String>(2)?)?;
            }
        };
        for (target, hash) in targets {
            rows.push(json!({"path":target.path,"other":keeper.path,"size":target.size,"action":"Recycle"}));
            actions.push(Action {
                target,
                keeper: keeper.clone(),
                hash,
            });
        }
    }
    ensure!(actions.len() == selected.len(), "Stale selection");
    let token = token();
    *PLAN.lock().unwrap() = Some(Plan {
        token,
        db: string(q, "db")?.into(),
        actions,
    });
    Ok(json!({"token":token,"rows":rows}))
}
pub fn journal(
    db: &Connection,
    kind: &str,
    path: &str,
    other: &str,
    op: impl FnOnce() -> Result<()>,
) -> Result<bool> {
    db.execute(
        "INSERT INTO journal(kind,path,other,state) VALUES(?,?,?,'Pending')",
        params![kind, path, other],
    )?;
    let key = db.last_insert_rowid();
    let result = op();
    let state = match &result {
        Ok(_) => "Complete".into(),
        Err(e) => format!("Check files · {e:#}"),
    };
    db.execute(
        "UPDATE journal SET state=? WHERE rowid=?",
        params![state, key],
    )?;
    progress().done += 1;
    Ok(result.is_ok())
}
pub fn confirm(db: &Connection, q: &Value, recycle: impl Fn(&str) -> Result<()>) -> Result<Value> {
    let p = PLAN
        .lock()
        .unwrap()
        .take()
        .ok_or_else(|| anyhow::anyhow!("Review the plan again"))?;
    ensure!(
        q["confirmed"] == true && q["token"] == p.token && q["db"] == p.db,
        "Confirmation mismatch"
    );
    stage("Verifying and recycling", p.actions.len() as u64);
    let mut moved = 0;
    for a in &p.actions {
        if check().is_err() {
            break;
        }
        let path = &a.target.path;
        progress().path = path.clone();
        if journal(db, "Recycle", path, &a.keeper.path, || {
            allow_write(db, Path::new(path))?;
            // Pin both objects across verification and handoff to the OS.
            let _keeper = checked(&a.keeper.path, &a.keeper.stamp)?;
            let _target = checked(path, &a.target.stamp)?;
            require_single_stream(&a.target)?;
            equal(&a.target, &a.keeper, Some(&a.hash))?;
            let parent = directory_identity(Path::new(path).parent().unwrap())?;
            // Bind recovery evidence to this pending journal entry before handoff.
            // Only a completed recycle can subsequently authorize a copy.
            db.execute(
                "INSERT INTO recycle_evidence(operation,path,keeper,digest,stamp,parent)
                        VALUES(?,?,?,?,?,?)",
                params![
                    db.last_insert_rowid(),
                    path,
                    a.keeper.path,
                    a.hash,
                    a.keeper.stamp,
                    serde_json::to_string(&parent)?
                ],
            )?;
            checked(path, &a.target.stamp)?;
            checked(&a.keeper.path, &a.keeper.stamp)?;
            ensure!(!CANCEL.load(Relaxed), "Cancelled");
            recycle(path)
        })? {
            moved += 1
        }
    }
    Ok(json!({"completed":moved,"remaining":p.actions.len()-moved}))
}
#[cfg(target_os = "macos")]
pub fn trash(path: &str) -> Result<()> {
    trash_location(path).map(|_| ())
}
#[cfg(target_os = "macos")]
pub(super) fn trash_location(path: &str) -> Result<Option<String>> {
    use objc2_foundation::{NSFileManager, NSString, NSURL};
    let mut moved = None;
    let url =
        NSURL::fileURLWithPath_isDirectory(&NSString::from_str(path), Path::new(path).is_dir());
    NSFileManager::defaultManager()
        .trashItemAtURL_resultingItemURL_error(&url, Some(&mut moved))
        .map_err(|e| anyhow::anyhow!("{e}"))?;
    Ok(moved.and_then(|url| url.path()).map(|p| p.to_string()))
}
#[cfg(windows)]
pub fn trash(path: &str) -> Result<()> {
    use windows::{
        Win32::{System::Com::*, UI::Shell::*},
        core::HSTRING,
    };
    struct Com;
    impl Drop for Com {
        fn drop(&mut self) {
            unsafe { CoUninitialize() }
        }
    }
    unsafe {
        CoInitializeEx(None, COINIT_APARTMENTTHREADED).ok()?;
        let _com = Com;
        let path = path.strip_prefix(r"\\?\").unwrap_or(path);
        ensure!(
            path.as_bytes().get(1) == Some(&b':'),
            "Only local drive paths can be recycled"
        );
        // Drive letters may be mapped network shares. Do not ask the Shell to
        // recycle remotely, or silently shorten an extended-length pathname.
        let drive = [u16::from(path.as_bytes()[0]), 58, 92, 0];
        let kind = windows_sys::Win32::Storage::FileSystem::GetDriveTypeW(drive.as_ptr());
        ensure!(
            matches!(kind, 2 | 3) && path.encode_utf16().count() < 260,
            "Recycling requires a local fixed or removable drive and a Shell-compatible path"
        );
        let item: IShellItem = SHCreateItemFromParsingName(&HSTRING::from(path), None)?;
        let source: ITransferSource = item.GetParent()?.BindToHandler(None, &BHID_Transfer)?;
        let bin: IShellItem =
            SHGetKnownFolderItem(&FOLDERID_RecycleBinFolder, KF_FLAG_DEFAULT, None)?;
        source.RecycleItem(&item, &bin, 0)?;
    }
    Ok(())
}
#[cfg(not(any(target_os = "macos", windows)))]
pub fn trash(_: &str) -> Result<()> {
    bail!("Native recycle unavailable")
}
