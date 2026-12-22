use super::*;
use rusqlite::{Connection, Row, params};
pub fn open(path: &str) -> Result<Connection> {
    let db = Connection::open(path)?;
    db.busy_timeout(Duration::from_secs(3))?;
    db.execute_batch("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA foreign_keys=ON; PRAGMA cache_size=-16384; PRAGMA temp_store=FILE;")?;
    let version: i64 = db.query_row("pragma user_version", [], |r| r.get(0))?;
    ensure!(version <= 4, "Newer database version");
    if version == 0 {
        db.execute_batch(include_str!("schema.sql"))?;
    }
    if version < 2 {
        db.execute_batch("BEGIN IMMEDIATE;
 CREATE TABLE media_cache(path TEXT PRIMARY KEY,stamp TEXT,duration INTEGER,fp TEXT) WITHOUT ROWID;
 CREATE TABLE media_pairs(scan INTEGER,a INTEGER,b INTEGER,distance INTEGER,ms1 INTEGER,ms2 INTEGER);
 CREATE INDEX media_results ON media_pairs(scan,distance);
 CREATE TABLE preferences(name TEXT PRIMARY KEY,value TEXT);
 PRAGMA user_version=2; COMMIT;")?;
    }
    if version < 3 {
        db.execute_batch(
            "BEGIN IMMEDIATE;
        CREATE INDEX member_paths ON files(gid,path,id);
        DROP INDEX members;
        PRAGMA user_version=3; COMMIT;",
        )?;
    }
    if version < 4 {
        db.execute_batch("BEGIN IMMEDIATE;
    CREATE TABLE folder_index(scan INTEGER PRIMARY KEY);
    CREATE TABLE folder_pairs(scan INTEGER,a TEXT,b TEXT,n INTEGER,m INTEGER,shared INTEGER,score REAL);
    CREATE INDEX folder_score ON folder_pairs(scan,score DESC);
    PRAGMA user_version=4; COMMIT;")?;
    }
    // Additive table so earlier installations can still open their index.
    db.execute_batch(
        "CREATE TABLE IF NOT EXISTS image_tones(path TEXT PRIMARY KEY,stamp TEXT,tones BLOB) WITHOUT ROWID;
    CREATE TABLE IF NOT EXISTS recycle_evidence(
        operation INTEGER PRIMARY KEY, path TEXT NOT NULL, keeper TEXT NOT NULL,
        digest TEXT NOT NULL, stamp TEXT NOT NULL, parent TEXT NOT NULL
    )",
    )?;
    Ok(db)
}
pub fn collect<P: rusqlite::Params>(
    db: &Connection,
    sql: &str,
    p: P,
    f: impl FnMut(&Row) -> rusqlite::Result<Value>,
) -> Result<Vec<Value>> {
    let mut stmt = db.prepare_cached(sql)?;
    Ok(stmt
        .query_map(p, f)?
        .collect::<rusqlite::Result<Vec<_>>>()?)
}
pub fn library(db: &Connection, cmd: &str, q: &Value) -> Result<Value> {
    match cmd {
        "init" => {
            db.execute_batch(
                "UPDATE scans SET state='Interrupted' WHERE state='Running';
 UPDATE journal SET state='Interrupted — check both locations' WHERE state='Pending';",
            )?;
        }
        "clear" => {
            db.execute_batch(
                "DELETE FROM cache; DELETE FROM media_cache; DELETE FROM image_tones; PRAGMA wal_checkpoint(TRUNCATE);",
            )?;
        }
        "preference" => {
            let name = string(q, "name")?;
            let mut value = q["value"].clone();
            if name == "schedule" {
                value = schedule::settings(db, &value, schedule::now()?)?;
            }
            if name == "protected" {
                let prior: Vec<String> = serde_json::from_str(&db.query_row(
                    "SELECT coalesce((SELECT value FROM preferences WHERE name='protected'),'[]')",
                    [],
                    |r| r.get::<_, String>(0),
                )?)?;
                let paths: Vec<String> = serde_json::from_value(value)?;
                let mut stored = std::collections::BTreeSet::new();
                for path in paths {
                    if prior.contains(&path) {
                        stored.insert(path);
                        continue;
                    }
                    let p = std::fs::canonicalize(path)?;
                    ensure!(p.is_dir(), "Choose a folder");
                    stored.insert(
                        p.to_str()
                            .ok_or_else(|| anyhow::anyhow!("Unsupported folder path"))?
                            .to_owned(),
                    );
                }
                value = json!(stored);
            }
            db.execute(
                "INSERT OR REPLACE INTO preferences VALUES(?,?)",
                params![name, value.to_string()],
            )?;
        }
        "profile" => {
            let name = string(q, "name")?.trim();
            ensure!(!name.is_empty(), "Enter a name");
            if q["options"].is_null() {
                let tx = db.unchecked_transaction()?;
                tx.execute("DELETE FROM preferences WHERE name='schedule' AND json_extract(value,'$.profile')=?",[name])?;
                tx.execute("DELETE FROM profiles WHERE name=?", [name])?;
                tx.commit()?;
            } else {
                db.execute(
                    "INSERT OR REPLACE INTO profiles VALUES(?,?)",
                    params![name, q["options"].to_string()],
                )?;
            }
        }
        "issues" => {
            return Ok(
                json!({"rows":collect(db,"SELECT path,message FROM issues WHERE scan=? LIMIT 100 OFFSET ?",params![q["id"].as_i64(),q["offset"].as_i64().unwrap_or(0)],|r|Ok(json!({"path":r.get::<_,String>(0)?,"message":r.get::<_,String>(1)?})))?}),
            );
        }
        "history" => {
            return Ok(
                json!({"rows":collect(db,"SELECT j.kind,j.path,j.other,j.state,j.created,j.rowid,
                  e.operation IS NOT NULL AND j.state='Complete' AND j.kind='Recycle'
                  FROM journal j LEFT JOIN recycle_evidence e ON e.operation=j.rowid AND e.path=j.path AND e.keeper=j.other
                  ORDER BY j.rowid DESC LIMIT 100 OFFSET ?",[q["offset"].as_i64().unwrap_or(0)],|r|Ok(json!({"kind":r.get::<_,String>(0)?,"path":r.get::<_,String>(1)?,"other":r.get::<_,String>(2)?,"state":r.get::<_,String>(3)?,"created":r.get::<_,i64>(4)?,"id":r.get::<_,i64>(5)?,"canRestore":r.get::<_,bool>(6)?})))?}),
            );
        }
        _ => {}
    }
    let profiles = collect(
        db,
        "SELECT name,options FROM profiles ORDER BY name",
        [],
        |r| Ok(json!({"name":r.get::<_,String>(0)?,"options":decode(r,1)?})),
    )?;
    let scans = collect(
        db,
        "SELECT id,created,options,state,stats FROM scans ORDER BY id DESC LIMIT 100 OFFSET ?",
        [q["offset"].as_i64().unwrap_or(0)],
        |r| {
            Ok(
                json!({"id":r.get::<_,i64>(0)?,"created":r.get::<_,i64>(1)?,"options":decode(r,2)?,"state":r.get::<_,String>(3)?,"stats":decode(r,4)?}),
            )
        },
    )?;
    let mut preferences = json!({});
    for row in collect(db, "SELECT name,value FROM preferences", [], |r| {
        Ok(json!([r.get::<_, String>(0)?, decode(r, 1)?]))
    })? {
        preferences[row[0].as_str().unwrap()] = row[1].clone();
    }
    Ok(json!({"profiles":profiles,"scans":scans,"preferences":preferences}))
}
fn decode(r: &Row, i: usize) -> rusqlite::Result<Value> {
    Ok(serde_json::from_str(&r.get::<_, String>(i)?).unwrap_or_default())
}
pub fn overview(db: &Connection, id: i64) -> Result<Value> {
    let mut out=db.query_row("SELECT options,stats,state FROM scans WHERE id=?",[id],|r|Ok(json!({"id":id,"options":decode(r,0)?,"stats":decode(r,1)?,"state":r.get::<_,String>(2)?})))?;
    out["types"] = json!(collect(
        db,
        "SELECT category,count(*),sum(size),sum(gid IS NOT NULL) FROM files WHERE scan=? GROUP BY category ORDER BY sum(size) DESC",
        [id],
        |r| Ok(
            json!({"category":r.get::<_,String>(0)?,"count":r.get::<_,i64>(1)?,"bytes":r.get::<_,i64>(2)?,"copies":r.get::<_,i64>(3)?})
        )
    )?);
    let (g, b): (i64, i64) = db.query_row(
        "SELECT count(*),coalesce(sum(waste),0) FROM groups WHERE scan=?",
        [id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    out["groups"] = json!(g);
    out["redundant"] = json!(b);
    Ok(out)
}
pub fn file_json(r: &Row) -> rusqlite::Result<Value> {
    Ok(
        json!({"id":r.get::<_,i64>(0)?,"path":r.get::<_,String>(1)?,"modified":r.get::<_,i64>(2)?,"allocated":r.get::<_,i64>(3)?,"links":r.get::<_,i64>(4)?,"category":r.get::<_,String>(5)?,"size":r.get::<_,i64>(6)?,"width":r.get::<_,Option<i64>>(7)?,"height":r.get::<_,Option<i64>>(8)?,"volume":r.get::<_,String>(9)?.split(':').next()}),
    )
}
pub const FIELDS: &str = "id,path,modified,allocated,links,category,size,width,height,identity";
pub fn groups(db: &Connection, id: i64, q: &Value) -> Result<Value> {
    let cat = q["category"].as_str().unwrap_or("");
    let term = q["term"].as_str().unwrap_or("").to_lowercase();
    let order = match q["sort"].as_str() {
        Some("Copies") => "copies DESC",
        Some("Size") => "size DESC",
        Some("Name") => "name COLLATE NOCASE",
        _ => "waste DESC",
    };
    let filter = if cat.is_empty() && term.is_empty() {
        ""
    } else {
        "AND EXISTS (SELECT 1 FROM files f WHERE f.gid=g.id AND (?2='' OR f.category=?2) AND instr(lower(f.path),?3)>0)"
    };
    let sql = format!(
        "SELECT id,hash,size,copies FROM groups g WHERE scan=?1 {filter} ORDER BY {order},id LIMIT ?4 OFFSET ?5"
    );
    let mut items = collect(
        db,
        &sql,
        params![
            id,
            cat,
            term,
            q["limit"].as_i64().unwrap_or(30).clamp(1, 100),
            q["offset"].as_i64().unwrap_or_default()
        ],
        |r| {
            Ok(
                json!({"id":r.get::<_,i64>(0)?,"hash":r.get::<_,String>(1)?,"size":r.get::<_,i64>(2)?,"copies":r.get::<_,i64>(3)?}),
            )
        },
    )?;
    for g in &mut items {
        let rows = page(db, id, g["id"].as_i64().unwrap(), None, false)?;
        g["category"] = rows
            .first()
            .ok_or_else(|| anyhow::anyhow!("Empty duplicate group"))?["category"]
            .clone();
        g["files"] = Value::Array(rows);
    }
    Ok(json!({"groups":items}))
}

const PAGE: usize = 100;
fn page(
    db: &Connection,
    scan: i64,
    group: i64,
    bound: Option<(&str, i64)>,
    back: bool,
) -> Result<Vec<Value>> {
    let cmp = if back { "<" } else { ">" };
    let order = if back { "DESC" } else { "ASC" };
    let (path, key) = bound.unwrap_or(("", 0));
    let mut rows = collect(
        db,
        &format!(
            "SELECT {FIELDS} FROM files WHERE scan=? AND gid=? AND (path,id){cmp}(?,?) ORDER BY path {order},id {order} LIMIT {PAGE}"
        ),
        params![scan, group, path, key],
        file_json,
    )?;
    if back {
        rows.reverse();
    }
    Ok(rows)
}
pub fn members(db: &Connection, scan: i64, q: &Value) -> Result<Value> {
    let gid = q["group"]
        .as_i64()
        .ok_or_else(|| anyhow::anyhow!("Missing group"))?;
    let anchor = q["anchor"]
        .as_i64()
        .ok_or_else(|| anyhow::anyhow!("Missing cursor"))?;
    let path: String = db.query_row(
        "SELECT path FROM files WHERE id=? AND scan=? AND gid=?",
        params![anchor, scan, gid],
        |r| r.get(0),
    )?;
    let rows = page(db, scan, gid, Some((&path, anchor)), q["back"] == true)?;
    ensure!(!rows.is_empty(), "Group changed. Refresh the scan.");
    Ok(json!({"files":rows}))
}
