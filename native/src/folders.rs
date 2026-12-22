use super::*;
use files::*;
use rusqlite::{Connection, OptionalExtension, params};
use std::{
    collections::BTreeMap,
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
    root: PathBuf,
    identity: (u64, u64),
    count: usize,
}
impl Merge {
    fn check_destination(&self) -> Result<()> {
        ensure!(
            directory_identity(&self.root)? == self.identity,
            "The destination folder changed. Preview the merge again."
        );
        Ok(())
    }
}

// SQLite owns a private temporary file for the active preview. Do not send
// an unbounded vector of paths through the JSON bridge on every page change.
struct Preview {
    token: u64,
    db: String,
    rows: Connection,
    merge: Option<Merge>,
    counts: BTreeMap<String, usize>,
}
static PREVIEW: Mutex<Option<Preview>> = Mutex::new(None);
impl Preview {
    fn new(q: &Value, destination: &Path) -> Result<Self> {
        let rows = Connection::open("")?;
        rows.execute_batch(
            "PRAGMA cache_size=-4096;
            CREATE TABLE preview(kind TEXT, a TEXT, b TEXT);
            CREATE INDEX by_kind ON preview(kind);
            CREATE TABLE actions(source TEXT, digest TEXT, destination TEXT);
            BEGIN",
        )?;
        let merge = if q["cmd"] == "mergePlan" {
            Some(Merge {
                root: destination.to_owned(),
                identity: directory_identity(destination)?,
                token: safety::token(),
                count: 0,
            })
        } else {
            None
        };
        Ok(Self {
            token: safety::token(),
            db: string(q, "db")?.to_owned(),
            rows,
            merge,
            counts: BTreeMap::new(),
        })
    }
    fn push(&mut self, kind: &str, a: &str, b: &str) -> Result<()> {
        check()?;
        self.rows
            .prepare_cached("INSERT INTO preview VALUES(?,?,?)")?
            .execute([kind, a, b])?;
        for key in [kind, "All"] {
            *self.counts.entry(key.into()).or_default() += 1;
        }
        Ok(())
    }
    fn add_copy(&mut self, source: &Entry, digest: &str, destination: &str) -> Result<()> {
        self.rows
            .prepare_cached("INSERT INTO actions VALUES(?,?,?)")?
            .execute(params![serde_json::to_string(source)?, digest, destination])?;
        self.merge.as_mut().unwrap().count += 1;
        Ok(())
    }
    fn page(&self, filter: &str, offset: i64) -> Result<Value> {
        ensure!(offset >= 0, "Invalid preview offset");
        let query = if filter == "All" {
            "SELECT kind,a,b FROM preview ORDER BY rowid LIMIT 200 OFFSET ?2"
        } else {
            "SELECT kind,a,b FROM preview WHERE kind=?1 ORDER BY rowid LIMIT 200 OFFSET ?2"
        };
        let rows = store::collect(
            &self.rows,
            query,
            rusqlite::params![filter, offset],
            |row| {
                let (kind, a, b): (String, String, String) =
                    (row.get(0)?, row.get(1)?, row.get(2)?);
                Ok(if self.merge.is_some() {
                    json!({"path":a,"other":b,"action":kind})
                } else {
                    json!({"left":a,"right":b})
                })
            },
        )?;
        Ok(
            json!({"preview":self.token,"counts":self.counts,"count":self.counts.get("All").copied().unwrap_or(0),"rows":rows}),
        )
    }
    fn publish(self, extra: Value) -> Result<Value> {
        self.rows.execute_batch("COMMIT; PRAGMA query_only=ON")?;
        let mut out = self.page("All", 0)?;
        out.as_object_mut()
            .unwrap()
            .extend(extra.as_object().unwrap().clone());
        *PREVIEW.lock().unwrap() = Some(self);
        Ok(out)
    }
}

