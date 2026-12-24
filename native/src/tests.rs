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
    let rows = send(db, json!({"cmd":"history"}));
    let restorable: Vec<_> = rows["rows"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|v| v["canRestore"] == true)
        .collect();
    assert_eq!(restorable.len(), 2);
    let restore = |r: &Value| json!({"cmd":"restoreCopy","db":db,"confirmed":true,"id":r["id"],"path":r["path"],"other":r["other"]});
    let mut invalid = restore(restorable[0]);
    invalid["confirmed"] = json!(false);
    assert!(request(invalid).is_err());
    let mut invalid = restore(restorable[0]);
    invalid["path"] = json!(p.join("other"));
    assert!(request(invalid).is_err());
    assert_eq!(request(restore(restorable[0]))?["completed"], true);
    let restored = restorable[0]["path"].as_str().unwrap();
    assert_eq!(fs::read(restored)?, b"same");
    fs::write(restored, "new file")?;
    assert_eq!(request(restore(restorable[0]))?["completed"], false);
    assert_eq!(fs::read(restored)?, b"new file");
    fs::write(p.join("c"), "changed")?;
    assert_eq!(request(restore(restorable[1]))?["completed"], false);
    assert!(!std::path::Path::new(restorable[1]["path"].as_str().unwrap()).exists());
    assert_eq!(fs::read_dir(&bin)?.count(), 2);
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
    let second = t.path().join("other");
    fs::create_dir(&second)?;
    for file in ["clip1.wav", "clip3.mp4"] {
        fs::rename(root.join(file), second.join(file))?;
    }
    for (scope, expected) in [("across", 2), ("within", 0)] {
        let out = send(
            db,
            json!({"cmd":"scan","options":{"roots":[root,second],"media":true,"scope":scope}}),
        );
        let matches = send(db, json!({"cmd":"media","id":out["id"]}));
        assert_eq!(matches["rows"].as_array().unwrap().len(), expected);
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
    let full = send(db, json!({"cmd":"folderMatches","id":1,"exhaustive":true}));
    assert_eq!(full["rows"].as_array().unwrap().len(), 3);
    let all = send(
        db,
        json!({"cmd":"folderMatches","id":1,"exhaustive":true,"recursive":true}),
    );
    assert_eq!(all["rows"].as_array().unwrap().len(), 3);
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

#[cfg(windows)]
#[test]
fn windows_rejects_a_junction_above_a_selected_folder() -> Result<()> {
    let _guard = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let original = t.path().join("original");
    let junction = t.path().join("redirect");
    fs::create_dir_all(original.join("project"))?;
    let status = std::process::Command::new("powershell.exe")
        .args(["-NoProfile", "-NonInteractive", "-Command",
            "$ErrorActionPreference='Stop'; New-Item -ItemType Junction -Path $env:ECHO_LINK -Target $env:ECHO_TARGET | Out-Null"])
        .env("ECHO_LINK", &junction)
        .env("ECHO_TARGET", &original)
        .status()?;
    ensure!(status.success(), "Failed to create fixture junction");
    assert!(files::selected_path(&original.join("project")).is_ok());
    assert!(files::selected_path(&junction.join("project")).is_err());
    assert!(files::selected_path(&junction).is_err());
    Ok(())
}

#[cfg(windows)]
#[test]
fn windows_generated_files_and_offline_attributes() -> Result<()> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Storage::FileSystem::{
        FILE_ATTRIBUTE_NORMAL, FILE_ATTRIBUTE_OFFLINE, SetFileAttributesW,
    };
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    let root = t.path().join("fixture");
    fs::create_dir(&root)?;
    let a = root.join("original.txt");
    fs::write(&a, "fixture")?;
    fs::hard_link(&a, root.join("alias.txt"))?;
    let mut deep = fs::canonicalize(&root)?;
    for _ in 0..14 {
        deep.push("long-directory-name");
    }
    fs::create_dir_all(&deep)?;
    fs::write(deep.join("copy.txt"), "fixture")?;
    let offline = root.join("offline.txt");
    fs::write(&offline, "fixture")?;
    let wide: Vec<u16> = offline.as_os_str().encode_wide().chain(Some(0)).collect();
    ensure!(
        unsafe { SetFileAttributesW(wide.as_ptr(), FILE_ATTRIBUTE_OFFLINE) } != 0,
        "Cannot mark generated fixture offline"
    );
    let scan = request(json!({"cmd":"scan","db":db,"options":{"roots":[root]}}));
    ensure!(
        unsafe { SetFileAttributesW(wide.as_ptr(), FILE_ATTRIBUTE_NORMAL) } != 0,
        "Cannot reset generated fixture"
    );
    let out = scan?;
    assert_eq!(out["stats"]["files"], 2);
    assert_eq!(out["stats"]["skipped"], 1);
    let g = groups(db, 1);
    let linked = g[0]["files"]
        .as_array()
        .unwrap()
        .iter()
        .find(|f| f["links"] == 2)
        .unwrap();
    assert!(request(json!({"cmd":"plan","db":db,"id":1,"selected":[linked["id"]]})).is_err());
    Ok(())
}

