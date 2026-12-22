use echo_core::request;
use serde_json::json;
use std::{
    fs, thread,
    time::{Duration, Instant},
};
fn main() -> anyhow::Result<()> {
    let n: usize = std::env::args().nth(1).unwrap_or("1000".into()).parse()?;
    assert!([1000, 10000, 100000, 500000, 1000000].contains(&n));
    let temp = tempfile::tempdir()?;
    let db = temp.path().join("index.sqlite");
    let root = temp.path().join("fixture");
    fs::create_dir(&root)?;
    for i in 0..n {
        let dir = root.join(format!("{:06}", i / 1000));
        if i % 1000 == 0 {
            fs::create_dir(&dir)?
        }
        let key = if i % 5 == 1 { i - 1 } else { i };
        let mut bytes = vec![0u8; 4096];
        bytes[..8].copy_from_slice(&(key as u64).to_le_bytes());
        fs::write(dir.join(format!("{i}.dat")), bytes)?;
    }
    let cmd = json!({"cmd":"scan","db":db,"options":{"roots":[root],"workers":3}});
    for mode in ["initial", "incremental"] {
        let start = Instant::now();
        let q = cmd.clone();
        let job = thread::spawn(move || request(q));
        let mut enumeration = Duration::ZERO;
        let mut hashing = Duration::ZERO;
        while !job.is_finished() {
            let stats = request(json!({"cmd":"status"}))?;
            if stats["phase"] == "Reading folders" {
                enumeration = start.elapsed();
            }
            if stats["phase"] == "Hashing files" {
                hashing = start.elapsed().saturating_sub(enumeration);
            }
            thread::sleep(Duration::from_millis(2));
        }
        let result = job.join().unwrap()?;
        assert_eq!(result["groups"], n / 5);
        println!(
            "{}",
            json!({"n":n,"mode":mode,"ms":start.elapsed().as_millis(),"enumerationMs":enumeration.as_millis(),"hashMs":hashing.as_millis(),"read":result["stats"]["read"],"db":db.metadata()?.len(),"hits":result["stats"]["hits"]})
        );
    }
    let job = thread::spawn(move || request(cmd));
    while !job.is_finished() {
        let s = request(json!({"cmd":"status"}))?;
        if s["phase"] == "Reading folders" && s["files"].as_i64().unwrap_or(0) >= 100 {
            break;
        }
        thread::sleep(Duration::from_millis(1));
    }
    let t = Instant::now();
    request(json!({"cmd":"cancel"}))?;
    let result = job.join().unwrap()?;
    println!("{} in {} us", result["state"], t.elapsed().as_micros());
    Ok(())
}
