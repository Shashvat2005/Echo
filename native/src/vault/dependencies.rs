// A matching npm record proves a version was installed, not that every byte
// still matches upstream. These choices exist only for archive-and-keep.
use super::*;

pub(super) fn choices(tree: &Tree) -> Result<BTreeMap<String, Vec<usize>>> {
    let mut choices = BTreeMap::new();
    let root = &tree.root;
    if git_context(root)
        || tree.items.iter().any(|i| {
            matches!(
                i.path.rsplit('/').next(),
                Some(".git" | "patches" | ".yarn" | "pnpm-lock.yaml" | "yarn.lock")
            )
        })
        || !tree.projects[root].technologies.contains("npm")
        || tree.projects[root].technologies.contains("Workspaces")
    {
        return Ok(choices);
    }
    let load = |dir: &Path, name: &str| {
        serde_json::from_str::<Value>(&rules::read(dir, name)).unwrap_or_default()
    };
    let project = load(root, "package.json");
    let locked = load(root, "package-lock.json");
    let installed = load(&root.join("node_modules"), ".package-lock.json");
    if !project.is_object()
        || project.get("overrides").is_some()
        || project["scripts"].get("postinstall").is_some()
        || !matches!(locked["lockfileVersion"].as_u64(), Some(2 | 3))
        || !installed["packages"].is_object()
    {
        return Ok(choices);
    }
    let mut groups = BTreeMap::<&str, Vec<usize>>::new();
    for (idx, i) in tree.items.iter().enumerate() {
        if let Some((name, _)) = i
            .path
            .strip_prefix("node_modules/")
            .and_then(|p| p.split_once('/'))
            && !name.starts_with(['@', '.'])
            && name
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"-_.".contains(&b))
        {
            groups.entry(name).or_default().push(idx);
        }
    }
    for (name, indices) in groups {
        check()?;
        let key = format!("node_modules/{name}");
        let entry = &locked["packages"][&key];
        let local = &installed["packages"][&key];
        let Some(v) = entry["version"].as_str() else {
            continue;
        };
        if entry.get("link").is_some()
            || entry["hasInstallScript"] == true
            || !entry["resolved"]
                .as_str()
                .is_some_and(|v| v.starts_with("https://registry.npmjs.org/"))
            || !entry["integrity"]
                .as_str()
                .is_some_and(|v| v.starts_with("sha512-") && v.len() == 95)
            || ["version", "resolved", "integrity"]
                .iter()
                .any(|k| entry[*k] != local[*k])
            || !["dependencies", "devDependencies"].iter().any(|k| {
                project[*k][name].as_str().is_some_and(|spec| {
                    spec == locked["packages"][""][*k][name]
                        && spec.trim_start_matches(['~', '^']) == v
                })
            })
        {
            continue;
        }
        let pkg = root.join(&key);
        let manifest = load(&pkg, "package.json");
        if manifest["name"] != name
            || manifest["version"] != v
            || manifest.get("scripts").is_some()
            || indices.iter().any(|idx| {
                let i = &tree.items[*idx];
                let leaf = i.path.rsplit('/').next().unwrap();
                i.sensitive
                    || leaf.starts_with('.')
                    || i.path.contains("/node_modules/")
                    || (!i.directory
                        && !(matches!(leaf, "README" | "LICENSE" | "package.json")
                            || matches!(
                                leaf.rsplit_once('.').map(|x| x.1),
                                Some("js" | "mjs" | "cjs" | "ts" | "map" | "md" | "css")
                            )))
            })
        {
            continue;
        }
        choices.insert(text(&pkg)?.to_owned(), indices);
        if choices.len() == 128 {
            break;
        }
    }
    Ok(choices)
}