#[cfg(any(target_os = "macos", windows))]
#[test]
fn extra_file_stream_is_never_a_recycle_target() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let temp = tempdir()?;
    let db = temp.path().join("streams.db");
    let db = db.to_str().unwrap();
    let root = temp.path().join("generated");
    let dest = temp.path().join("empty");
    fs::create_dir(&root)?;
    fs::create_dir(&dest)?;
    let extra = root.join("extra.txt");
    fs::write(&extra, "same bytes")?;
    fs::write(root.join("ordinary.txt"), "same bytes")?;
    #[cfg(target_os = "macos")]
    {
        use std::os::fd::AsRawFd;
        let file = fs::OpenOptions::new().write(true).open(&extra)?;
        let data = b"unique resource";
        let result = unsafe {
            libc::fsetxattr(
                file.as_raw_fd(),
                c"com.apple.ResourceFork".as_ptr(),
                data.as_ptr().cast(),
                data.len(),
                0,
                0,
            )
        };
        if result != 0 {
            return Err(std::io::Error::last_os_error().into());
        }
    }
    #[cfg(windows)]
    fs::write(root.join("extra.txt:echo_generated"), "unique stream")?;
    let result = scan(db, json!([root]));
    assert_eq!(result["groups"], 1);
    let g = groups(db, 1);
    let target = g[0]["files"]
        .as_array()
        .unwrap()
        .iter()
        .find(|f| f["path"].as_str().unwrap().ends_with("extra.txt"))
        .unwrap();
    let error = request(json!({"cmd":"plan","db":db,"id":1,"selected":[target["id"]]}))
        .unwrap_err()
        .to_string();
    assert!(
        error.contains("resource fork") || error.contains("alternate data stream"),
        "{error}"
    );
    assert!(request(json!({"cmd":"mergePlan","db":db,"left":root,"right":dest})).is_err());
    assert!(dest.read_dir()?.next().is_none());
    assert_eq!(fs::read_to_string(extra)?, "same bytes");
    Ok(())
}

#[test]
fn resized_recompressed_images_stay_advisory() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let temp = tempdir()?;
    let db = temp.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    let root = temp.path().join("images");
    fs::create_dir(&root)?;
    let source = image::RgbImage::from_fn(900, 600, |x, y| {
        let a = if (x / 100 + y / 150) % 2 == 0 {
            24
        } else {
            195
        };
        image::Rgb([a, (x * 255 / 900) as u8, (y * 255 / 600) as u8])
    });
    source.save(root.join("original.png"))?;
    image::imageops::resize(&source, 450, 300, image::imageops::FilterType::Triangle)
        .save(root.join("smaller.jpg"))?;
    let mut negative = source;
    image::imageops::invert(&mut negative);
    negative.save(root.join("negative.png"))?;
    let scan = send(
        db,
        json!({"cmd":"scan","options":{"roots":[root],"images":true,"threshold":6}}),
    );
    assert_eq!(scan["groups"], 0);
    let pairs = send(db, json!({"cmd":"similar","id":1}));
    assert_eq!(pairs["rows"].as_array().unwrap().len(), 1);
    let pair = &pairs["rows"][0];
    for key in ["a", "b"] {
        let id = &pair[key]["id"];
        assert!(
            !pair[key]["path"]
                .as_str()
                .unwrap()
                .ends_with("negative.png")
        );
        let preview = send(db, json!({"cmd":"preview","id":id}));
        assert!(preview["edges"].as_f64().unwrap() > 0.0);
        assert!(request(json!({"cmd":"plan","db":db,"id":1,"selected":[id]})).is_err());
    }
    Ok(())
}

