use super::*;
use files::*;
use rusqlite::Connection;
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::{Read, Write},
    path::{Path, PathBuf},
};
use walkdir::WalkDir;

struct CopyItem {
    source: Entry,
    hash: String,
    to: PathBuf,
}
struct Merge {
    token: u64,
    db: String,
    root: PathBuf,
    items: Vec<CopyItem>,
}
static MERGE: Mutex<Option<Merge>> = Mutex::new(None);

fn contents(root: &Path) -> Result<Vec<(Entry, String)>> {
    let mut entries = vec![];
    for d in WalkDir::new(root)
        .follow_root_links(false)
        .sort_by_file_name()
    {
        check()?;
        let d = d?;
        let p = d.path();
        let name = p
            .to_str()
            .ok_or_else(|| anyhow::anyhow!("Unsupported path"))?;
        safe_path(p)?;
        ensure!(!name.ends_with(".icloud"), "Cloud placeholder in folder");
        if d.file_type().is_dir() {
            continue;
        }
        let e = inspect(name)?;
        progress().path = e.path.clone();
        let hash = digest(&e.path, &e.stamp, false)?;
        progress().files += 1;
        entries.push((e, hash));
    }
    Ok(entries)
}
fn directory(p: &str) -> Result<PathBuf> {
    ensure!(
        !invalid(&fs::symlink_metadata(p)?, true),
        "Linked or offline folder"
    );
    let root = fs::canonicalize(p)?;
    safe_path(&root)?;
    ensure!(root.is_dir(), "Select a folder");
    Ok(root)
}
pub fn handle(db: &Connection, q: &Value) -> Result<Value> {
    if q["cmd"] == "merge" {
        return apply(db, q);
    }
    *MERGE.lock().unwrap() = None;
    let (left, right) = (
        directory(string(q, "left")?)?,
        directory(string(q, "right")?)?,
    );
    ensure!(
        !left.starts_with(&right) && !right.starts_with(&left),
        "Choose separate, non-overlapping folders"
    );
    stage("Comparing folder contents", 0);
    let a = contents(&left)?;
    let b = contents(&right)?;
    let (l, r) = (a.len(), b.len());
    let mut matches = BTreeMap::<String, Vec<Entry>>::new();
    for (e, h) in b {
        matches.entry(h).or_default().push(e);
    }
    let mut rows = vec![];
    if q["cmd"] == "compare" {
        let mut shared = 0usize;
        for (e, h) in a {
            let other = matches.get_mut(&h).and_then(Vec::pop);
            if other.is_some() {
                shared += 1;
            }
            rows.push(json!({"left":e.path,"right":other.map(|o|o.path).unwrap_or_default()}));
        }
        for e in matches.into_values().flatten() {
            rows.push(json!({"left":"","right":e.path}))
        }
        let kind = if shared == l && l == r {
            "Identical contents"
        } else if shared == l.min(r) {
            "Subset"
        } else if shared > 0 {
            "Similar folders"
        } else {
            "Different folders"
        };
        let percent = if l + r == 0 {
            100.0
        } else {
            100.0 * shared as f64 / (l + r - shared) as f64
        };
        return Ok(
            json!({"shared":shared,"leftCount":l,"rightCount":r,"kind":kind,"percent":percent,"rows":rows}),
        );
    }
    let mut items = vec![];
    let mut used = BTreeSet::new();
    for (e, h) in a {
        check()?;
        if let Some(other) = matches.get(&h).and_then(|m| m.first()) {
            if e.identity != other.identity {
                equal(&e, other, Some(&h))?;
            }
            rows.push(json!({"path":e.path,"other":other.path,"action":"Skip identical"}));
            continue;
        }
        let base = right.join(Path::new(&e.path).strip_prefix(&left)?);
        let mut to = base.clone();
        let mut i = 1;
        while to.try_exists()? || !used.insert(to.to_string_lossy().to_lowercase()) {
            i += 1;
            let ext = base
                .extension()
                .map(|x| format!(".{}", x.to_string_lossy()))
                .unwrap_or_default();
            to = base.with_file_name(format!(
                "{} ({i}){ext}",
                base.file_stem().unwrap().to_string_lossy()
            ));
        }
        ensure!(!protected(&to), "Protected destination");
        safety::allow_write(db, &to)?;
        rows.push(json!({"path":e.path,"other":to,"action":if i==1{"Copy"}else{"Keep both"}}));
        items.push(CopyItem {
            source: e,
            hash: h,
            to,
        });
    }
    let token = safety::token();
    *MERGE.lock().unwrap() = Some(Merge {
        token,
        db: string(q, "db")?.into(),
        root: right,
        items,
    });
    Ok(json!({"rows":rows,"token":token}))
}
fn copy(root: &Path, item: &CopyItem) -> Result<()> {
    let mut src = checked(&item.source.path, &item.source.stamp)?;
    let parent = item.to.parent().unwrap();
    let mut dir = root.to_owned();
    safe_path(root)?;
    for part in parent.strip_prefix(root)?.components() {
        dir.push(part);
        if !dir.try_exists()? {
            fs::create_dir(&dir)?;
        }
        safe_path(&dir)?;
        ensure!(dir.is_dir(), "Conflicting parent path");
    }
    ensure!(!item.to.try_exists()?, "Destination already exists");
    let mut out = tempfile::Builder::new()
        .prefix(".echo-copy-")
        .tempfile_in(parent)?;
    let mut buf = vec![0; 262144];
    loop {
        check()?;
        let n = src.read(&mut buf)?;
        if n == 0 {
            break;
        }
        out.write_all(&buf[..n])?;
    }
    out.as_file().sync_all()?;
    let staging = inspect(out.path().to_str().unwrap())?;
    equal(&item.source, &staging, Some(&item.hash))?;
    safe_path(parent)?;
    check()?;
    out.persist_noclobber(&item.to)?;
    Ok(())
}
fn apply(db: &Connection, q: &Value) -> Result<Value> {
    let m = MERGE
        .lock()
        .unwrap()
        .take()
        .ok_or_else(|| anyhow::anyhow!("Review the merge again"))?;
    ensure!(
        q["confirmed"] == true && q["token"] == m.token && q["db"] == m.db,
        "Confirmation mismatch"
    );
    stage("Copying unique files", m.items.len() as u64);
    let mut completed = 0;
    for item in &m.items {
        if check().is_err() {
            break;
        }
        progress().path = item.source.path.clone();
        if safety::journal(
            db,
            "Merge",
            &item.source.path,
            item.to.to_str().unwrap(),
            || {
                safety::allow_write(db, &item.to)?;
                copy(&m.root, item)
            },
        )? {
            completed += 1;
        }
    }
    Ok(json!({"completed":completed,"remaining":m.items.len()-completed}))
}
