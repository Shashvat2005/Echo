// Optional read-only sampling. The application never bundles or downloads codecs.
use super::*;
use rusqlite::{Connection, OptionalExtension, params};
use std::{
    collections::HashMap,
    io::Read,
    path::{Path, PathBuf},
    process::{Command, Stdio},
    thread,
};

pub fn tool(name: &str) -> Result<PathBuf> {
    #[cfg(windows)]
    let dirs = [
        PathBuf::from(r"C:\Program Files\FFmpeg\bin"),
        PathBuf::from(r"C:\ffmpeg\bin"),
    ];
    #[cfg(not(windows))]
    let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"].map(PathBuf::from);
    let file = format!("{name}{}", std::env::consts::EXE_SUFFIX);
    dirs.into_iter()
        .map(|d| d.join(&file))
        .find(|p| p.is_file())
        .ok_or_else(|| anyhow::anyhow!("Install FFmpeg and ffprobe to compare similar media."))
}
const FORMATS: &str = "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,asf,mp3,flac,ogg,wav,aac,aiff";
fn output(tool: &Path, args: &[&str]) -> Result<Vec<u8>> {
    let mut command = Command::new(tool);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x08000000);
    }
    let mut child = command
        .args([
            "-v",
            "error",
            "-protocol_whitelist",
            "file",
            "-format_whitelist",
            FORMATS,
        ])
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()?;
    let reader = child.stdout.take().unwrap();
    let capture = thread::spawn(move || {
        let mut bytes = vec![];
        reader.take(65536).read_to_end(&mut bytes).map(|_| bytes)
    });
    let start = Instant::now();
    let success = loop {
        if CANCEL.load(Relaxed) || start.elapsed() > Duration::from_secs(15) {
            let _ = child.kill();
            let _ = child.wait();
            break false;
        }
        if let Some(status) = child.try_wait()? {
            break status.success();
        }
        thread::sleep(Duration::from_millis(10));
    };
    let bytes = capture
        .join()
        .map_err(|_| anyhow::anyhow!("Decoder failed"))??;
    ensure!(
        success && !bytes.is_empty() && bytes.len() < 65536,
        "Media unavailable or format unsupported"
    );
    Ok(bytes)
}
fn video_bits(p: &[u8]) -> Result<u64> {
    ensure!(p.len() == 72, "Incomplete video frame");
    let mut hash = 0;
    for row in p.as_chunks::<9>().0 {
        for px in row.windows(2) {
            hash = hash << 1 | u64::from(px[0] > px[1]);
        }
    }
    Ok(hash)
}
fn audio_bits(raw: &[u8]) -> Result<u64> {
    let pcm = raw
        .as_chunks::<2>()
        .0
        .iter()
        .map(|v| i16::from_le_bytes([v[0], v[1]]) as f64)
        .collect::<Vec<_>>();
    ensure!(pcm.len() >= 1024, "Audio sample too short");
    // Compare neighboring band energies across four successive windows.
    let mut bits = 0;
    for window in pcm.chunks_exact(pcm.len() / 4).take(4) {
        let mut prev = 0.;
        for band in 0..17 {
            let coeff = 2. * (std::f64::consts::TAU * 100. * 1.24f64.powi(band) / 8000.).cos();
            let mut energy = 0.;
            for frame in window.chunks(128) {
                let (mut x, mut y) = (0., 0.);
                for v in frame {
                    (x, y) = (*v + coeff * x - y, x);
                }
                energy += x * x + y * y - coeff * x * y;
            }
            if band > 0 {
                bits = bits << 1 | u64::from(energy > prev);
            }
            prev = energy;
        }
    }
    Ok(bits)
}
fn sample(path: &str, stamp: &str, video: bool) -> Result<(i64, [u64; 4])> {
    let _guard = files::checked(path, stamp)?;
    let probe = tool("ffprobe")?;
    let ffmpeg = tool("ffmpeg")?;
    let bytes = output(
        &probe,
        &[
            "-show_entries",
            "format=duration",
            "-of",
            "default=nw=1:nk=1",
            "-i",
            path,
        ],
    )?;
    let seconds = std::str::from_utf8(&bytes)?.trim().parse::<f64>()?;
    ensure!((1.0..=86400.).contains(&seconds), "Unsupported duration");
    let mut fp = [0u64; 4];
    for (i, bits) in fp.iter_mut().enumerate() {
        check()?;
        let pos = format!("{:.3}", (seconds - 0.5) * [0.08, 0.35, 0.62, 0.90][i]);
        let mut args = vec!["-nostdin", "-threads", "1", "-ss", &pos, "-i", path];
        args.extend(if video {
            vec![
                "-map",
                "0:v:0",
                "-frames:v",
                "1",
                "-vf",
                "scale=9:8,format=gray",
                "-f",
                "rawvideo",
                "pipe:1",
            ]
        } else {
            vec![
                "-map", "0:a:0", "-t", "0.5", "-ac", "1", "-ar", "8000", "-f", "s16le", "pipe:1",
            ]
        });
        let out = output(&ffmpeg, &args)?;
        *bits = if video {
            video_bits(&out)?
        } else {
            audio_bits(&out)?
        };
    }
    ensure!(
        files::inspect(path)?.stamp == stamp,
        "File changed during sampling"
    );
    Ok(((seconds * 1000.).round() as i64, fp))
}
type Key = (bool, i64, usize, u8);
struct Candidate {
    file: i64,
    root: String,
    hash: Option<String>,
    duration: i64,
    fp: [u64; 4],
}
pub fn index(db: &mut Connection, id: i64, threshold: u32, scope: &str) -> Result<()> {
    let count = db.query_row(
        "SELECT count(*) FROM files WHERE scan=? AND category IN ('Videos','Music')",
        [id],
        |r| r.get::<_, i64>(0),
    )?;
    stage("Sampling video and audio", count as u64);
    let mut previous: HashMap<Key, [usize; 4]> = HashMap::new();
    let mut all: Vec<Candidate> = vec![];
    let mut cursor = 0i64;
    loop {
        check()?;
        let Some((key,path,stamp,video,root,hash))=db.prepare_cached("SELECT id,path,stamp,category='Videos',root,hash FROM files WHERE scan=? AND id>? AND category IN ('Videos','Music') ORDER BY id LIMIT 1")?.query_row(params![id,cursor],|r|Ok((r.get::<_,i64>(0)?,r.get::<_,String>(1)?,r.get::<_,String>(2)?,r.get::<_,bool>(3)?,r.get::<_,String>(4)?,r.get::<_,Option<String>>(5)?))).optional()? else{break};
        cursor = key;
        progress().path = path.clone();
        progress().done += 1;
        let cached: Option<(i64, String)> = db
            .query_row(
                "SELECT duration,fp FROM media_cache WHERE path=? AND stamp=?",
                params![path, stamp],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;
        let (duration, fp) = if let Some((ms, bits)) = cached {
            (ms, serde_json::from_str(&bits)?)
        } else {
            match sample(&path, &stamp, video) {
                Ok((ms, bits)) => {
                    db.execute(
                        "INSERT OR REPLACE INTO media_cache VALUES(?,?,?,?)",
                        params![path, stamp, ms, serde_json::to_string(&bits)?],
                    )?;
                    (ms, bits)
                }
                Err(e) => {
                    scan::issue(db, id, &path, &e.to_string())?;
                    continue;
                }
            }
        };
        // Flat frames and all-zero silent samples have no useful signal.
        if fp.iter().all(|v| *v == 0 || *v == u64::MAX) {
            continue;
        }
        let mut best = None;
        let mut visited = std::collections::HashSet::new();
        let mut distance = threshold * 4 + 1;
        let bucket = duration / 1500;
        for (index, word) in fp.iter().enumerate() {
            for (i, byte) in word.to_le_bytes().into_iter().enumerate() {
                for b in bucket - 1..=bucket + 1 {
                    for &j in previous
                        .get(&(video, b, index * 8 + i, byte))
                        .into_iter()
                        .flatten()
                    {
                        if j == usize::MAX || !visited.insert(j) {
                            continue;
                        }
                        let other = &all[j];
                        if !scan::related(
                            scope,
                            &root,
                            hash.as_deref(),
                            &other.root,
                            other.hash.as_deref(),
                        ) || other.duration.abs_diff(duration) > 1500
                        {
                            continue;
                        }
                        let d = other
                            .fp
                            .iter()
                            .zip(fp)
                            .map(|(x, y)| (x ^ y).count_ones())
                            .sum::<u32>();
                        if d < distance {
                            best = Some(other);
                            distance = d;
                        }
                    }
                }
            }
        }
        if let Some(other) = best {
            db.execute(
                "INSERT INTO media_pairs VALUES(?,?,?,?,?,?)",
                params![id, other.file, key, distance, other.duration, duration],
            )?;
        }
        for (index, word) in fp.iter().enumerate() {
            for (i, byte) in word.to_le_bytes().into_iter().enumerate() {
                let slot = previous
                    .entry((video, bucket, index * 8 + i, byte))
                    .or_insert([usize::MAX; 4]);
                slot.rotate_right(1);
                slot[0] = all.len();
            }
        }
        all.push(Candidate {
            file: key,
            root,
            hash,
            duration,
            fp,
        });
    }
    Ok(())
}
pub fn list(db: &Connection, id: i64, q: &Value) -> Result<Value> {
    let rows = store::collect(
        db,
        "SELECT f.path,g.path,f.category,distance,ms1,ms2,f.id,g.id FROM media_pairs p JOIN files f ON p.a=f.id JOIN files g ON p.b=g.id WHERE p.scan=? ORDER BY distance,p.rowid LIMIT 30 OFFSET ?",
        params![id, q["offset"].as_i64().unwrap_or_default()],
        |r| {
            Ok(
                json!({"firstId":r.get::<_,i64>(6)?,"secondId":r.get::<_,i64>(7)?,"a":r.get::<_,String>(0)?,"b":r.get::<_,String>(1)?,"category":r.get::<_,String>(2)?,"distance":r.get::<_,i64>(3)?,"ms1":r.get::<_,i64>(4)?,"ms2":r.get::<_,i64>(5)?}),
            )
        },
    )?;
    Ok(json!({"rows":rows}))
}

/// Produce only a bounded display frame. The caller rechecks the indexed path
/// after both tools return. No user-provided filter graph or network inputs.
pub fn preview(path: &str, stamp: &str, video: bool) -> Result<Value> {
    use base64::{Engine, engine::general_purpose::STANDARD};
    let _guard = files::checked(path, stamp)?;
    let probe = output(
        &tool("ffprobe")?,
        &[
            "-select_streams",
            if video { "v:0" } else { "a:0" },
            "-show_entries",
            "stream=width,height,sample_rate:format=duration",
            "-of",
            "json",
            "-i",
            path,
        ],
    )?;
    let meta: Value = serde_json::from_slice(&probe)?;
    let stream = &meta["streams"][0];
    let duration = string(&meta["format"], "duration")?.parse::<f64>()?;
    ensure!(duration.is_finite() && duration > 0.0, "No duration");
    let mut out = json!({"seconds":duration});
    if video {
        let pos = format!("{:.3}", duration * 0.25);
        let jpg = output(
            &tool("ffmpeg")?,
            &[
                "-nostdin",
                "-threads",
                "1",
                "-ss",
                &pos,
                "-i",
                path,
                "-map",
                "0:v:0",
                "-frames:v",
                "1",
                "-vf",
                "scale=384:216:force_original_aspect_ratio=decrease",
                "-q:v",
                "5",
                "-f",
                "image2pipe",
                "-vcodec",
                "mjpeg",
                "pipe:1",
            ],
        )?;
        out["image"] = json!(STANDARD.encode(jpg));
        out["width"] = stream["width"].clone();
        out["height"] = stream["height"].clone();
    } else {
        out["sampleRate"] = stream["sample_rate"].clone();
    }
    ensure!(
        files::inspect(path)?.stamp == stamp,
        "Media changed during preview"
    );
    Ok(out)
}
