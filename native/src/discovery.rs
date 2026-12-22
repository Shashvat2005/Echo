// Direct-file overlap suggestions. A fresh recursive comparison is available
// before any merge. We never authorize a file operation from folder scores.
use super::*;
use rusqlite::{Connection, params};

pub fn list(db: &mut Connection, id: i64, q: &Value) -> Result<Value> {
    if !db.query_row(
        "SELECT EXISTS(SELECT 1 FROM folder_index WHERE scan=?)",
        [id],
        |r| r.get::<_, bool>(0),
    )? {
        stage("Finding related folders", 0);
        db.progress_handler(8192, Some(|| check().is_err()))?;
        let result = build(db, id);
        db.progress_handler(0, None::<fn() -> bool>)?;
        result?;
    }
    let rows = store::collect(
        db,
        "SELECT a,b,n,m,shared,score FROM folder_pairs WHERE scan=? ORDER BY score DESC,rowid LIMIT 30 OFFSET ?",
        params![id, q["offset"].as_i64().unwrap_or_default()],
        |r| {
            let (n, m, shared) = (
                r.get::<_, i64>(2)?,
                r.get::<_, i64>(3)?,
                r.get::<_, i64>(4)?,
            );
            let kind = if shared == n && n == m {
                "Matching files"
            } else if shared == n.min(m) {
                "Subset"
            } else {
                "Similar"
            };
            Ok(
                json!({"left":r.get::<_,String>(0)?,"right":r.get::<_,String>(1)?,"shared":shared,"leftCount":n,"rightCount":m,"kind":kind,"percent":r.get::<_,f64>(5)?}),
            )
        },
    )?;
    Ok(json!({"rows":rows}))
}

fn build(db: &mut Connection, id: i64) -> Result<()> {
    let tx = db.transaction()?;
    let across:bool=tx.query_row("SELECT json_extract(options,'$.scope') IS 'across' FROM scans WHERE id=? AND state='Complete'",[id],|r|r.get(0))?;
    tx.execute_batch("CREATE TEMP TABLE dirs(id INTEGER PRIMARY KEY,dir TEXT UNIQUE,root TEXT,n INTEGER,sig BLOB);
        CREATE TEMP TABLE counts(d INTEGER,g INTEGER,n INTEGER,PRIMARY KEY(d,g)) WITHOUT ROWID;")?;
    // Order-independent content multisets. Include the count to distinguish
    // repeated copies. Unmatched files contribute to totals but not overlap.
    {
        let mut input=tx.prepare("SELECT dir,root,gid,hash,count(*) FROM files WHERE scan=? GROUP BY dir,gid,hash ORDER BY dir,hash")?;
        let mut cursor = input.query([id])?;
        let mut last = String::new();
        let mut d = 0i64;
        let mut total = 0i64;
        let mut signature = blake3::Hasher::new();
        let mut save = tx.prepare("UPDATE dirs SET n=?,sig=? WHERE id=?")?;
        let mut add = tx.prepare("INSERT INTO dirs(dir,root) VALUES(?,?)")?;
        let mut member = tx.prepare("INSERT INTO counts VALUES(?,?,?)")?;
        while let Some(row) = cursor.next()? {
            check()?;
            let name = row.get_ref(0)?.as_str()?;
            if last != name {
                if d > 0 {
                    save.execute(params![total, signature.finalize().as_bytes(), d])?;
                }
                d = add.insert(params![name, row.get_ref(1)?])?;
                signature.reset();
                total = 0;
                last = name.to_owned();
                progress().path = last.clone();
            }
            let count: i64 = row.get(4)?;
            total += count;
            if let Some(gid) = row.get::<_, Option<i64>>(2)? {
                member.execute(params![d, gid, count])?;
                signature.update(row.get_ref(3)?.as_str()?.as_bytes());
                signature.update(&count.to_le_bytes());
            }
        }
        if d > 0 {
            save.execute(params![total, signature.finalize().as_bytes(), d])?;
        }
    }
    // Nearby signature candidates for each shared content item prevent a
    // ubiquitous file from generating a quadratic number of folder pairs.
    tx.execute_batch("CREATE TEMP TABLE candidates(a INTEGER,b INTEGER,PRIMARY KEY(a,b)) WITHOUT ROWID;
        INSERT OR IGNORE INTO candidates
        SELECT min(x,y),max(x,y) FROM
        (SELECT d AS x,lag(d) OVER (PARTITION BY g ORDER BY sig,d) AS y FROM counts JOIN dirs ON dirs.id=counts.d)
        WHERE y IS NOT NULL;")?;
    tx.execute(
        "INSERT INTO folder_pairs(scan,a,b,n,m,shared,score)
        SELECT ?1,x.dir,y.dir,x.n,y.n,sum(min(s.n,t.n)),
        100.0*sum(min(s.n,t.n))/(x.n+y.n-sum(min(s.n,t.n)))
        FROM candidates p JOIN dirs x ON x.id=p.a JOIN dirs y ON y.id=p.b
        JOIN counts s ON s.d=p.a JOIN counts t ON t.d=p.b AND s.g=t.g
        WHERE (?2=0 OR x.root<>y.root) GROUP BY p.a,p.b",
        params![id, across],
    )?;
    tx.execute("INSERT INTO folder_index VALUES(?)", [id])?;
    check()?;
    tx.commit()?;
    Ok(())
}
