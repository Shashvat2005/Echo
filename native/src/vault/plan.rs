use super::*;
struct Work {
    tree: Tree,
    out: PathBuf,
    dest_id: (u64, u64),
}
struct Batch {
    token: u64,
    db: String,
    mode: String,
    level: i64,
    source_only: bool,
    items: Vec<Work>,
}
struct Receipt {
    db: String,
    work: Work,
    stamp: String,
}
static ACTIVE: Mutex<Option<Batch>> = Mutex::new(None);
static RECEIPTS: LazyLock<Mutex<BTreeMap<u64, Receipt>>> = LazyLock::new(Default::default);

pub(super) fn journal<T>(
    db: &Connection,
    kind: &str,
    path: &Path,
    other: &Path,
    operation: impl FnOnce() -> Result<T>,
) -> Result<T> {
    db.execute(
        "INSERT INTO journal(kind,path,other,state) VALUES(?,?,?,'Pending')",
        params![kind, text(path)?, text(other)?],
    )?;
    let key = db.last_insert_rowid();
    let result = operation();
    let state = match &result {
        Ok(_) => "Complete".to_string(),
        Err(e) => format!("Check files · {e}"),
    };
    db.execute(
        "UPDATE journal SET state=? WHERE rowid=?",
        params![state, key],
    )?;
    result
}
fn list(q: &Value, key: &str) -> Result<HashSet<String>> {
    if q[key].is_null() {
        Ok(HashSet::new())
    } else {
        Ok(serde_json::from_value(q[key].clone())?)
    }
}
pub(super) fn prepare(db: &Connection, q: &Value) -> Result<Value> {
    *ACTIVE.lock().unwrap() = None;
    RECEIPTS.lock().unwrap().clear();
    let projects: Vec<String> = serde_json::from_value(q["projects"].clone())?;
    ensure!(
        !projects.is_empty() && projects.len() <= 128,
        "Choose 1 to 128 independent projects"
    );
    let mode = q["mode"].as_str().unwrap_or("archive");
    let source_only = q["sourceOnly"] == true;
    let copy_links = q["copyLinks"] == true;
    ensure!(
        !copy_links || cfg!(unix) && mode == "archive",
        "Copying links requires archive-and-keep on macOS"
    );
    ensure!(
        matches!(mode, "archive" | "free" | "clean") && (!source_only || mode == "archive"),
        "Source-only archives must keep the original"
    );
    let dest = if mode == "clean" {
        None
    } else {
        Some(dir(string(q, "destination")?)?)
    };
    let mut paths = Vec::<PathBuf>::new();
    for path in projects {
        let p = dir(&path)?;
        ensure!(
            p.parent().is_some() && p.file_name().is_some(),
            "Choose a project folder"
        );
        ensure!(
            !paths.iter().any(|r| r.starts_with(&p) || p.starts_with(r)),
            "Overlapping project selections"
        );
        ensure!(
            dest.as_ref().is_none_or(|d| !d.starts_with(&p)),
            "Archive destination is inside the source"
        );
        ensure!(
            !Path::new(string(q, "db")?).starts_with(&p),
            "The active Echo database cannot be archived"
        );
        paths.push(p);
    }
    let keep = list(q, "keep")?;
    let mut omit = list(q, "omitPackages")?;
    ensure!(
        omit.is_empty() || mode == "archive",
        "Package review requires retaining the original"
    );
    let mut reserved = HashSet::new();
    let mut batch = Batch {
        token: safety::token(),
        db: string(q, "db")?.into(),
        mode: mode.into(),
        level: q["compression"].as_i64().unwrap_or(6).clamp(0, 9),
        source_only,
        items: Vec::new(),
    };
    let (
        mut size,
        mut excluded,
        mut count,
        mut protected,
        mut sensitive,
        mut removed,
        mut estimate,
    ) = (0, 0, 0, 0, 0, 0, 0);
    let mut warnings = BTreeSet::<String>::new();
    let mut details = vec![];
    let mut entries = 0;
    for p in paths {
        check()?;
        stage("Inventorying project", 0);
        progress().project = text(&p)?.into();
        let discovered = roots(&[text(&p)?.into()], true, true)?;
        ensure!(
            discovered.contains_key(&p),
            "No supported project at the selected root"
        );
        let mut tree = inventory(&p, discovered, true, copy_links)?;
        entries += tree.items.len();
        ensure!(
            entries <= MAX_ENTRIES && tree.total <= MAX_BYTES,
            "Batch exceeds safety limits. Choose fewer projects."
        );
        if mode == "clean" {
            safety::allow_write(db, &p)?;
        }
        if source_only {
            tree.warnings.insert("Source only excludes Git history, including local branches, stashes and LFS objects. Keep the original.".into());
        }
        tree.excluded = 0;
        let mut keys = BTreeMap::<String, (u64, String, bool)>::new();
        let mut review = vec![];
        if mode == "archive" && !copy_links {
            for (key, indices) in dependencies::choices(&tree)? {
                let approved = omit.remove(&key);
                let mut bytes = 0;
                for index in indices {
                    let i = &mut tree.items[index];
                    bytes += i.size;
                    if approved {
                        i.reason = Some("Reviewed npm package · local edits unverified".into());
                        i.artifact = None;
                    }
                }
                if approved {
                    tree.warnings.insert("Reviewed npm packages were omitted. Local changes may exist only in the original. Keep it.".into());
                }
                review.push(json!({"key":key,"size":bytes,"approved":approved}));
            }
        }
        stage("Checksumming source files", tree.items.len() as u64);
        for idx in 0..tree.items.len() {
            check()?;
            let i = &tree.items[idx];
            if !i.directory {
                progress().path = i.path.clone();
                let hash = archive::digest(&tree, i)?;
                tree.items[idx].hash = Some(hash);
            }
            let i = &mut tree.items[idx];
            if let Some(key) = &i.artifact
                && let Some(reason) = &i.reason
            {
                let k = keys
                    .entry(key.clone())
                    .or_insert((0, reason.clone(), keep.contains(key)));
                k.0 += i.size;
                if k.2 {
                    i.reason = None;
                }
            }
            if source_only && i.path.split('/').any(|s| s == ".git") {
                i.reason = Some("Source only · Git history".into());
            }
            if i.excluded() {
                if mode == "clean" {
                    safety::allow_write(db, &p.join(&i.path))?;
                }
                tree.excluded += i.size;
                if !i.directory {
                    removed += 1;
                }
            } else if !i.directory {
                protected += 1;
                if i.sensitive {
                    sensitive += 1;
                }
            }
            if !i.directory {
                count += 1;
            }
            progress().done += 1;
        }
        size += tree.total;
        excluded += tree.excluded;
        let mut out = p.clone();
        let mut dest_id = tree.identity;
        if let Some(dest) = &dest {
            let name = p
                .file_name()
                .unwrap()
                .to_str()
                .ok_or_else(|| anyhow::anyhow!("Unsupported project name"))?;
            portable(name)?;
            ensure!(name.len() <= 190, "Project name too long");
            dest_id = files::directory_identity(dest)?;
            let base = format!("{name}_{}", archive::date());
            for n in 1..=10000 {
                let target = dest.join(if n == 1 {
                    format!("{base}.zip")
                } else {
                    format!("{base} ({n}).zip")
                });
                if !target.try_exists()? && reserved.insert(text(&target)?.to_lowercase()) {
                    out = target;
                    break;
                }
            }
            ensure!(out != p, "Choose another archive name or folder");
            safety::allow_write(db, &out)?;
            estimate += archive::bound(&tree);
        }
        if mode == "free" {
            if safety::allow_write(db, &p).is_err()
                || tree
                    .items
                    .iter()
                    .any(|i| safety::allow_write(db, &p.join(&i.path)).is_err())
            {
                tree.blocked = true;
                tree.warnings
                    .insert("Contains a protected location. The original must stay.".into());
            }
            if tree.blocked {
                tree.warnings
                    .insert("This archive cannot authorize recycling. Keep the original.".into());
            }
        }
        warnings.extend(tree.warnings.clone());
        let artifacts:Vec<_>=keys.into_iter().map(|(key,(bytes,reason,kept))|json!({"key":key,"size":bytes,"reason":reason,"kept":kept})).collect();
        details.push(json!({"project":p,"path":out,"size":tree.total,"excluded":tree.excluded,"artifacts":artifacts,"review":review,"canRecycle":!tree.blocked&&mode=="free","commands":tree.projects[&p].commands}));
        batch.items.push(Work { tree, out, dest_id });
    }
    ensure!(
        omit.is_empty(),
        "Package evidence changed. Review the project again."
    );
    if let Some(dest) = dest {
        archive::space(&dest, estimate)?;
    }
    let preview = json!({"token":batch.token,"mode":mode,"sourceOnly":source_only,"compression":batch.level,"projects":details,"size":size,"included":size-excluded,"excluded":excluded,"protected":protected,"sensitive":sensitive,"files":count,"excludedFiles":removed,"warnings":warnings,"space":estimate});
    *ACTIVE.lock().unwrap() = Some(batch);
    Ok(preview)
}
pub(super) fn page(q: &Value) -> Result<Value> {
    let lock = ACTIVE.lock().unwrap();
    let b = lock
        .as_ref()
        .filter(|b| q["token"] == b.token && q["db"] == b.db)
        .ok_or_else(|| anyhow::anyhow!("Preview expired"))?;
    let offset = q["offset"].as_u64().unwrap_or(0) as usize;
    let filter = q["filter"].as_str().unwrap_or("All");
    let mut rows = vec![];
    let mut count = 0;
    for w in &b.items {
        for i in &w.tree.items {
            if i.directory
                || match filter {
                    "Kept" => i.excluded(),
                    "Excluded" => !i.excluded(),
                    "Sensitive" => !i.sensitive,
                    _ => false,
                }
            {
                continue;
            }
            if count >= offset && rows.len() < 150 {
                rows.push(json!({"project":w.tree.root,"path":i.path,"size":i.size,"reason":i.reason,"category":i.category,"sensitive":i.sensitive}));
            }
            count += 1;
        }
    }
    Ok(json!({"rows":rows,"count":count}))
}
fn clean(db: &Connection, w: &Work) -> Result<Value> {
    let tree = &w.tree;
    archive::unchanged(tree, true)?;
    let n = tree.items.iter().filter(|i| i.excluded()).count();
    stage("Recycling approved artifacts", n as u64);
    let mut done = 0;
    for i in tree.items.iter().filter(|i| i.excluded()) {
        check()?;
        let p = tree.root.join(&i.path);
        journal(db, "Clean artifact", &p, &tree.root, || {
            safety::allow_write(db, &p)?;
            ensure!(
                !git_context(p.parent().unwrap())
                    && !i.sensitive
                    && !i.directory
                    && files::directory_identity(&tree.root)? == tree.identity,
                "Project changed or Git protected"
            );
            ensure!(
                Some(archive::digest(tree, i)?) == i.hash,
                "Artifact changed"
            );
            let e = files::inspect(text(&p)?)?;
            ensure!(
                e.stamp == i.stamp && e.links == 1,
                "File changed or metadata cannot be preserved"
            );
            files::require_single_stream(&e)?;
            ensure!(!CANCEL.load(Relaxed), "Cancelled");
            safety::trash(text(&p)?)
        })?;
        done += 1;
        progress().done += 1;
    }
    Ok(json!({"project":tree.root,"cleaned":done,"excluded":tree.excluded}))
}
pub(super) fn run(db: &Connection, q: &Value) -> Result<Value> {
    let batch = ACTIVE
        .lock()
        .unwrap()
        .take()
        .filter(|b| q["token"] == b.token && q["db"] == b.db && q["confirmed"] == true)
        .ok_or_else(|| anyhow::anyhow!("Review and confirm the current preview"))?;
    progress().queue_total = batch.items.len() as u64;
    let mut results = vec![];
    for (index, mut w) in batch.items.into_iter().enumerate() {
        if CANCEL.load(Relaxed) {
            break;
        }
        {
            let mut p = progress();
            p.queue_index = index as u64 + 1;
            p.project = text(&w.tree.root)?.into();
            p.archive_bytes = 0;
        }
        let root = w.tree.root.clone();
        let out = w.out.clone();
        let result = if batch.mode == "clean" {
            clean(db, &w)
        } else {
            journal(db, "Archive project", &root, &out, || {
                archive::create(
                    db,
                    &mut w.tree,
                    &out,
                    batch.level,
                    batch.source_only,
                    w.dest_id,
                )
            })
        };
        let mut result = match result {
            Ok(v) => v,
            Err(e) => json!({"project":root,"error":e.to_string()}),
        };
        result["project"] = json!(root);
        if batch.mode == "free" && result["verified"] == true && !w.tree.blocked {
            let token = safety::token();
            result["recycleToken"] = json!(token);
            RECEIPTS.lock().unwrap().insert(
                token,
                Receipt {
                    db: batch.db.clone(),
                    stamp: string(&result, "stamp")?.into(),
                    work: w,
                },
            );
        }
        results.push(result);
    }
    Ok(json!({"results":results,"cancelled":CANCEL.load(Relaxed)}))
}
pub(super) fn recycle(db: &Connection, q: &Value) -> Result<Value> {
    recycle_using(db, q, safety::trash)
}
fn recycle_using(
    db: &Connection,
    q: &Value,
    recycle: impl FnOnce(&str) -> Result<()>,
) -> Result<Value> {
    ensure!(
        q["confirmed"] == true,
        "Explicit final confirmation required"
    );
    let r = RECEIPTS
        .lock()
        .unwrap()
        .remove(&q["token"].as_u64().unwrap_or_default())
        .filter(|r| r.db == q["db"])
        .ok_or_else(|| anyhow::anyhow!("Archive confirmation expired"))?;
    let w = r.work;
    let root = &w.tree.root;
    journal(db, "Recycle archived project", root, &w.out, || {
        let zip = files::checked(text(&w.out)?, &r.stamp)?;
        archive::check_again(&w.out, &w.tree)?;
        archive::unchanged(&w.tree, true)?;
        safety::allow_write(db, root)?;
        for i in &w.tree.items {
            safety::allow_write(db, &root.join(&i.path))?;
        }
        archive::unchanged(&w.tree, false)?;
        ensure!(
            surrounding(root).is_empty()
                && !extra(root, &fs::symlink_metadata(root)?)
                && files::inspect(text(&w.out)?)?.stamp == r.stamp
                && files::directory_identity(root)? == w.tree.identity
                && !CANCEL.load(Relaxed),
            "Original or archive changed"
        );
        recycle(text(root)?)?;
        drop(zip);
        Ok(json!({"recycled":true,"archive":w.out}))
    })
}