// Sort by path in a private index. Sorting the walk itself buffers every
// sibling in a flat directory. Keep both that and the copy plan off the heap.
fn contents(root: &Path, mut store: impl FnMut(&Entry, &str) -> Result<()>) -> Result<usize> {
    let mut count = 0;
    for d in WalkDir::new(root).follow_root_links(false) {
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
        store(&e, &hash)?;
        progress().files += 1;
        count += 1;
    }
    Ok(count)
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
    if q["cmd"] == "folderPage" {
        let guard = PREVIEW.lock().unwrap();
        let preview = guard
            .as_ref()
            .filter(|p| q["db"] == p.db && q["preview"] == p.token)
            .ok_or_else(|| anyhow::anyhow!("This preview expired. Compare the folders again."))?;
        return preview.page(
            q["filter"].as_str().unwrap_or("All"),
            q["offset"].as_i64().unwrap_or_default(),
        );
    }
    let previous = PREVIEW.lock().unwrap().take();
    if q["cmd"] == "merge" {
        return apply(
            db,
            q,
            previous.ok_or_else(|| anyhow::anyhow!("Review the merge again"))?,
        );
    }
    drop(previous);
    let (left, right) = (
        directory(string(q, "left")?)?,
        directory(string(q, "right")?)?,
    );
    ensure!(
        !left.starts_with(&right) && !right.starts_with(&left),
        "Choose separate, non-overlapping folders"
    );
    stage("Comparing folder contents", 0);
    let mut rows = Preview::new(q, &right)?;
    let encode = |e: &Entry| {
        if q["cmd"] == "mergePlan" {
            serde_json::to_string(e)
        } else {
            Ok(String::new())
        }
    };
    let scratch = Connection::open("")?;
    scratch.execute_batch("PRAGMA cache_size=-8192;
        CREATE TABLE src(path TEXT PRIMARY KEY, digest TEXT, entry TEXT) WITHOUT ROWID;
        CREATE TABLE dest(digest TEXT, path TEXT, entry TEXT, PRIMARY KEY(digest,path)) WITHOUT ROWID;
        CREATE TABLE reserved(path TEXT PRIMARY KEY) WITHOUT ROWID;
        BEGIN")?;
    let mut src = scratch.prepare("INSERT INTO src VALUES(?,?,?)")?;
    let l = contents(&left, |e, h| {
        src.execute(params![e.path, h, encode(e)?])?;
        Ok(())
    })?;
    let mut dest = scratch.prepare("INSERT INTO dest VALUES(?,?,?)")?;
    let r = contents(&right, |e, h| {
        dest.execute(params![h, e.path, encode(e)?])?;
        Ok(())
    })?;
    if q["cmd"] == "compare" {
        let mut shared = 0usize;
        let mut sources = scratch.prepare("SELECT path,digest FROM src ORDER BY path")?;
        let mut iter = sources.query([])?;
        let mut find =
            scratch.prepare("SELECT path FROM dest WHERE digest=? ORDER BY path LIMIT 1")?;
        let mut consume = scratch.prepare("DELETE FROM dest WHERE digest=? AND path=?")?;
        while let Some(row) = iter.next()? {
            check()?;
            let path: String = row.get(0)?;
            let hash: String = row.get(1)?;
            let other: Option<String> = find.query_row([&hash], |r| r.get(0)).optional()?;
            if let Some(other) = other {
                // Pair each destination at most once, even for repeated content.
                consume.execute(params![hash, other])?;
                shared += 1;
                rows.push("Shared", &path, &other)?;
            } else {
                rows.push("Source only", &path, "")?;
            }
        }
        let mut rest = scratch.prepare("SELECT path FROM dest ORDER BY digest,path")?;
        let mut remaining = rest.query([])?;
        while let Some(row) = remaining.next()? {
            rows.push("Destination only", "", &row.get::<_, String>(0)?)?;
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
        return rows.publish(
            json!({"shared":shared,"leftCount":l,"rightCount":r,"kind":kind,"percent":percent}),
        );
    }
    let mut sources = scratch.prepare("SELECT entry,digest FROM src ORDER BY path")?;
    let mut iter = sources.query([])?;
    let mut find =
        scratch.prepare("SELECT entry FROM dest WHERE digest=? ORDER BY path LIMIT 1")?;
    let mut reserve = scratch.prepare("INSERT OR IGNORE INTO reserved VALUES(?)")?;
    while let Some(row) = iter.next()? {
        check()?;
        let e: Entry = serde_json::from_str(&row.get::<_, String>(0)?)?;
        let h: String = row.get(1)?;
        require_single_stream(&e)?;
        let found: Option<String> = find.query_row([&h], |r| r.get(0)).optional()?;
        if let Some(found) = found {
            let other: Entry = serde_json::from_str(&found)?;
            if e.identity != other.identity {
                equal(&e, &other, Some(&h))?;
            }
            rows.push("Skip identical", &e.path, &other.path)?;
            continue;
        }
        let base = right.join(Path::new(&e.path).strip_prefix(&left)?);
        let mut to = base.clone();
        let mut i = 1;
        let mut skip = false;
        while to.try_exists()? || reserve.execute([to.to_string_lossy().to_lowercase()])? == 0 {
            check()?;
            if q["skipConflicts"] == true {
                skip = true;
                break;
            }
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
        if skip {
            rows.push("Skip conflict", &e.path, &to.to_string_lossy())?;
            continue;
        }
        ensure!(!protected(&to), "Protected destination");
        safety::allow_write(db, &to)?;
        rows.push(
            if i == 1 { "Copy" } else { "Keep both" },
            &e.path,
            &to.to_string_lossy(),
        )?;
        rows.add_copy(
            &e,
            &h,
            to.to_str()
                .ok_or_else(|| anyhow::anyhow!("Unsupported path"))?,
        )?;
    }
    let merge = rows.merge.as_ref().unwrap();
    merge.check_destination()?;
    let token = merge.token;
    rows.publish(json!({"token":token}))
}
fn copy(merge: &Merge, item: &CopyItem) -> Result<()> {
    let root = &merge.root;
    require_single_stream(&item.source)?;
    let mut src = checked(&item.source.path, &item.source.stamp)?;
    let parent = item.to.parent().unwrap();
    let mut dir = root.to_owned();
    merge.check_destination()?;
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
    // Never sleep on a pause between the final path checks and publication.
    merge.check_destination()?;
    safe_path(parent)?;
    ensure!(!CANCEL.load(Relaxed), "Cancelled");
    out.persist_noclobber(&item.to)?;
    Ok(())
}
/// Recover bytes only. Never search Trash, move the keeper, replace an existing
/// file or reconstruct from an unverified path in older history.
pub fn restore_copy(db: &Connection, q: &Value) -> Result<Value> {
    ensure!(q["confirmed"] == true, "Confirmation required");
    let to = string(q, "path")?;
    let from = string(q, "other")?;
    let key = q["id"]
        .as_i64()
        .ok_or_else(|| anyhow::anyhow!("Choose a completed operation"))?;
    let (hash, stamp, parent):(String,String,String)=db.query_row(
        "SELECT e.digest,e.stamp,e.parent FROM journal j JOIN recycle_evidence e ON j.rowid=e.operation
         WHERE j.rowid=? AND j.kind='Recycle' AND j.state='Complete'
         AND e.path=j.path AND e.keeper=j.other AND j.path=? AND j.other=?",
        params![key,to,from],|r| Ok((r.get(0)?,r.get(1)?,r.get(2)?)))?;
    let target = PathBuf::from(to);
    let root = target
        .parent()
        .ok_or_else(|| anyhow::anyhow!("Invalid original location"))?
        .to_owned();
    let merge = Merge {
        root,
        identity: serde_json::from_str(&parent)?,
        token: 0,
        count: 1,
    };
    stage("Restoring verified copy", 1);
    let complete = safety::journal(db, "Restore copy", from, to, || {
        safety::allow_write(db, &target)?;
        ensure!(!protected(&target), "Protected destination");
        merge.check_destination()?;
        let source = inspect(from)?;
        ensure!(source.stamp == stamp, "Retained copy has changed");
        copy(
            &merge,
            &CopyItem {
                source,
                hash,
                to: target,
            },
        )
    })?;
    Ok(json!({"completed":complete}))
}
fn apply(db: &Connection, q: &Value, plan: Preview) -> Result<Value> {
    let m = plan
        .merge
        .ok_or_else(|| anyhow::anyhow!("Review the merge again"))?;
    ensure!(
        q["confirmed"] == true && q["token"] == m.token && q["db"] == plan.db,
        "Confirmation mismatch"
    );
    stage("Copying unique files", m.count as u64);
    m.check_destination()?;
    let mut completed = 0;
    let mut actions = plan
        .rows
        .prepare("SELECT source,digest,destination FROM actions ORDER BY rowid")?;
    let mut items = actions.query([])?;
    while let Some(row) = items.next()? {
        if check().is_err() {
            break;
        }
        let item = CopyItem {
            source: serde_json::from_str(&row.get::<_, String>(0)?)?,
            hash: row.get(1)?,
            to: PathBuf::from(row.get::<_, String>(2)?),
        };
        progress().path = item.source.path.clone();
        if safety::journal(
            db,
            "Merge",
            &item.source.path,
            item.to.to_str().unwrap(),
            || {
                safety::allow_write(db, &item.to)?;
                copy(&m, &item)
            },
        )? {
            completed += 1;
        }
    }
    Ok(json!({"completed":completed,"remaining":m.count-completed}))
}
