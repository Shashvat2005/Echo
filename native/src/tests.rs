use super::*;
use std::{fs, sync::Mutex};
use tempfile::tempdir;
static RUN: Mutex<()> = Mutex::new(());
fn send(db: &str, mut value: Value) -> Value {
    value["db"] = json!(db);
    request(value).unwrap()
}
fn scan(db: &str, roots: Value) -> Value {
    send(db, json!({"cmd":"scan","options":{"roots":roots}}))
}
fn groups(db: &str, id: i64) -> Vec<Value> {
    send(db, json!({"cmd":"groups","id":id}))["groups"]
        .as_array()
        .unwrap()
        .clone()
}

#[test]
fn exact_stages_and_cache() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("test.sqlite");
    let db = db.to_str().unwrap();
    let p = t.path().join("資料");
    fs::create_dir_all(p.join("B"))?;
    for (name, content) in [
        ("α.txt", "abcd"),
        ("B/copy", "abcd"),
        ("other", "wxyz"),
        ("empty", ""),
        ("B/z", ""),
        (".secret", "abcd"),
    ] {
        fs::write(p.join(name), content)?;
    }
    fs::hard_link(p.join("other"), p.join("B/link"))?;
    #[cfg(unix)]
    std::os::unix::fs::symlink(&p, p.join("B/loop"))?;
    let mut long = vec![7u8; 1024 * 1024];
    fs::write(p.join("L"), &long)?;
    fs::write(p.join("L2"), &long)?;
    long[400000] = 8;
    fs::write(p.join("same ends"), &long)?;
    long.push(0);
    fs::write(p.join("unique"), &long)?;
    let roots = json!([p, p.join("B")]);
    let out = scan(db, roots.clone());
    assert_eq!(out["groups"], 3);
    assert_eq!(out["stats"]["files"], 9);
    assert_eq!(groups(db, 1).len(), 3);
    let warm = scan(db, roots.clone());
    assert_eq!(warm["stats"]["read"], 0);
    fs::write(p.join("B/copy"), "dcba")?;
    assert_eq!(scan(db, roots)["groups"], 2);
    let filter = send(
        db,
        json!({"cmd":"scan","options":{"roots":[p],"hidden":true,"max":4,"min":4,"exclude":["other"]}}),
    );
    assert_eq!(filter["groups"], 1);
    Ok(())
}
#[test]
fn no_final_copy_and_no_stale_plan() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("test.sqlite");
    let db = db.to_str().unwrap();
    let p = t.path().join("set");
    fs::create_dir(&p)?;
    for s in ["a", "b", "c"] {
        fs::write(p.join(s), "same")?;
    }
    scan(db, json!([p]));
    let g = groups(db, 1);
    let ids: Vec<_> = g[0]["files"]
        .as_array()
        .unwrap()
        .iter()
        .map(|x| x["id"].clone())
        .collect();
    let plan = |list: &[Value]| request(json!({"db":db,"cmd":"plan","id":1,"selected":list}));
    assert!(plan(&ids).is_err());
    assert!(plan(&[ids[0].clone(), ids[0].clone()]).is_err());
    let c = store::open(db)?;
    let q = |t: &Value| json!({"db":db,"token":t["token"],"confirmed":true});
    let stale = q(&plan(&ids[..2])?);
    fs::write(p.join("c"), "DIFF")?;
    assert_eq!(safety::confirm(&c, &stale, |_| panic!())?["completed"], 0);
    assert!(safety::confirm(&c, &stale, |_| panic!()).is_err());
    fs::write(p.join("c"), "same")?;
    scan(db, json!([p]));
    let g = groups(db, 2);
    let ready = send(
        db,
        json!({"cmd":"plan","id":2,"selected":[g[0]["files"][0]["id"],g[0]["files"][1]["id"]]}),
    );
    let bin = t.path().join("quarantine");
    fs::create_dir(&bin)?;
    let result = safety::confirm(&c, &q(&ready), |s| {
        fs::rename(s, bin.join(std::path::Path::new(s).file_name().unwrap()))?;
        Ok(())
    })?;
    assert_eq!(result["completed"], 2);
    assert_eq!(fs::read_to_string(p.join("c"))?, "same");
    Ok(())
}
#[test]
fn compare_and_safe_merge() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("test.sqlite");
    let db = db.to_str().unwrap();
    let (a, b) = (t.path().join("a"), t.path().join("b"));
    fs::create_dir_all(a.join("nested"))?;
    fs::create_dir(&b)?;
    for (file, s) in [
        (a.join("same"), "x"),
        (b.join("renamed"), "x"),
        (a.join("y"), "a"),
        (b.join("y"), "b"),
        (a.join("nested/new"), "hello"),
    ] {
        fs::write(file, s)?;
    }
    let q = |cmd: &str| send(db, json!({"cmd":cmd,"left":a,"right":b}));
    assert_eq!(q("compare")["shared"], 1);
    let plan = q("mergePlan");
    fs::write(b.join("y (2)"), "late")?;
    let result = send(
        db,
        json!({"cmd":"merge","confirmed":true,"token":plan["token"]}),
    );
    assert_eq!(result["completed"], 1);
    assert_eq!(fs::read_to_string(b.join("nested/new"))?, "hello");
    assert_eq!(fs::read_to_string(b.join("y (2)"))?, "late");
    assert!(a.join("nested/new").exists());
    Ok(())
}
#[test]
fn scopes_and_photos() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("test.sqlite");
    let db = db.to_str().unwrap();
    let (a, b) = (t.path().join("a"), t.path().join("b"));
    fs::create_dir(&a)?;
    fs::create_dir(&b)?;
    for file in [a.join("one"), a.join("two"), b.join("one"), b.join("two")] {
        fs::write(file, "repeat")?;
    }
    for (dir, n) in [(&a, 40), (&b, 80)] {
        image::GrayImage::from_fn(n, n, |x, _| image::Luma([(x * 2) as u8]))
            .save(dir.join("photo.png"))?;
    }
    let q = |scope: &str| {
        send(
            db,
            json!({"cmd":"scan","options":{"roots":[a,b],"scope":scope,"images":true}}),
        )
    };
    assert_eq!(q("across")["groups"], 1);
    assert_eq!(q("within")["groups"], 2);
    assert_eq!(
        send(db, json!({"cmd":"similar","id":1}))["rows"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    Ok(())
}

#[test]
fn media_samples() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let Ok(ffmpeg) = media::tool("ffmpeg") else {
        eprintln!("FFmpeg unavailable, media integration skipped");
        return Ok(());
    };
    let t = tempdir()?;
    let db = t.path().join("db");
    let db = db.to_str().unwrap();
    let root = t.path().join("samples");
    fs::create_dir(&root)?;
    for (i, ext) in ["wav", "wav", "mp4", "mp4"].iter().enumerate() {
        let input = if i < 2 {
            "sine=frequency=400:duration=2"
        } else {
            "testsrc2=duration=2:size=96x64:rate=10"
        };
        let result = std::process::Command::new(&ffmpeg)
            .args([
                "-nostdin",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                input,
                "-metadata",
                &format!("title=sample{i}"),
            ])
            .arg(root.join(format!("clip{i}.{ext}")))
            .status()?;
        ensure!(result.success(), "Fixture generation failed");
    }
    let result = send(
        db,
        json!({"cmd":"scan","options":{"roots":[root],"media":true}}),
    );
    let issues = send(db, json!({"cmd":"issues","id":1}));
    assert_eq!(result["stats"]["skipped"], 0, "{issues}");
    let media = send(db, json!({"cmd":"media","id":1}));
    assert_eq!(media["rows"].as_array().unwrap().len(), 2);
    for row in media["rows"].as_array().unwrap() {
        let frame = send(db, json!({"cmd":"preview","id":row["firstId"]}));
        assert!(frame["seconds"].as_f64().unwrap() >= 1.9);
        if row["category"] == "Videos" {
            use base64::{Engine, engine::general_purpose::STANDARD};
            assert_eq!(frame["width"], 96);
            assert_eq!(frame["height"], 64);
            let raw = STANDARD.decode(frame["image"].as_str().unwrap())?;
            assert!(image::load_from_memory(&raw)?.width() <= 384);
        } else {
            assert!(frame["sampleRate"].is_string());
        }
    }
    Ok(())
}
#[test]
fn interrupted_history_and_profiles() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    let conn = store::open(db)?;
    conn.execute_batch("INSERT INTO scans(options,state) VALUES('{}','Running'); INSERT INTO journal VALUES('Merge','source','destination','Pending',0)")?;
    let result = send(db, json!({"cmd":"init"}));
    assert_eq!(result["scans"][0]["state"], "Interrupted");
    let history = send(db, json!({"cmd":"history"}));
    assert!(
        history["rows"][0]["state"]
            .as_str()
            .unwrap()
            .starts_with("Interrupted")
    );
    send(
        db,
        json!({"cmd":"profile","name":"work","options":{"roots":["a"],"hidden":true}}),
    );
    assert_eq!(
        send(db, json!({"cmd":"library"}))["profiles"][0]["options"]["hidden"],
        true
    );
    Ok(())
}