#[test]
fn folder_plan_counts_occurrences_and_refuses_a_replaced_destination() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    let (a, b) = (t.path().join("a"), t.path().join("b"));
    fs::create_dir(&a)?;
    fs::create_dir(&b)?;
    let compare = || send(db, json!({"cmd":"compare","left":a,"right":b}));
    let empty = compare();
    assert_eq!(empty["count"], 0);
    assert_eq!(empty["percent"], 100.0);
    for i in 0..3 {
        fs::write(a.join(format!("left-{i}")), "shared")?;
    }
    let one_side = compare();
    assert_eq!(one_side["counts"]["Source only"], 3);
    assert_eq!(one_side["percent"], 0.0);
    for i in 0..2 {
        fs::write(b.join(format!("right-{i}")), "shared")?;
    }
    fs::write(a.join("new"), "unique")?;
    fs::write(b.join("other"), "different")?;
    let q = |cmd: &str| send(db, json!({"cmd":cmd,"left":a,"right":b}));
    let pair = q("compare");
    assert_eq!(
        pair["counts"],
        json!({"Shared":2,"Source only":2,"Destination only":1,"All":5})
    );
    assert_eq!(pair["percent"], 40.0);
    let plan = q("mergePlan");
    assert_eq!(plan["counts"]["Copy"], 1);
    let confirm = json!({"cmd":"merge","token":plan["token"],"db":db,"confirmed":true});
    let original = t.path().join("original");
    fs::rename(&b, &original)?;
    fs::create_dir(&b)?;
    let error = request(confirm.clone()).unwrap_err();
    assert!(error.to_string().contains("destination folder changed"));
    assert_eq!(fs::read_dir(&b)?.count(), 0);
    fs::remove_dir(&b)?;
    fs::rename(&original, &b)?;
    assert!(request(confirm).is_err());
    assert!(!b.join("new").exists());
    assert_eq!(fs::read_to_string(a.join("new"))?, "unique");
    Ok(())
}

