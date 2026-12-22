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

// SQLite owns a private temporary file for the active preview. Do not send
// an unbounded vector of paths through the JSON bridge on every page change.
struct Preview {
    token: u64,
    db: String,
    rows: Connection,
    merging: bool,
    counts: BTreeMap<String, usize>,
}
static PREVIEW: Mutex<Option<Preview>> = Mutex::new(None);
impl Preview {
    fn new(q: &Value) -> Result<Self> {
        let rows = Connection::open("")?;
        rows.execute_batch("PRAGMA cache_size=-4096; CREATE TABLE preview(kind TEXT,a TEXT,b TEXT);CREATE INDEX by_kind ON preview(kind); BEGIN")?;
        Ok(Self {
            token: safety::token(),
            db: string(q, "db")?.to_owned(),
            rows,
            merging: q["cmd"] == "mergePlan",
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
                Ok(if self.merging {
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
        self.rows.execute_batch("COMMIT")?;
        let mut out = self.page("All", 0)?;
        out.as_object_mut()
            .unwrap()
            .extend(extra.as_object().unwrap().clone());
        *PREVIEW.lock().unwrap() = Some(self);
        Ok(out)
    }
}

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
    *PREVIEW.lock().unwrap() = None;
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
    let mut rows = Preview::new(q)?;
    if q["cmd"] == "compare" {
        let mut shared = 0usize;
        for (e, h) in a {
            let other = matches.get_mut(&h).and_then(Vec::pop);
            if other.is_some() {
                shared += 1;
            }
            rows.push(
                if other.is_some() {
                    "Shared"
                } else {
                    "Source only"
                },
                &e.path,
                &other.map(|o| o.path).unwrap_or_default(),
            )?;
        }
        for e in matches.into_values().flatten() {
            rows.push("Destination only", "", &e.path)?;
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
    let mut items = vec![];
    let mut used = BTreeSet::new();
    for (e, h) in a {
        check()?;
        require_single_stream(&e)?;
        if let Some(other) = matches.get(&h).and_then(|m| m.first()) {
            if e.identity != other.identity {
                equal(&e, other, Some(&h))?;
            }
            rows.push("Skip identical", &e.path, &other.path)?;
            continue;
        }
        let base = right.join(Path::new(&e.path).strip_prefix(&left)?);
        let mut to = base.clone();
        let mut i = 1;
        let mut skip = false;
        while to.try_exists()? || !used.insert(to.to_string_lossy().to_lowercase()) {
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
    rows.publish(json!({"token":token}))
}
fn copy(root: &Path, item: &CopyItem) -> Result<()> {
    require_single_stream(&item.source)?;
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