#[cfg(test)]
pub(crate) fn test_receipt_revalidation(db: &Connection, q: &Value) -> Result<()> {
    // Inject a receipt from a keep-original archive to test refusal paths
    // even on volumes whose extended metadata always blocks recycling.
    let plan = prepare(db, q)?;
    let mut batch = ACTIVE.lock().unwrap().take().unwrap();
    let mut work = batch.items.pop().unwrap();
    let created = archive::create(db, &mut work.tree, &work.out, 6, false, work.dest_id)?;
    let stamp = string(&created, "stamp")?.to_owned();
    let token = plan["token"].as_u64().unwrap();
    let path = work.out.clone();
    let src = work.tree.root.join("src.js");
    RECEIPTS.lock().unwrap().insert(
        token,
        Receipt {
            db: batch.db,
            stamp,
            work,
        },
    );
    let mut confirmation = json!({"db":q["db"],"token":token,"confirmed":false});
    let reject = |_: &str| -> Result<()> { panic!("Recycler must not be called") };
    assert!(recycle_using(db, &confirmation, reject).is_err());
    if q["parentChanged"] == true {
        fs::write(
            src.parent().unwrap().parent().unwrap().join("go.work"),
            "go 1.22",
        )?;
    } else if q["damage"] == true {
        fs::write(path, b"broken")?;
    } else {
        fs::write(src, b"new source")?;
    }
    confirmation["confirmed"] = json!(true);
    let err = recycle_using(db, &confirmation, reject)
        .unwrap_err()
        .to_string();
    assert!(err.contains("changed"), "{err}");
    assert!(
        recycle_using(db, &confirmation, reject)
            .unwrap_err()
            .to_string()
            .contains("expired")
    );
    Ok(())
}