#[test]
fn vault_round_trip_keep_rules_and_library() -> Result<()> {
    use zip::read::HasZipMetadata;
    let _guard = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    let p = t.path().join("Echo ü");
    fs::create_dir_all(p.join("__pycache__"))?;
    fs::create_dir_all(p.join("Echo"))?;
    fs::write(p.join("Echo/manifest.json"), "belongs to user")?;
    fs::write(p.join("pyproject.toml"), "[project]")?;
    fs::write(p.join("a.py"), "print(123)")?;
    fs::write(p.join(".env"), "disposable private fixture")?;
    fs::write(p.join("__pycache__/handmade.py"), "do not omit")?;
    let blob = p.join("__pycache__/a.cpython-312.pyc");
    fs::write(&blob, [1, 2, 13, 10, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1])?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(p.join("a.py"), fs::Permissions::from_mode(0o755))?;
    }
    let root = fs::canonicalize(t.path())?;
    let opts = json!({"cmd":"vaultPlan","projects":[p],"destination":root});
    let plan = send(db, opts.clone());
    assert_eq!(plan["excludedFiles"], 1);
    assert_eq!(plan["sensitive"], 1);
    let key = plan["projects"][0]["artifacts"][0]["key"].clone();
    let mut keep = opts.clone();
    keep["keep"] = json!([key]);
    assert_eq!(send(db, keep)["excludedFiles"], 0);
    assert!(
        request(json!({"db":db,"cmd":"vaultRun","confirmed":true,"token":plan["token"]})).is_err()
    );
    let plan = send(db, opts);
    let result = send(
        db,
        json!({"cmd":"vaultRun","confirmed":true,"token":plan["token"]}),
    );
    let archive = string(&result["results"][0], "path")?;
    assert!(blob.exists());
    assert_eq!(
        send(db, json!({"cmd":"vaultLibrary"}))["archives"][0]["verified"],
        true
    );
    let mut zip = zip::ZipArchive::new(fs::File::open(archive)?)?;
    for idx in 0..zip.len() {
        let entry = zip.by_index(idx)?;
        assert_eq!(entry.get_metadata().system, zip::System::Unix);
        let mode = entry.unix_mode().expect("portable entry permissions");
        assert_eq!(
            mode & 0o170000,
            if entry.is_dir() { 0o040000 } else { 0o100000 }
        );
        if entry.name_raw().starts_with(b"Echo/") {
            assert_eq!(mode & 0o777, 0o600);
        }
    }
    let mut raw = String::new();
    std::io::Read::read_to_string(&mut zip.by_name("Echo/manifest.json")?, &mut raw)?;
    assert!(!raw.contains("disposable private fixture"));
    assert!(
        zip.by_name("Project/__pycache__/a.cpython-312.pyc")
            .is_err()
    );
    drop(zip);
    let dest = root.join("restore");
    fs::create_dir(&dest)?;
    let q = json!({"cmd":"vaultRestore","db":db,"path":archive,"destination":dest});
    let restored = request(q.clone())?;
    let restored = std::path::Path::new(string(&restored, "path")?);
    assert_eq!(
        fs::read_to_string(restored.join("Echo/manifest.json"))?,
        "belongs to user"
    );
    assert_eq!(
        fs::read_to_string(restored.join(".env"))?,
        "disposable private fixture"
    );
    assert!(restored.join("__pycache__/handmade.py").exists());
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(
            fs::metadata(restored.join("a.py"))?.permissions().mode() & 0o777,
            0o755
        );
    }
    assert!(request(q).is_err());
    fs::write(archive, "truncated test file")?;
    assert!(request(json!({"cmd":"vaultVerify","db":db,"path":archive})).is_err());
    assert_eq!(
        send(db, json!({"cmd":"vaultLibrary"}))["archives"][0]["verified"],
        false
    );
    Ok(())
}

#[test]
fn vault_rejects_changes_overlaps_and_disconnected_destinations() -> Result<()> {
    let _guard = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    let p = t.path().join("test");
    let child = p.join("nested");
    let dest = t.path().join("out");
    fs::create_dir_all(&child)?;
    fs::create_dir(&dest)?;
    fs::write(p.join("package.json"), "{}")?;
    fs::write(child.join("Cargo.toml"), "[package]")?;
    fs::write(child.join("notes.txt"), "original")?;
    let roots = send(db, json!({"cmd":"vaultDiscover","roots":[p,child]}));
    assert_eq!(roots["projects"].as_array().unwrap().len(), 2);
    assert_eq!(roots["size"], 19);
    let preview = |locations: Value, out: &std::path::Path| {
        request(json!({"cmd":"vaultPlan","db":db,"projects":locations,"destination":out}))
    };
    let run = |plan: Value| {
        send(
            db,
            json!({"cmd":"vaultRun","confirmed":true,"token":plan["token"]}),
        )
    };
    assert!(preview(json!([p, child]), &dest).is_err());
    assert!(preview(json!([p]), &child).is_err());
    let plan = preview(json!([p]), &dest)?;
    fs::write(child.join("notes.txt"), "modified")?;
    assert!(run(plan)["results"][0]["error"].is_string());
    let plan = preview(json!([p]), &dest)?;
    fs::rename(&dest, t.path().join("old"))?;
    fs::create_dir(&dest)?;
    assert!(run(plan)["results"][0]["error"].is_string());
    assert_eq!(fs::read_dir(&dest)?.count(), 0);
    let plan = preview(json!([p]), &dest)?;
    let out = string(&plan["projects"][0], "path")?.to_owned();
    fs::write(&out, "existing")?;
    assert!(run(plan)["results"][0]["error"].is_string());
    assert_eq!(fs::read_to_string(&out)?, "existing");
    let plan = preview(json!([p]), &dest)?;
    assert_ne!(plan["projects"][0]["path"], out);
    assert!(run(plan)["results"][0]["verified"] == true);
    Ok(())
}

