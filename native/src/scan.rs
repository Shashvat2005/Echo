use super::*;
use files::*;
use rayon::prelude::*;
use rusqlite::{Connection, params};
use std::{
    fs,
    path::{Path, PathBuf},
};
use walkdir::WalkDir;

// The read/compute batches stay small for pause and cancellation. On Windows
// regroup only SQLite writes to avoid flushing the WAL every 256 hashes.
const DISCOVERY_COMMIT: u64 = if cfg!(windows) { 16_384 } else { 2048 };
const HASH_COMMIT: usize = if cfg!(windows) { 16_384 } else { 256 };

#[derive(serde::Serialize, serde::Deserialize, Clone)]
#[serde(default)]
pub struct Options {
    pub roots: Vec<String>,
    hidden: bool,
    recursive: bool,
    min: u64,
    max: u64,
    extensions: Vec<String>,
    exclude: Vec<String>,
    scope: String,
    images: bool,
    media: bool,
    threshold: u32,
    workers: usize,
}
impl Default for Options {
    fn default() -> Self {
        Self {
            roots: vec![],
            hidden: false,
            recursive: true,
            min: 0,
            max: 0,
            extensions: vec![],
            exclude: vec![],
            scope: "all".into(),
            images: false,
            media: false,
            threshold: 6,
            workers: 3,
        }
    }
}
pub fn issue(db: &Connection, id: i64, path: &str, msg: &str) -> Result<()> {
    progress().skipped += 1;
    db.prepare_cached("INSERT INTO issues VALUES(?,?,?)")?
        .execute(params![id, path, msg])?;
    Ok(())
}
pub fn run(db: &mut Connection, mut o: Options) -> Result<Value> {
    ensure!(
        !o.roots.is_empty() && (o.max == 0 || o.max >= o.min),
        "Check folders and size limits"
    );
    ensure!(
        matches!(o.scope.as_str(), "all" | "within" | "across"),
        "Unknown scope"
    );
    for s in &mut o.extensions {
        *s = s.trim_start_matches('.').to_lowercase()
    }
    // Only this scan connection. Keep WAL and synchronous=FULL. Larger scans
    // churn several secondary indexes well beyond the usual 16 MiB cache.
    #[cfg(windows)]
    db.execute_batch("PRAGMA cache_size=-65536; PRAGMA wal_autocheckpoint=16384;")?;
    db.execute(
        "INSERT INTO scans(options,state) VALUES(?,'Running')",
        [serde_json::to_string(&o)?],
    )?;
    let id = db.last_insert_rowid();
    // Also interrupt long grouping and cache statements, then turn the hook
    // off before recording the terminal scan state.
    db.progress_handler(8192, Some(|| check().is_err()))?;
    let result = execute(db, id, &o);
    db.progress_handler(0, None::<fn() -> bool>)?;
    if !db.is_autocommit() {
        db.execute_batch("ROLLBACK")?;
    }
    let state = match &result {
        Ok(_) => "Complete",
        Err(_) if CANCEL.load(Relaxed) => "Cancelled",
        Err(_) => "Failed",
    };
    db.execute(
        "UPDATE scans SET state=?,stats=? WHERE id=?",
        params![state, status().to_string(), id],
    )?;
    if state == "Failed" {
        result?;
    }
    store::overview(db, id)
}
pub fn probe(mut o: Options) -> Result<Value> {
    ensure!(!o.roots.is_empty(), "Missing fixture");
    for s in &mut o.extensions {
        *s = s.trim_start_matches('.').to_lowercase();
    }
    discover(None, 0, &o)?;
    Ok(status()["diagnostics"].take())
}
fn discover(db: Option<&Connection>, id: i64, o: &Options) -> Result<()> {
    {
        let mut p = progress();
        let start = p.start;
        p.metrics = Some(metrics::Metrics {
            workers: o.workers.clamp(1, 8),
            images: o.images,
            media: o.media,
            phase_start: start,
            ..Default::default()
        });
    }
    stage("Reading folders", 0);
    let mut identities = std::collections::HashSet::new();
    let problem = |path: &str, msg: &str| -> Result<()> {
        if let Some(db) = db {
            issue(db, id, path, msg)
        } else {
            progress().skipped += 1;
            Ok(())
        }
    };
    let mut roots: Vec<PathBuf> = vec![];
    for root in &o.roots {
        let p = Path::new(root);
        let result = (|| -> Result<PathBuf> {
            ensure!(
                p.is_absolute() && !protected(p) && !invalid(&fs::symlink_metadata(p)?, true),
                "Protected, offline or linked folder"
            );
            let p = selected_path(p)?;
            ensure!(p.is_dir(), "Select a folder");
            Ok(p)
        })();
        match result {
            Ok(p) => roots.push(p),
            Err(e) => {
                metrics::record(|m| m.skip("unavailable_root"));
                problem(root, &e.to_string())?
            }
        }
    }
    roots.sort();
    roots.dedup();
    let mut visited: Vec<PathBuf> = vec![];
    if let Some(db) = db {
        db.execute_batch("BEGIN")?;
    }
    let mut insert_file=db.map(|db| db.prepare(
        "INSERT OR IGNORE INTO files(scan,root,path,dir,identity,stamp,size,modified,allocated,links,category)
         VALUES(?,?,?,?,?,?,?,?,?,?,?)")).transpose()?;
    for root in roots {
        if o.recursive && visited.iter().any(|r| root.starts_with(r)) {
            continue;
        }
        visited.push(root.clone());
        metrics::record(|m| {
            m.root_start = Some((Instant::now(), m.accepted));
            m.roots.push(Default::default());
        });
        let mut walker = WalkDir::new(&root)
            .follow_root_links(false)
            .follow_links(false)
            .max_open(24)
            .max_depth(if o.recursive { usize::MAX } else { 1 })
            .into_iter();
        loop {
            let started = Instant::now();
            let next = walker.next();
            let elapsed = started.elapsed().as_micros() as u64;
            metrics::record(|m| {
                m.enumeration_us += elapsed;
                m.max_enumeration_us = m.max_enumeration_us.max(elapsed);
                m.slow_enumerations += u64::from(elapsed >= 50_000);
            });
            let Some(x) = next else { break };
            check()?;
            let d = match x {
                Ok(d) => d,
                Err(e) => {
                    metrics::record(|m| {
                        m.skip("enumeration");
                        if e.io_error()
                            .is_some_and(|e| e.kind() == std::io::ErrorKind::PermissionDenied)
                        {
                            m.permission_errors += 1;
                        }
                    });
                    problem(&e.path().unwrap_or(&root).to_string_lossy(), &e.to_string())?;
                    continue;
                }
            };
            metrics::record(|m| {
                if d.file_type().is_dir() {
                    m.directories += 1;
                } else if d.file_type().is_file() {
                    m.encountered += 1;
                }
            });
            let p = d.path();
            let Some(path) = p.to_str() else {
                if d.file_type().is_dir() {
                    walker.skip_current_dir()
                }
                metrics::record(|m| m.skip("encoding"));
                problem(&p.to_string_lossy(), "Non-UTF-8 path")?;
                continue;
            };
            let name = d.file_name().to_string_lossy();
            let protected_path = protected(p);
            let skip = protected_path
                || (!o.hidden && d.depth() > 0 && name.starts_with('.'))
                || o.exclude.iter().any(|s| !s.is_empty() && path.contains(s))
                || name.ends_with(".icloud");
            let started = Instant::now();
            // On Windows WalkDir retains the OS enumeration record. Directories
            // still get a fresh no-follow check before descending.
            #[cfg(windows)]
            let meta = if d.file_type().is_file() {
                d.metadata().map_err(std::io::Error::other)
            } else {
                walkdir::symlink_metadata(p)
            };
            #[cfg(not(windows))]
            let meta = fs::symlink_metadata(p);
            #[cfg(windows)]
            let unavailable = meta.as_ref().map_or(true, |m| {
                use walkdir::os::windows::MetadataExt;
                invalid_attributes(m.file_attributes(), o.hidden)
            });
            #[cfg(not(windows))]
            let unavailable = meta.as_ref().map_or(true, |m| invalid(m, o.hidden));
            if skip || unavailable {
                if d.file_type().is_dir() {
                    walker.skip_current_dir()
                }
                metrics::record(|m| {
                    if meta
                        .as_ref()
                        .is_err_and(|e| e.kind() == std::io::ErrorKind::PermissionDenied)
                    {
                        m.permission_errors += 1;
                    }
                    m.skip(if protected_path {
                        "protected"
                    } else if skip {
                        "excluded"
                    } else if meta.is_err() {
                        "metadata_error"
                    } else {
                        "linked_offline_or_hidden"
                    });
                });
                if !skip || protected_path {
                    problem(path, "Protected, linked, offline or inaccessible")?
                }
                continue;
            }
            if !d.file_type().is_file() {
                continue;
            }
            let meta = meta?;
            let size = meta.len();
            if size < o.min
                || (o.max > 0 && size > o.max)
                || (!o.extensions.is_empty()
                    && !o.extensions.contains(
                        &p.extension()
                            .unwrap_or_default()
                            .to_string_lossy()
                            .to_lowercase(),
                    ))
            {
                metrics::record(|m| m.skip("size_or_extension"));
                continue;
            }
            #[cfg(windows)]
            let entry = discovery_entry(path, &meta);
            #[cfg(not(windows))]
            let entry = inspected(path, &meta);
            let us = started.elapsed().as_micros() as u64;
            metrics::record(|m| {
                m.metadata_ops += 1;
                m.metadata_us += us;
                m.max_metadata_us = m.max_metadata_us.max(us);
                m.slow_metadata += u64::from(us >= 50_000);
                m.discovery_opens += u64::from(cfg!(windows));
            });
            let e = match entry {
                Ok(e) => e,
                Err(e) => {
                    metrics::record(|m| {
                        m.skip("identity_error");
                        if e.downcast_ref::<std::io::Error>()
                            .is_some_and(|e| e.kind() == std::io::ErrorKind::PermissionDenied)
                        {
                            m.permission_errors += 1;
                        }
                    });
                    problem(path, &e.to_string())?;
                    continue;
                }
            };
            let count = if let Some(stmt) = &mut insert_file {
                let insert = Instant::now();
                let count = stmt.execute(params![
                    id,
                    root.to_str(),
                    path,
                    p.parent().unwrap().to_str(),
                    e.identity,
                    e.stamp,
                    e.size as i64,
                    e.modified,
                    e.allocated as i64,
                    e.links as i64,
                    category(path)
                ])?;
                let us = insert.elapsed().as_micros() as u64;
                metrics::record(|m| {
                    m.insertion_us += us;
                    m.max_insert_us = m.max_insert_us.max(us);
                });
                count
            } else {
                usize::from(identities.insert(e.identity))
            };
            if count == 1 {
                let mut stats = progress();
                stats.files += 1;
                stats.bytes += e.size;
                if let Some(m) = stats.metrics.as_mut() {
                    m.accepted += 1;
                    let (since, previous) = *m.sample.get_or_insert((Instant::now(), 0));
                    if since.elapsed() >= Duration::from_millis(500) {
                        m.rolling_files_s =
                            ((m.accepted - previous) as f64 / since.elapsed().as_secs_f64()) as u64;
                        m.sample = Some((Instant::now(), m.accepted));
                    }
                }
                if stats.files == 1 || stats.files.is_multiple_of(128) {
                    stats.path = path.to_owned();
                }
                if stats.files.is_multiple_of(DISCOVERY_COMMIT) {
                    drop(stats);
                    if let Some(db) = db {
                        let now = Instant::now();
                        db.execute_batch("COMMIT; BEGIN")?;
                        metrics::record(|m| m.commit(now));
                    }
                }
            } else {
                metrics::record(|m| m.skip("same_identity"));
            }
        }
        metrics::record(|m| {
            if let (Some((t, n)), Some(v)) = (m.root_start.take(), m.roots.last_mut()) {
                v.files = m.accepted - n;
                v.elapsed_ms = t.elapsed().as_millis() as u64;
                v.files_s = v.files * 1000 / v.elapsed_ms.max(1);
            }
        });
    }
    if let Some(db) = db {
        let now = Instant::now();
        db.execute_batch("COMMIT")?;
        metrics::record(|m| m.commit(now));
    }
    ensure!(
        !visited.is_empty(),
        "None of the selected folders were accessible"
    );
    Ok(())
}
fn execute(db: &mut Connection, id: i64, o: &Options) -> Result<()> {
    discover(Some(db), id, o)?;
    check()?;
    let pool = rayon::ThreadPoolBuilder::new()
        .num_threads(o.workers.clamp(1, 8))
        .build()?;
    stage("Checking index", 0);
    db.execute("UPDATE files AS f SET (partial,hash,fp,width,height)=(SELECT partial,hash,fp,width,height FROM cache WHERE path=f.path AND stamp=f.stamp) WHERE scan=?",[id])?;
    progress().hits = db.query_row(
        "SELECT count(*) FROM files WHERE scan=? AND hash IS NOT NULL",
        [id],
        |r| r.get::<_, i64>(0).map(|v| v as u64),
    )?;
    db.execute_batch("CREATE TEMP TABLE work(id INTEGER PRIMARY KEY);")?;
    db.execute("INSERT INTO work SELECT id FROM files WHERE scan=?1 AND size>131072 AND partial IS NULL AND size IN (SELECT size FROM files WHERE scan=?1 GROUP BY size HAVING count(*)>1)",[id])?;
    hash_stage(db, id, true, &pool)?;
    db.execute("INSERT INTO work SELECT id FROM files WHERE scan=?1 AND hash IS NULL AND (size,ifnull(partial,'')) IN (SELECT size,ifnull(partial,'') FROM files WHERE scan=?1 AND (size<=131072 OR partial IS NOT NULL) GROUP BY size,partial HAVING count(*)>1)",[id])?;
    hash_stage(db, id, false, &pool)?;
    check()?;
    stage("Grouping matches", 0);
    let scope = if o.scope == "within" { "root" } else { "''" };
    let having = if o.scope == "across" {
        "count(distinct root)>1"
    } else {
        "count(*)>1"
    };
    db.execute(&format!("INSERT INTO groups(scan,hash,scope,name,size,copies,waste) SELECT scan,hash,{scope},min(path),size,count(*),size*(count(*)-1) FROM files WHERE scan=? AND hash IS NOT NULL GROUP BY hash,{scope} HAVING {having}"),[id])?;
    db.execute(&format!("UPDATE files SET gid=(SELECT id FROM groups g WHERE g.scan=files.scan AND g.hash=files.hash AND g.scope={scope}) WHERE scan=? AND hash IS NOT NULL"),[id])?;
    let counts: (i64, i64) = db.query_row(
        "SELECT coalesce(sum(copies-1),0),coalesce(sum(waste),0) FROM groups WHERE scan=?",
        [id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    {
        let mut stats = progress();
        stats.duplicate_files = Some(counts.0 as u64);
        stats.redundant = Some(counts.1 as u64);
    }
    if o.media {
        media::index(db, id, o.threshold.min(16), &o.scope)?;
    }
    if o.images {
        similarity::index(db, id, o.threshold.min(16), &o.scope)?;
    }
    check()?;
    stage("Saving index", 0);
    db.execute("INSERT INTO cache SELECT path,stamp,partial,hash,fp,width,height FROM files WHERE scan=? AND (partial IS NOT NULL OR hash IS NOT NULL OR fp IS NOT NULL)
      ON CONFLICT(path) DO UPDATE SET stamp=excluded.stamp,partial=excluded.partial,hash=excluded.hash,fp=excluded.fp,width=excluded.width,height=excluded.height
      WHERE cache.stamp IS NOT excluded.stamp OR cache.partial IS NOT excluded.partial OR cache.hash IS NOT excluded.hash OR cache.fp IS NOT excluded.fp OR cache.width IS NOT excluded.width OR cache.height IS NOT excluded.height",[id])?;
    check()
}
fn hash_stage(db: &mut Connection, id: i64, partial: bool, pool: &rayon::ThreadPool) -> Result<()> {
    let count = db.query_row("SELECT count(*) FROM work", [], |r| {
        r.get::<_, i64>(0).map(|v| v as u64)
    })?;
    stage(
        if partial {
            "Checking file samples"
        } else {
            "Hashing files"
        },
        count,
    );
    if count == 0 {
        return Ok(());
    }
    let mut last = 0i64;
    let mut pending = 0;
    let mut update = db.prepare(if partial {
        "UPDATE files SET partial=? WHERE id=?"
    } else {
        "UPDATE files SET hash=? WHERE id=?"
    })?;
    loop {
        check()?;
        let batch=db.prepare_cached("SELECT f.id,path,stamp FROM work w JOIN files f ON f.id=w.id WHERE w.id>? ORDER BY w.id LIMIT 256")?.query_map([last],|r|Ok((r.get::<_,i64>(0)?,r.get::<_,String>(1)?,r.get::<_,String>(2)?)))?.collect::<rusqlite::Result<Vec<_>>>()?;
        if batch.is_empty() {
            break;
        }
        metrics::record(|m| {
            m.peak_hash_batch = m.peak_hash_batch.max(batch.len());
            m.hash_attempts += batch.len() as u64;
        });
        last = batch.last().unwrap().0;
        let started = Instant::now();
        let hashes = pool.install(|| {
            batch
                .par_iter()
                .map(|(_, path, stamp)| {
                    check()?;
                    progress().path = path.clone();
                    let result = digest(path, stamp, partial);
                    progress().done += 1;
                    result
                })
                .collect::<Vec<_>>()
        });
        check()?;
        metrics::record(|m| m.hash_compute_us += started.elapsed().as_micros() as u64);
        let writing = Instant::now();
        if pending == 0 {
            db.execute_batch("BEGIN")?;
        }
        pending += batch.len();
        for ((key, path, _), hash) in batch.into_iter().zip(hashes) {
            match hash {
                Ok(h) => {
                    update.execute(params![h, key])?;
                }
                Err(e) => issue(db, id, &path, &e.to_string())?,
            }
        }
        metrics::record(|m| m.hash_update_us += writing.elapsed().as_micros() as u64);
        if pending >= HASH_COMMIT {
            commit_hashes(db)?;
            pending = 0;
        }
    }
    if pending != 0 {
        commit_hashes(db)?;
    }
    db.execute("DELETE FROM work", [])?;
    Ok(())
}

// run() rolls back any incomplete batch before saving the terminal state.
fn commit_hashes(db: &Connection) -> Result<()> {
    check()?;
    let now = Instant::now();
    db.execute_batch("COMMIT")?;
    metrics::record(|m| {
        m.hash_commit_us += now.elapsed().as_micros() as u64;
        m.hash_commits += 1;
    });
    Ok(())
}

// Apply the same selected-root boundaries to advisory media results. Reject
// exact duplicates before ranking so they cannot displace a useful neighbor.
pub(super) fn related(
    scope: &str,
    root: &str,
    hash: Option<&str>,
    other: &str,
    other_hash: Option<&str>,
) -> bool {
    (hash.is_none() || hash != other_hash)
        && match scope {
            "within" => root == other,
            "across" => root != other,
            _ => true,
        }
}