#[test]
fn protection_and_concurrent_instances_fail_closed() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("test.sqlite");
    let db = db.to_str().unwrap();
    let (a, b) = (t.path().join("keep"), t.path().join("work"));
    fs::create_dir(&a)?;
    fs::create_dir(&b)?;
    fs::write(a.join("one"), "text")?;
    fs::write(b.join("two"), "text")?;
    fs::write(a.join("new"), "unique")?;
    scan(db, json!([a, b]));
    let g = groups(db, 1);
    let cmd = json!({"cmd":"plan","db":db,"id":1,"selected":[g[0]["files"][1]["id"]]});
    let plan = request(cmd.clone())?;
    let mp = send(db, json!({"cmd":"mergePlan","left":a,"right":b}));
    send(
        db,
        json!({"cmd":"preference","name":"protected","value":[b]}),
    );
    let confirm = json!({"cmd":"confirm","db":db,"confirmed":true,"token":plan["token"]});
    let conn = store::open(db)?;
    let outcome = safety::confirm(&conn, &confirm, |_| {
        panic!("protected target reached recycler")
    })?;
    assert_eq!(outcome["completed"], 0);
    assert!(request(cmd).is_err());
    let merge = send(
        db,
        json!({"cmd":"merge","confirmed":true,"token":mp["token"]}),
    );
    assert_eq!(merge["completed"], 0);
    assert!(!b.join("new").exists());
    assert!(b.join("two").exists());
    let _held = safety::operation_lock(db)?;
    assert!(request(json!({"cmd":"init","db":db})).is_err());
    Ok(())
}
#[test]
fn cancellation_before_next_file_and_replaced_survivor() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("test.sqlite");
    let db = db.to_str().unwrap();
    let p = t.path().join("set");
    fs::create_dir(&p)?;
    for name in ["a", "b", "c"] {
        fs::write(p.join(name), "same")?;
    }
    scan(db, json!([p]));
    let g = groups(db, 1);
    let members = g[0]["files"].as_array().unwrap();
    let command = json!({"cmd":"plan","id":1,"selected":[members[0]["id"],members[1]["id"]]});
    let conn = store::open(db)?;
    let q = |v: &Value| json!({"db":db,"confirmed":true,"token":v["token"]});
    let stale = send(db, command.clone());
    fs::rename(p.join("c"), p.join("elsewhere"))?;
    fs::write(p.join("c"), "same")?;
    assert_eq!(
        safety::confirm(&conn, &q(&stale), |_| panic!("replaced keeper"))?["completed"],
        0
    );
    scan(db, json!([p]));
    let g = groups(db, 2);
    let members = g[0]["files"].as_array().unwrap();
    let plan = send(
        db,
        json!({"cmd":"plan","id":2,"selected":[members[0]["id"],members[1]["id"]]}),
    );
    let out = safety::confirm(&conn, &q(&plan), |s| {
        fs::rename(s, t.path().join("quarantine"))?;
        request(json!({"cmd":"cancel"}))?;
        Ok(())
    })?;
    assert_eq!(out["completed"], 1);
    assert_eq!(out["remaining"], 1);
    assert_eq!(fs::read_dir(&p)?.count(), 3);
    Ok(())
}