#[test]
fn vault_preserves_git_and_rejects_linked_content() -> Result<()> {
    let _guard = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    let p = t.path().join("git");
    fs::create_dir_all(p.join(".git"))?;
    fs::create_dir(p.join(".dart_tool"))?;
    fs::write(p.join(".git/HEAD"), "generated")?;
    fs::write(p.join("pubspec.yaml"), "name: fixture")?;
    fs::write(
        p.join(".dart_tool/package_config.json"),
        r#"{"generator":"pub","packages":[]}"#,
    )?;
    let mut q = json!({"cmd":"vaultPlan","db":db,"projects":[p],"destination":t.path()});
    assert_eq!(request(q.clone())?["excludedFiles"], 0);
    q["sourceOnly"] = json!(true);
    assert_eq!(request(q.clone())?["excludedFiles"], 1);
    q["mode"] = json!("free");
    assert!(request(q.clone()).is_err());
    #[cfg(unix)]
    {
        q["sourceOnly"] = json!(false);
        std::os::unix::fs::symlink(t.path(), p.join("escape"))?;
        assert!(request(q).is_err());
    }
    Ok(())
}

#[test]
fn vault_package_choices_are_never_automatic_or_destructive() -> Result<()> {
    let _guard = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("test.db");
    let db = db.to_str().unwrap();
    let project = t.path().join("node");
    let pkg = project.join("node_modules/sample");
    fs::create_dir_all(&pkg)?;
    fs::write(
        project.join("package.json"),
        r#"{"dependencies":{"sample":"1.0.0"}}"#,
    )?;
    let info = json!({"version":"1.0.0","resolved":"https://registry.npmjs.org/sample/-/sample-1.0.0.tgz","integrity":format!("sha512-{}","A".repeat(88))});
    let lock = json!({"lockfileVersion":3,"packages":{"":{"dependencies":{"sample":"1.0.0"}},"node_modules/sample":info}});
    for name in ["package-lock.json", "node_modules/.package-lock.json"] {
        fs::write(project.join(name), lock.to_string())?;
    }
    fs::write(
        pkg.join("package.json"),
        r#"{"name":"sample","version":"1.0.0"}"#,
    )?;
    fs::write(pkg.join("index.js"), "// local modification")?;
    let mut q = json!({"db":db,"cmd":"vaultPlan","projects":[project],"destination":t.path()});
    let first = request(q.clone())?;
    assert_eq!(first["excludedFiles"], 0);
    let key = first["projects"][0]["review"][0]["key"].clone();
    assert!(key.is_string());
    q["omitPackages"] = json!([key]);
    let opt = request(q.clone())?;
    assert_eq!(opt["excludedFiles"], 2);
    let result = send(
        db,
        json!({"cmd":"vaultRun","token":opt["token"],"confirmed":true}),
    );
    let file = string(&result["results"][0], "path")?;
    let mut zip = zip::ZipArchive::new(fs::File::open(file)?)?;
    assert!(zip.by_name("Project/node_modules/sample/index.js").is_err());
    assert!(zip.by_name("Project/package-lock.json").is_ok());
    assert_eq!(fs::read(pkg.join("index.js"))?, b"// local modification");
    for mode in ["clean", "free"] {
        q["mode"] = json!(mode);
        assert!(request(q.clone()).is_err());
    }
    q["mode"] = json!("archive");
    fs::write(pkg.join(".env"), "synthetic")?;
    assert!(request(q).is_err());
    Ok(())
}

#[test]
fn vault_invalidates_plans_when_a_parent_becomes_a_workspace() -> Result<()> {
    let _guard = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    let out = t.path().join("out");
    fs::create_dir(&out)?;
    for marker in [
        ".git",
        "Cargo.toml",
        "pnpm-workspace.yaml",
        "package.json",
        "pubspec.yaml",
        "settings.gradle.kts",
    ] {
        let parent = t.path().join(format!("workspace-{marker}"));
        let root = parent.join("starter");
        fs::create_dir_all(&root)?;
        fs::write(root.join("package.json"), "{}")?;
        let plan = send(
            db,
            json!({"cmd":"vaultPlan","projects":[root],"destination":out,"mode":"free"}),
        );
        fs::write(parent.join(marker), "new parent context")?;
        let run = send(
            db,
            json!({"cmd":"vaultRun","token":plan["token"],"confirmed":true}),
        );
        let result = &run["results"][0];
        assert!(
            result["error"]
                .as_str()
                .is_some_and(|s| s.contains("changed")),
            "{result}"
        );
        assert!(result["recycleToken"].is_null());
        assert_eq!(fs::read_dir(&out)?.count(), 0);
        assert_eq!(fs::read_to_string(root.join("package.json"))?, "{}");
    }
    Ok(())
}

