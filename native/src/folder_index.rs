// Exhaustive discovery is optional. Store each folder's multiplicity for
// a content group once instead of storing the quadratic set of result pairs.
use super::*;
use rusqlite::{Connection, params};
use std::{collections::BTreeMap, path::Path};

struct Index {
    key: (String, i64, bool, i64),
    across: bool,
    rows: Connection,
    cursors: BTreeMap<usize, (i64, i64)>,
}

static ACTIVE: Mutex<Option<Index>> = Mutex::new(None);

pub fn list(db: &mut Connection, id: i64, q: &Value) -> Result<Value> {
    let recursive = q["recursive"] == true;
    let (created, across): (i64, bool) = db.query_row(
        "SELECT created,json_extract(options,'$.scope') IS 'across'
         FROM scans WHERE id=? AND state='Complete'",
        [id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    let key = (string(q, "db")?.to_owned(), id, recursive, created);
    let mut cache = ACTIVE.lock().unwrap_or_else(|e| e.into_inner());
    if cache.as_ref().is_none_or(|v| v.key != key) {
        *cache = None;
        stage("Indexing folder contents", 0);
        db.progress_handler(8192, Some(|| check().is_err()))?;
        let result = build(db, id, recursive);
        db.progress_handler(0, None::<fn() -> bool>)?;
        let rows = result?;
        *cache = Some(Index {
            key,
            across,
            rows,
            cursors: BTreeMap::new(),
        });
    }
    cache
        .as_mut()
        .unwrap()
        .page(q["offset"].as_u64().unwrap_or(0) as usize)
}

fn build(source: &Connection, id: i64, recursive: bool) -> Result<Connection> {
    let mut rows = Connection::open("")?;
    rows.execute_batch(
        "PRAGMA cache_size=-8192; PRAGMA temp_store=FILE;
        CREATE TABLE nodes(id INTEGER PRIMARY KEY,path TEXT UNIQUE,root TEXT,n INTEGER);
        CREATE TABLE counts(d INTEGER,g INTEGER,n INTEGER,PRIMARY KEY(d,g)) WITHOUT ROWID;",
    )?;
    rows.progress_handler(8192, Some(|| check().is_err()))?;
    let tx = rows.transaction()?;
    {
        let mut query=source.prepare(
            "SELECT dir,root,gid,count(*) FROM files WHERE scan=? GROUP BY dir,root,gid ORDER BY dir,root,gid")?;
        let mut cursor = query.query([id])?;
        let mut add = tx
            .prepare("INSERT INTO nodes(path,root,n) VALUES(?,?,0) ON CONFLICT(path) DO NOTHING")?;
        let mut lookup = tx.prepare("SELECT id FROM nodes WHERE path=?")?;
        let mut total = tx.prepare("UPDATE nodes SET n=n+? WHERE id=?")?;
        let mut count = tx.prepare(
            "INSERT INTO counts VALUES(?,?,?) ON CONFLICT(d,g) DO UPDATE SET n=n+excluded.n",
        )?;
        let mut last = String::new();
        let mut ancestors = Vec::<i64>::new();
        while let Some(row) = cursor.next()? {
            check()?;
            let dir = row.get_ref(0)?.as_str()?;
            if last != dir {
                let root = row.get_ref(1)?.as_str()?;
                ensure!(Path::new(dir).starts_with(root), "Invalid scan location");
                ancestors.clear();
                for p in Path::new(dir).ancestors() {
                    let path = p
                        .to_str()
                        .ok_or_else(|| anyhow::anyhow!("Invalid folder encoding"))?;
                    add.execute(params![path, root])?;
                    ancestors.push(lookup.query_row([path], |r| r.get(0))?);
                    if !recursive || p == Path::new(root) {
                        break;
                    }
                }
                last = dir.to_owned();
                progress().path = last.clone();
            }
            let n: i64 = row.get(3)?;
            let group: Option<i64> = row.get(2)?;
            for node in &ancestors {
                total.execute(params![n, node])?;
                if let Some(g) = group {
                    count.execute(params![node, g, n])?;
                }
            }
            progress().files += n as u64;
        }
    }
    tx.execute_batch("CREATE INDEX postings ON counts(g,d,n)")?;
    tx.commit()?;
    rows.execute_batch("PRAGMA query_only=ON")?;
    Ok(rows)
}
impl Index {
    fn page(&mut self, offset: usize) -> Result<Value> {
        stage("Finding all related folders", 0);
        let (mut seen, (start, after)) = self
            .cursors
            .range(..=offset)
            .next_back()
            .map(|(n, c)| (*n, *c))
            .unwrap_or((0, (1, 0)));
        let mut output = Vec::new();
        let mut left = self
            .rows
            .prepare("SELECT id,path,root,n FROM nodes WHERE id>=? ORDER BY id")?;
        let mut matches = self.rows.prepare(
            "SELECT b.d,y.path,y.n,sum(min(a.n,b.n))
             FROM counts a JOIN counts b ON b.g=a.g AND b.d>?2 JOIN nodes y ON y.id=b.d
             WHERE a.d=?1 AND (?3=0 OR y.root<>?4)
             GROUP BY b.d ORDER BY b.d",
        )?;
        let mut cursor = left.query([start])?;
        while let Some(row) = cursor.next()? {
            check()?;
            let node: i64 = row.get(0)?;
            let path = row.get_ref(1)?.as_str()?;
            let n: i64 = row.get(3)?;
            progress().path = path.to_owned();
            let mut pairs = matches.query(params![
                node,
                if node == start { after.max(node) } else { node },
                self.across,
                row.get_ref(2)?
            ])?;
            while let Some(pair) = pairs.next()? {
                check()?;
                let other = pair.get_ref(1)?.as_str()?;
                if self.key.2
                    && (Path::new(path).starts_with(other) || Path::new(other).starts_with(path))
                {
                    continue;
                }
                seen += 1;
                if seen <= offset {
                    continue;
                }
                let m: i64 = pair.get(2)?;
                let shared: i64 = pair.get(3)?;
                let kind = if shared == n && n == m {
                    "Matching files"
                } else if shared == n.min(m) {
                    "Subset"
                } else {
                    "Similar"
                };
                output.push(
                    json!({"left":path,"right":other,"leftCount":n,"rightCount":m,"shared":shared,
                    "kind":kind,"percent":100.0*shared as f64/(n+m-shared) as f64}),
                );
                if output.len() == 30 {
                    if self.cursors.len() >= 256 {
                        self.cursors.pop_first();
                    }
                    self.cursors.insert(seen, (node, pair.get(0)?));
                    return Ok(json!({"rows":output}));
                }
            }
        }
        Ok(json!({"rows":output}))
    }
}