#[test]
fn discovery_counts_repeated_files_and_pair_comparison() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("test.sqlite");
    let db = db.to_str().unwrap();
    let p = t.path().join("set");
    let a = p.join("a");
    let b = p.join("b");
    let c = p.join("c");
    for dir in [&a, &b, &c] {
        fs::create_dir_all(dir)?;
        fs::write(dir.join("one"), "abc")?;
    }
    fs::write(a.join("second"), "abc")?;
    fs::write(b.join("renamed"), "abc")?;
    scan(db, json!([p]));
    let q = json!({"cmd":"folderMatches","id":1});
    let results = send(db, q.clone());
    let rows = results["rows"].as_array().unwrap();
    assert_eq!(rows.len(), 2);
    assert_eq!(rows[0]["kind"], "Matching files");
    assert_eq!(rows[0]["shared"], 2);
    assert_eq!(rows[1]["kind"], "Subset");
    assert_eq!(rows[1]["percent"], 50.0);
    assert_eq!(send(db, q), results);
    let pair = |other: &str| {
        send(
            db,
            json!({"cmd":"compareFiles","left":a.join("one"),"right":a.join(other)}),
        )
    };
    assert_eq!(pair("one")["sameObject"], true);
    assert_eq!(pair("second")["identical"], true);
    fs::write(a.join("second"), "axc")?;
    let output = pair("second");
    assert_eq!(output["compared"], 2);
    assert_eq!(output["identical"], false);
    Ok(())
}