#[test]
fn vault_rechecks_source_and_archive_before_second_confirmation() -> Result<()> {
    let _guard = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("test.db");
    let db = db.to_str().unwrap();
    send(db, json!({"cmd":"init"}));
    send(db, json!({"cmd":"vaultLibrary"}));
    let root = t.path().join("sample");
    fs::create_dir(&root)?;
    fs::write(root.join("package.json"), "{}")?;
    for (damage, parent_changed) in [(true, false), (false, false), (false, true)] {
        fs::write(root.join("src.js"), "// generated")?;
        vault::test_receipt_revalidation(
            &store::open(db)?,
            &json!({"projects":[root],"destination":t.path(),"db":db,"damage":damage,"parentChanged":parent_changed}),
        )?;
        assert!(root.exists());
    }
    Ok(())
}

#[test]
fn vault_hiding_hints_preserves_real_components_and_incomplete_lockfiles() -> Result<()> {
    let _guard = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("test.db");
    let db = db.to_str().unwrap();
    let p = t.path().join("parent");
    fs::create_dir_all(p.join("node_modules/ignored"))?;
    fs::write(p.join("node_modules/ignored/package.json"), "{}")?;
    fs::create_dir(p.join("child"))?;
    fs::write(p.join("child/Pipfile.lock"), "{}")?;
    let discover = || send(db, json!({"cmd":"vaultDiscover","roots":[p],"hints":false}));
    let found = discover();
    assert_eq!(found["size"], 2);
    let projects = found["projects"].as_array().unwrap();
    assert_eq!(projects.len(), 1);
    assert_eq!(projects[0]["confidence"], "Review");
    assert_eq!(projects[0]["commands"], json!([]));
    fs::write(p.join("child/Pipfile"), "[packages]")?;
    assert_eq!(
        discover()["projects"][0]["commands"],
        json!(["pipenv sync"])
    );
    Ok(())
}

#[cfg(unix)]
#[test]
fn vault_explicit_internal_link_copies_never_create_or_follow_links() -> Result<()> {
    use std::os::unix::fs::symlink;
    let _guard = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let root = t.path().join("node");
    let db = t.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    fs::create_dir_all(root.join("node_modules/.bin"))?;
    fs::create_dir_all(root.join("node_modules/tool"))?;
    fs::write(root.join("package.json"), "{}")?;
    fs::write(root.join("node_modules/tool/cli.js"), "generated")?;
    let link = root.join("node_modules/.bin/cli");
    symlink("../tool/cli.js", &link)?;
    let mut q = json!({"db":db,"projects":[root],"cmd":"vaultPlan","destination":t.path()});
    assert!(request(q.clone()).is_err());
    q["copyLinks"] = json!(true);
    let plan = request(q.clone())?;
    let zip = send(
        db,
        json!({"cmd":"vaultRun","token":plan["token"],"confirmed":true}),
    );
    let dest = t.path().join("restored");
    fs::create_dir(&dest)?;
    let path = string(&zip["results"][0], "path")?;
    send(
        db,
        json!({"cmd":"vaultRestore","path":path,"destination":dest}),
    );
    let copy = dest.join("node/node_modules/.bin/cli");
    assert!(!copy.is_symlink() && link.is_symlink());
    assert_eq!(fs::read(&copy)?, b"generated");
    for mode in ["clean", "free"] {
        q["mode"] = json!(mode);
        assert!(request(q.clone()).is_err());
    }
    q["mode"] = json!("archive");
    for target in [
        "node_modules/.bin/cli",
        "node_modules/tool",
        "../index.sqlite",
        "missing",
        "/tmp",
    ] {
        let test = root.join("test-link");
        symlink(target, &test)?;
        assert!(request(q.clone()).is_err(), "{target}");
        fs::rename(test, t.path().join(safety::token().to_string()))?;
    }
    let stale = request(q)?;
    fs::rename(&link, t.path().join("old-link"))?;
    symlink("../tool/cli.js", &link)?;
    let result = send(
        db,
        json!({"cmd":"vaultRun","token":stale["token"],"confirmed":true}),
    );
    assert!(result["results"][0]["error"].is_string());
    Ok(())
}

