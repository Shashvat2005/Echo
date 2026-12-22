use super::*;
use files::*;
use rusqlite::{Connection, params};
use std::{
    collections::{BTreeSet, HashSet},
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
    let mut groups = BTreeSet::<i64>::new();
    for f in &selected {
        groups.insert(db.query_row(
            "SELECT gid FROM files WHERE id=? AND scan=? AND gid IS NOT NULL",
            params![f, id],
            |r| r.get(0),
        )?);
    }
    let mut actions = vec![];
    let mut rows = vec![];
    for group in groups {
        let mut stmt = db.prepare_cached(
            "SELECT id,path,stamp,hash FROM files WHERE gid=? AND scan=? ORDER BY path",
        )?;
        let members = stmt
            .query_map(params![group, id], |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                    r.get::<_, String>(3)?,
                ))
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        let mut survivors = vec![];
        let mut targets = vec![];
        for (key, path, stamp, hash) in members {
            check()?;
            safe_path(Path::new(&path))?;
            let e = inspect(&path)?;
            ensure!(
                e.stamp == stamp,
                "Changed since scan. Rescan before cleanup."
            );
            if selected.contains(&key) {
                ensure!(e.links == 1, "Hard-linked files cannot be removed");
                targets.push((e, hash));
            } else {
                survivors.push(e)
            }
        }
        let keeper = survivors
            .first()
            .ok_or_else(|| anyhow::anyhow!("Keep at least one copy in every group"))?;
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
            equal(&a.target, &a.keeper, Some(&a.hash))?;
            recycle(path)
        })? {
            moved += 1
        }
    }
    Ok(json!({"completed":moved,"remaining":p.actions.len()-moved}))
}
#[cfg(target_os = "macos")]
pub fn trash(path: &str) -> Result<()> {
    use objc2_foundation::{NSFileManager, NSString, NSURL};
    let url = NSURL::fileURLWithPath_isDirectory(&NSString::from_str(path), false);
    NSFileManager::defaultManager()
        .trashItemAtURL_resultingItemURL_error(&url, None)
        .map_err(|e| anyhow::anyhow!("{e}"))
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