#[test]
fn scheduled_runs_are_read_only_and_coalesce() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("db");
    let db = db.to_str().unwrap();
    let p = t.path().join("set");
    fs::create_dir(&p)?;
    for name in ["a", "b"] {
        fs::write(p.join(name), "duplicate")?;
    }
    send(
        db,
        json!({"cmd":"profile","name":"hourly","options":{"roots":[p],"cmd":"confirm","confirmed":true}}),
    );
    let out = send(
        db,
        json!({"cmd":"preference","name":"schedule","value":{"profile":"hourly","hours":1}}),
    );
    let due = out["preferences"]["schedule"]["next"].as_i64().unwrap();
    let mut conn = store::open(db)?;
    assert_eq!(schedule::tick(&mut conn, due - 1)?, json!({}));
    let run = schedule::tick(&mut conn, due + 100000)?;
    assert_eq!(run["groups"], 1);
    assert_eq!(schedule::tick(&mut conn, due + 100001)?, json!({}));
    assert_eq!(fs::read_dir(p)?.count(), 2);
    assert_eq!(send(db, json!({"cmd":"history"}))["rows"], json!([]));
    send(db, json!({"cmd":"profile","name":"hourly"}));
    assert_eq!(schedule::tick(&mut conn, due + 200000)?, json!({}));
    Ok(())
}

#[test]
#[cfg(target_os = "macos")]
fn apple_heic_preview_from_generated_pixels() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let p = t.path().join("pics");
    fs::create_dir(&p)?;
    let db = t.path().join("test.sqlite");
    let db = db.to_str().unwrap();
    let source = t.path().join("input.png");
    image::RgbImage::from_fn(128, 96, |x, y| image::Rgb([x as u8, y as u8, 200])).save(&source)?;
    let out = std::process::Command::new("/usr/bin/sips")
        .args(["-s", "format", "heic"])
        .arg(&source)
        .arg("--out")
        .arg(p.join("one.heic"))
        .output()?;
    ensure!(out.status.success(), "HEIC fixture encoding failed");
    let result = send(
        db,
        json!({"cmd":"scan","options":{"roots":[p],"images":true}}),
    );
    assert_eq!(result["stats"]["skipped"], 0);
    let preview = send(db, json!({"cmd":"preview","id":1}));
    assert_eq!(preview["width"], 128);
    assert_eq!(preview["height"], 96);
    assert!(preview["image"].as_str().unwrap().len() > 100);
    Ok(())
}