#[test]
fn photo_tone_corroboration_scope_and_cache() -> Result<()> {
    let _guard = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let db = t.path().join("index.sqlite");
    let db = db.to_str().unwrap();
    let a = t.path().join("a");
    let b = t.path().join("b");
    fs::create_dir_all(&a)?;
    fs::create_dir_all(&b)?;
    for (path, w, color) in [
        (a.join("one.png"), 32, [255, 0, 0]),
        (b.join("different.png"), 50, [0, 0, 255]),
        (b.join("two.png"), 64, [253, 0, 0]),
    ] {
        image::RgbImage::from_pixel(w, w, image::Rgb(color)).save(path)?;
    }
    let compare = |scope: &str| {
        let s = send(
            db,
            json!({"cmd":"scan","options":{"roots":[a,b],"images":true,"scope":scope}}),
        );
        send(db, json!({"cmd":"similar","id":s["id"]}))["rows"]
            .as_array()
            .unwrap()
            .clone()
    };
    let rows = compare("across");
    assert_eq!(rows.len(), 1);
    for key in ["a", "b"] {
        assert!(!string(&rows[0][key], "path")?.contains("different.png"));
    }
    let preview = send(db, json!({"cmd":"preview","id":rows[0]["a"]["id"]}));
    assert_eq!(preview["nearBlack"], 0.);
    assert_eq!(preview["nearWhite"], 0.);
    assert!(compare("within").is_empty());
    assert_eq!(compare("all").len(), 1);
    send(db, json!({"cmd":"clear"}));
    let c = store::open(db)?;
    assert_eq!(
        c.query_row("SELECT COUNT(*) FROM image_tones", [], |r| r
            .get::<_, i64>(0))?,
        0
    );
    for raw in ["a.CR3", "b.NEF", "c.RAF", "d.ARW"] {
        assert_eq!(files::category(raw), "Images");
    }
    Ok(())
}

#[test]
fn discovery_diagnostics_exclude_paths_and_match_scan() -> Result<()> {
    let _lock = RUN.lock().unwrap_or_else(|e| e.into_inner());
    let t = tempdir()?;
    let root = t.path().join("private-folder-name");
    fs::create_dir(&root)?;
    fs::write(root.join("private-file-name"), b"match")?;
    fs::write(root.join("other"), b"match")?;
    fs::hard_link(root.join("other"), root.join("alias"))?;
    fs::write(root.join(".hidden"), b"hidden")?;
    let options = json!({"roots":[root]});
    let probe = request(json!({"cmd":"discover","options":options}))?;
    let db = t.path().join("db");
    let output = request(json!({"cmd":"scan","options":options,"db":db}))?;
    let scan = &output["stats"]["diagnostics"];
    for report in [&probe, scan] {
        assert_eq!(report["details"]["accepted"], 2);
        assert_eq!(report["details"]["skipped"]["same_identity"], 1);
        assert_eq!(report["details"]["skipped"]["excluded"], 1);
        assert_eq!(report["discovery_content_bytes"], 0);
        assert!(!report.to_string().contains("private-"));
        assert!(!report.to_string().contains("alias"));
    }
    assert_eq!(probe["hash_bytes"], 0);
    assert_eq!(scan["hash_bytes"], 10);
    assert_eq!(output["groups"], 1);
    Ok(())
}

#[cfg(windows)]
#[test]
fn stale_discovery_record_is_rejected() -> Result<()> {
    let dir = tempdir()?;
    let path = dir.path().join("changed.txt");
    fs::write(&path, b"before")?;
    let record = walkdir::symlink_metadata(&path)?;
    let name = path.to_str().unwrap();
    assert_eq!(
        files::discovery_entry(name, &record)?.stamp,
        files::inspect(name)?.stamp
    );
    fs::write(&path, b"after")?;
    assert!(files::discovery_entry(name, &record).is_err());
    Ok(())
}
