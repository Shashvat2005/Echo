mod discovery;
mod files;
mod folder_index;
mod folders;
mod media;
mod metrics;
mod safety;
mod scan;
mod schedule;
mod similarity;
mod store;
mod vault;
use anyhow::{Result, bail, ensure};
use serde_json::{Value, json};
use std::{
    ffi::{CStr, CString, c_char},
    sync::{
        LazyLock, Mutex,
        atomic::{AtomicBool, Ordering::Relaxed},
    },
    time::{Duration, Instant},
};

#[derive(Default, serde::Serialize)]
struct Progress {
    #[serde(skip)]
    metrics: Option<metrics::Metrics>,
    phase: String,
    project: String,
    archive_bytes: u64,
    queue_index: u64,
    queue_total: u64,
    path: String,
    files: u64,
    bytes: u64,
    read: u64,
    skipped: u64,
    done: u64,
    total: u64,
    hits: u64,
    duplicate_files: Option<u64>,
    redundant: Option<u64>,
    #[serde(skip)]
    sample: Option<(Instant, u64)>,
    read_per_second: u64,
    #[serde(skip)]
    start: Option<Instant>,
}
static PROGRESS: LazyLock<Mutex<Progress>> = LazyLock::new(Default::default);
static CANCEL: AtomicBool = AtomicBool::new(false);
static PAUSE: AtomicBool = AtomicBool::new(false);
static JOB: Mutex<()> = Mutex::new(());
fn progress() -> std::sync::MutexGuard<'static, Progress> {
    PROGRESS.lock().unwrap_or_else(|e| e.into_inner())
}
fn status() -> Value {
    let mut p = progress();
    let now = Instant::now();
    if let Some((time, read)) = p.sample {
        let interval = now.duration_since(time).as_secs_f64();
        if interval >= 0.45 {
            p.read_per_second = ((p.read - read) as f64 / interval) as u64;
            p.sample = Some((now, p.read));
        }
    } else {
        p.sample = Some((now, p.read));
    }
    let mut out = json!(&*p);
    if let Some(m) = &p.metrics {
        out["diagnostics"] = m.snapshot(&p);
    }
    out["elapsed"] = json!(p.start.map_or(0, |i| i.elapsed().as_millis()));
    out["paused"] = json!(PAUSE.load(Relaxed));
    out["cancelled"] = json!(CANCEL.load(Relaxed));
    out
}
fn check() -> Result<()> {
    while PAUSE.load(Relaxed) && !CANCEL.load(Relaxed) {
        std::thread::sleep(Duration::from_millis(40))
    }
    ensure!(!CANCEL.load(Relaxed), "Cancelled");
    Ok(())
}
fn stage(name: &str, n: u64) {
    let mut p = progress();
    let Progress { phase, metrics, .. } = &mut *p;
    if let Some(m) = metrics {
        m.stage(phase);
    }
    p.phase = name.into();
    p.total = n;
    p.done = 0;
    p.sample = Some((Instant::now(), p.read));
    p.read_per_second = 0;
    p.path.clear();
}
fn string<'a>(v: &'a Value, k: &str) -> Result<&'a str> {
    v[k].as_str().ok_or_else(|| anyhow::anyhow!("Missing {k}"))
}
pub fn request(q: Value) -> Result<Value> {
    let cmd = string(&q, "cmd")?;
    match cmd {
        "status" => {
            metrics::record(|m| m.status_polls += 1);
            return Ok(status());
        }
        "cancel" => {
            CANCEL.store(true, Relaxed);
            return Ok(status());
        }
        "pause" => {
            PAUSE.fetch_xor(true, Relaxed);
            return Ok(status());
        }
        _ => {}
    }
    let _job = JOB.try_lock().map_err(|_| anyhow::anyhow!("Engine busy"))?;
    PAUSE.store(false, Relaxed);
    CANCEL.store(false, Relaxed);
    *progress() = Progress {
        start: Some(Instant::now()),
        phase: "Preparing".into(),
        ..Default::default()
    };
    if cmd == "discover" {
        return scan::probe(serde_json::from_value(q["options"].clone())?);
    }
    let path = string(&q, "db")?;
    let _operation = if cmd.starts_with("vault")
        || matches!(
            cmd,
            "init"
                | "scan"
                | "scheduled"
                | "profile"
                | "confirm"
                | "restoreCopy"
                | "merge"
                | "preference"
                | "clear"
        ) {
        Some(safety::operation_lock(path)?)
    } else {
        None
    };
    let mut db = store::open(path)?;
    let id = q["id"].as_i64().unwrap_or_default();
    match cmd {
        s if s.starts_with("vault") => vault::handle(&db, &q),
        "scheduled" => schedule::tick(&mut db, schedule::now()?),
        "scan" => scan::run(&mut db, serde_json::from_value(q["options"].clone())?),
        "media" => media::list(&db, id, &q),
        "preview" => similarity::preview(&db, id),
        "folderMatches" if q["exhaustive"] == true => folder_index::list(&mut db, id, &q),
        "folderMatches" => discovery::list(&mut db, id, &q),
        "volume" => files::volume(string(&q, "path")?),
        "compareFiles" => files::compare(&q),
        "groups" => store::groups(&db, id, &q),
        "members" => store::members(&db, id, &q),
        "overview" => store::overview(&db, id),
        "plan" => safety::plan(&db, id, &q),
        "restoreCopy" => folders::restore_copy(&db, &q),
        "confirm" => safety::confirm(&db, &q, safety::trash),
        "compare" | "mergePlan" | "merge" | "folderPage" => folders::handle(&db, &q),
        "similar" => similarity::list(&db, id, &q),
        "library" | "preference" | "profile" | "clear" | "init" | "history" | "issues" => {
            store::library(&db, cmd, &q)
        }
        _ => bail!("Unknown operation"),
    }
}

/// # Safety
/// Input must be a live, NUL-terminated UTF-8 request. Free returned memory once via echo_free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn echo_call(input: *const c_char) -> *mut c_char {
    let response = std::panic::catch_unwind(|| -> Result<Value> {
        ensure!(!input.is_null(), "Empty request");
        request(serde_json::from_slice(
            unsafe { CStr::from_ptr(input) }.to_bytes(),
        )?)
    });
    let value = match response {
        Ok(Ok(v)) => v,
        Ok(Err(e)) => {
            let corrupt = matches!(
                e.downcast_ref::<rusqlite::Error>()
                    .and_then(|err| err.sqlite_error_code()),
                Some(rusqlite::ErrorCode::DatabaseCorrupt | rusqlite::ErrorCode::NotADatabase)
            );
            json!({"error":format!("{e:#}"),"corrupt":corrupt})
        }
        Err(_) => json!({"error":"Engine interrupted"}),
    };
    CString::new(value.to_string()).unwrap().into_raw()
}
/// # Safety
/// Only accepts a non-freed pointer returned by echo_call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn echo_free(p: *mut c_char) {
    if !p.is_null() {
        drop(unsafe { CString::from_raw(p) })
    }
}

#[cfg(test)]
mod tests;