/// Explicitly opt in on a local desktop. Only the unique file made below is
/// passed to the native adapter. Never enumerate the user's Trash or empty it.
#[cfg(any(target_os = "macos", windows))]
#[test]
#[ignore = "moves one disposable Echo fixture into the OS bin"]
fn native_recycle_fixture() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempfile::Builder::new().prefix("echo-recycle-").tempdir()?;
    let db = t.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    let root = t.path().join("generated");
    fs::create_dir(&root)?;
    let tag = t.path().file_name().unwrap().to_str().unwrap();
    let root = fs::canonicalize(root)?;
    let files = ["changed", "fixture", "cancelled", "keeper"]
        .map(|name| root.join(format!("{tag}-{name}.txt")));
    let data = format!("Echo disposable native verification {tag}");
    for file in &files {
        fs::write(file, &data)?;
    }
    scan(db, json!([root]));
    let g = groups(db, 1);
    let targets: Vec<_> = files[..3]
        .iter()
        .map(|path| {
            g[0]["files"]
                .as_array()
                .unwrap()
                .iter()
                .find(|row| row["path"] == path.to_str().unwrap())
                .unwrap()["id"]
                .clone()
        })
        .collect();
    let plan = send(db, json!({"cmd":"plan","id":1,"selected":targets}));
    fs::write(&files[0], "changed since preview")?;
    let c = store::open(db)?;
    let result = safety::confirm(
        &c,
        &json!({"token":plan["token"],"confirmed":true,"db":db}),
        |path| {
            ensure!(
                std::path::Path::new(path) == files[1],
                "Refusing unexpected path"
            );
            ensure!(
                fs::read_to_string(path)? == data,
                "Unexpected fixture contents"
            );
            #[cfg(target_os = "macos")]
            {
                let dest = safety::trash_location(path)?
                    .ok_or_else(|| anyhow::anyhow!("No Trash destination URL"))?;
                let dest = std::path::Path::new(&dest);
                ensure!(
                    dest.file_name() == files[1].file_name()
                        && dest.components().any(|part| matches!(
                            part.as_os_str().to_str(),
                            Some(".Trash" | ".Trashes")
                        )),
                    "Unexpected Trash URL"
                );
                println!(
                    "Foundation returned Trash URL for {}",
                    dest.file_name().unwrap().to_string_lossy()
                );
                match fs::read_to_string(dest) {
                    Ok(text) => {
                        ensure!(text == data, "Trash contents changed");
                        println!("Verified contents at returned URL");
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::PermissionDenied => {
                        println!("OS denied reading the returned URL")
                    }
                    Err(e) => return Err(e.into()),
                }
            }
            #[cfg(windows)]
            safety::trash(path)?;
            request(json!({"cmd":"cancel"}))?;
            Ok(())
        },
    )?;
    CANCEL.store(false, Relaxed);
    println!("Native batch {result}");
    let rows = send(db, json!({"cmd":"history"}));
    for row in rows["rows"].as_array().unwrap() {
        println!("{}", row["state"]);
    }
    assert_eq!(result["completed"], 1);
    assert_eq!(result["remaining"], 2);
    assert!(!files[1].try_exists()?);
    assert_eq!(fs::read_to_string(&files[0])?, "changed since preview");
    for path in &files[2..] {
        assert_eq!(fs::read_to_string(path)?, data);
    }
    assert_eq!(rows["rows"].as_array().unwrap().len(), 2);
    assert_eq!(rows["rows"][0]["state"], "Complete");
    assert!(
        rows["rows"][1]["state"]
            .as_str()
            .unwrap()
            .contains("changed")
    );
    Ok(())
}

#[test]
fn volume_and_unavailable_locations() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let temp = tempdir()?;
    let db = temp.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    let a = temp.path().join("source");
    let b = temp.path().join("empty");
    let missing = temp.path().join("unmounted");
    fs::create_dir(&a)?;
    fs::create_dir(&b)?;
    fs::write(a.join("new.txt"), "data")?;
    fs::write(a.join("old.txt"), "data")?;
    let scan = scan(db, json!([a, missing]));
    assert_eq!(scan["stats"]["skipped"], 1);
    assert_eq!(scan["stats"]["duplicate_files"], 1);
    assert_eq!(scan["stats"]["redundant"], 4);
    let volume = send(db, json!({"cmd":"volume","path":a}));
    assert!(volume["volume"].is_string());
    assert_eq!(volume["volume"], groups(db, 1)[0]["files"][0]["volume"]);
    assert!(request(json!({"cmd":"volume","db":db,"path":missing})).is_err());
    let empty = send(db, json!({"cmd":"scan","options":{"roots":[b]}}));
    assert_eq!(empty["stats"]["files"], 0);
    assert_eq!(empty["groups"], 0);
    Ok(())
}
