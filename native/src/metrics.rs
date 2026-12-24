// Only aggregate counters belong here. Never serialize scan paths, IDs, names or errors.
use super::*;
use std::collections::BTreeMap;

#[derive(Default, serde::Serialize)]
pub(super) struct Metrics {
    pub workers: usize,
    pub images: bool,
    pub media: bool,
    pub enumeration_us: u64,
    pub max_enumeration_us: u64,
    pub slow_enumerations: u64,
    pub open_us: u64,
    pub max_open_us: u64,
    pub directories: u64,
    pub encountered: u64,
    pub accepted: u64,
    pub skipped: BTreeMap<&'static str, u64>,
    pub permission_errors: u64,
    pub metadata_ops: u64,
    pub metadata_us: u64,
    pub discovery_opens: u64,
    pub slow_metadata: u64,
    pub max_metadata_us: u64,
    pub insertion_us: u64,
    pub commit_us: u64,
    pub discovery_commits: u64,
    pub max_insert_us: u64,
    pub max_commit_us: u64,
    pub hash_compute_us: u64,
    pub hash_update_us: u64,
    pub hash_commit_us: u64,
    pub hash_commits: u64,
    pub status_polls: u64,
    pub peak_hash_batch: usize,
    pub hash_attempts: u64,
    pub stages_ms: BTreeMap<String, u64>,
    pub roots: Vec<Root>,
    pub rolling_files_s: u64,
    #[serde(skip)]
    pub phase_start: Option<Instant>,
    #[serde(skip)]
    pub sample: Option<(Instant, u64)>,
    #[serde(skip)]
    pub root_start: Option<(Instant, u64)>,
}

#[derive(serde::Serialize, Default)]
pub(super) struct Root {
    pub files: u64,
    pub elapsed_ms: u64,
    pub files_s: u64,
}
impl Metrics {
    pub fn commit(&mut self, start: Instant) {
        let us = start.elapsed().as_micros() as u64;
        self.commit_us += us;
        self.max_commit_us = self.max_commit_us.max(us);
        self.discovery_commits += 1;
    }
    pub fn skip(&mut self, reason: &'static str) {
        *self.skipped.entry(reason).or_default() += 1;
    }
    pub fn stage(&mut self, prior: &str) {
        let now = Instant::now();
        if let Some(start) = self.phase_start.replace(now) {
            *self.stages_ms.entry(prior.to_owned()).or_default() +=
                now.duration_since(start).as_millis() as u64;
        }
    }
    pub fn snapshot(&self, p: &Progress) -> Value {
        let mut v = json!(self);
        if let Some(start) = self.phase_start {
            let ms = self.stages_ms.get(&p.phase).copied().unwrap_or_default()
                + start.elapsed().as_millis() as u64;
            v["stages_ms"][&p.phase] = json!(ms);
        }
        if let Some((t, n)) = self.root_start {
            let files = self.accepted - n;
            let ms = t.elapsed().as_millis() as u64;
            v["roots"][self.roots.len() - 1] = json!(Root {
                files,
                elapsed_ms: ms,
                files_s: files * 1000 / ms.max(1)
            });
        }
        let ms = |k: &str| v["stages_ms"][k].as_u64().unwrap_or(0);
        let elapsed = p.start.map_or(0, |t| t.elapsed().as_millis() as u64);
        let discovery = ms("Reading folders");
        let hashing = ms("Checking file samples") + ms("Hashing files");
        let rate = |n: u64, t: u64| n.saturating_mul(1000) / t.max(1);
        json!({
            "engine":"echo_core", "backend":if cfg!(windows) {"Rust WalkDir / Win32"} else {"Rust WalkDir / Unix"},
            "os":std::env::consts::OS,"arch":std::env::consts::ARCH,
            "profile":if cfg!(debug_assertions) {"debug"} else {"release"},
            "elapsed_ms":elapsed, "phase":p.phase,"discovery_files_s":rate(p.files,discovery),
            "discovery_content_bytes":0,"hash_bytes":p.read,"hash_bytes_s":rate(p.read,hashing),
            "cache_hits":p.hits,"cache_misses":p.files.saturating_sub(p.hits),
            "cache_hit_percent":100.0*p.hits as f64/p.files.max(1) as f64,
            "poll_hz":1000.0*self.status_polls as f64/elapsed.max(1) as f64,
            "hash_batch_limit":256,"retries":0,"discovery_workers":1,
            "details":v
        })
    }
}
pub(super) fn record(f: impl FnOnce(&mut Metrics)) {
    if let Some(metrics) = progress().metrics.as_mut() {
        f(metrics);
    }
}
