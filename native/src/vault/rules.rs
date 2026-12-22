use super::*;
use std::collections::BTreeSet;

#[derive(Default, Clone, Serialize)]
pub(super) struct Detection {
    pub technologies: BTreeSet<String>,
    pub commands: Vec<String>,
    pub warnings: BTreeSet<String>,
    pub versions: BTreeSet<String>,
    pub git: String,
    pub confidence: String,
}

pub(super) fn marker(name: &str) -> bool {
    matches!(
        name,
        "package.json"
            | "package-lock.json"
            | "yarn.lock"
            | "pnpm-lock.yaml"
            | "pnpm-workspace.yaml"
            | "bun.lock"
            | "bun.lockb"
            | "turbo.json"
            | "nx.json"
            | "angular.json"
            | "pubspec.yaml"
            | "pubspec.lock"
            | ".metadata"
            | "pom.xml"
            | "mvnw"
            | "gradlew"
            | "build.gradle"
            | "build.gradle.kts"
            | "settings.gradle"
            | "settings.gradle.kts"
            | "requirements.txt"
            | "pyproject.toml"
            | "setup.cfg"
            | "setup.py"
            | "Pipfile"
            | "Pipfile.lock"
            | "poetry.lock"
            | "uv.lock"
            | "environment.yml"
            | "Cargo.toml"
            | "Cargo.lock"
            | "go.mod"
            | "go.sum"
            | "go.work"
            | "Package.swift"
            | "CMakeLists.txt"
            | "Makefile"
            | "composer.json"
            | "Gemfile"
            | "ProjectSettings"
            | "Assets"
            | ".git"
            | ".gitmodules"
            | "pyvenv.cfg"
            | "node_modules"
            | "android"
            | "ios"
            | "lib"
            | "src"
            | "packages"
            | "Podfile"
            | "Podfile.lock"
            | ".nvmrc"
            | "global.json"
            | ".python-version"
            | "rust-toolchain.toml"
            | "CMakeCache.txt"
            | "gradle"
            | "mvnw.cmd"
    ) || [
        "next.config.",
        "vite.config.",
        "svelte.config.",
        "requirements-",
    ]
    .iter()
    .any(|s| name.starts_with(s))
        || [
            ".xcodeproj",
            ".xcworkspace",
            ".csproj",
            ".fsproj",
            ".sln",
            ".cpp",
            ".c",
            ".swift",
        ]
        .iter()
        .any(|s| name.ends_with(s))
}

// Probe only known manifest files. Never execute project programs, hooks or package managers.
pub(super) fn read(root: &Path, name: &str) -> String {
    let path = root.join(name);
    let mut s = String::new();
    if fs::symlink_metadata(&path)
        .is_ok_and(|m| m.is_file() && !files::invalid(&m, true) && m.len() <= 524288)
        && let Some(path) = path.to_str()
        && let Ok(f) = files::open(path)
    {
        let _ = f.take(524288).read_to_string(&mut s);
    }
    s
}
fn version(s: &str) -> Option<String> {
    let v = s.trim().trim_matches(['"', '\'']);
    (v.len() <= 24
        && v.bytes().any(|b| b.is_ascii_digit())
        && v.chars()
            .all(|c| c.is_ascii_digit() || ".~^<> =v+-*".contains(c)))
    .then(|| v.to_string())
}
pub(super) fn detect(root: &Path, n: &BTreeSet<String>) -> Option<Detection> {
    let has = |s: &str| n.contains(s);
    let any = |a: &[&str]| a.iter().any(|s| has(s));
    let prefix = |p: &str| n.iter().any(|s| s.starts_with(p));
    let suffix = |p: &str| n.iter().any(|s| s.ends_with(p));
    let mut d = Detection::default();
    let mut strong = false;
    let mut add = |s: &str| {
        d.technologies.insert(s.into());
    };
    let mut cmd = |s: &str| {
        if !d.commands.iter().any(|c| c == s) {
            d.commands.push(s.into());
        }
    };
    let mut warn = |s: &str| {
        d.warnings.insert(s.into());
    };
    if has(".git") {
        d.git = if root.join(".git").is_file() {
            warn("Git worktree or submodule references external history.");
            "Linked Git"
        } else {
            "Git"
        }
        .into();
        if has(".gitmodules") {
            warn("Submodules may need their original remotes and local changes.");
        }
        if root.join(".git/objects/info/alternates").exists() {
            warn("Git object storage is shared outside this project.");
        }
        if root.join(".git/lfs").exists() {
            warn("Check locally available LFS objects and remote access.");
        }
    }
    if any(&[
        "package.json",
        "package-lock.json",
        "pnpm-workspace.yaml",
        "pnpm-lock.yaml",
        "yarn.lock",
        "bun.lock",
        "bun.lockb",
        "turbo.json",
        "nx.json",
        "angular.json",
    ]) || prefix("next.config.")
        || prefix("vite.config.")
        || prefix("svelte.config.")
    {
        add("Node.js");
        add("JavaScript");
        let pkg = read(root, "package.json");
        let obj: Value = serde_json::from_str(&pkg).unwrap_or_default();
        strong |= obj.is_object() || has("pnpm-workspace.yaml");
        if obj.get("workspaces").is_some() || has("pnpm-workspace.yaml") {
            add("Workspaces");
        }
        let manager = obj["packageManager"].as_str().unwrap_or("");
        if let Some(v) = obj["engines"]["node"]
            .as_str()
            .and_then(version)
            .or_else(|| version(&read(root, ".nvmrc")))
        {
            d.versions.insert(format!("Node {v}"));
        }
        for (k, v) in [
            ("next", "Next.js"),
            ("react", "React"),
            ("vue", "Vue"),
            ("@angular/core", "Angular"),
            ("vite", "Vite"),
            ("svelte", "Svelte"),
            ("electron", "Electron"),
            ("express", "Express"),
            ("@nestjs/core", "NestJS"),
            ("typescript", "TypeScript"),
            ("turbo", "Turborepo"),
            ("nx", "Nx"),
        ] {
            if ["dependencies", "devDependencies", "peerDependencies"]
                .iter()
                .any(|a| obj[a].get(k).is_some())
            {
                add(v);
            }
        }
        for (k, v) in [
            ("next.config.", "Next.js"),
            ("vite.config.", "Vite"),
            ("angular.json", "Angular"),
            ("svelte.config.", "Svelte"),
            ("turbo.json", "Turborepo"),
            ("nx.json", "Nx"),
        ] {
            if prefix(k) {
                add(v);
            }
        }
        if [
            "file:",
            "link:",
            "portal:",
            "patch:",
            "workspace:",
            "git+",
            "../",
        ]
        .iter()
        .any(|s| pkg.contains(s))
        {
            warn("Local, linked, patched or workspace dependencies may be required.");
        }
        if has("pnpm-lock.yaml") || has("pnpm-workspace.yaml") || manager.starts_with("pnpm@") {
            add("pnpm");
            cmd(if has("pnpm-lock.yaml") {
                "pnpm install --frozen-lockfile"
            } else {
                "pnpm install"
            });
        } else if any(&["bun.lock", "bun.lockb"]) || manager.starts_with("bun@") {
            add("Bun");
            cmd(if any(&["bun.lock", "bun.lockb"]) {
                "bun install --frozen-lockfile"
            } else {
                "bun install"
            });
        } else if has("yarn.lock") || manager.starts_with("yarn@") {
            add("Yarn");
            cmd(if manager.starts_with("yarn@1.") {
                "yarn install --frozen-lockfile"
            } else if manager.starts_with("yarn@") {
                "yarn install --immutable"
            } else {
                "yarn install"
            });
        } else {
            add("npm");
            cmd(if has("package-lock.json") {
                "npm ci"
            } else {
                "npm install"
            });
        }
        if let Some((tool, v)) = manager.split_once('@')
            && ["npm", "pnpm", "yarn", "bun"].contains(&tool)
            && let Some(v) = version(v)
        {
            d.versions.insert(format!("{tool} {v}"));
        }
        if !any(&[
            "package-lock.json",
            "pnpm-lock.yaml",
            "bun.lock",
            "bun.lockb",
            "yarn.lock",
        ]) {
            warn("No JavaScript lockfile found. Dependency versions may change.");
        }
    }
    if has("pubspec.yaml") || has("pubspec.lock") || has(".metadata") && has("lib") {
        add("Dart");
        strong |= has("pubspec.yaml");
        let s = read(root, "pubspec.yaml");
        if s.contains("workspace:") {
            add("Dart workspace");
        }
        if s.contains("path:") {
            warn("Dart path dependencies may be outside this folder.");
        }
        if let Some(v) = s
            .lines()
            .find_map(|l| l.trim().strip_prefix("sdk:").and_then(version))
        {
            d.versions.insert(format!("Dart {v}"));
        }
        if s.contains("flutter:")
            || s.contains("sdk: flutter")
            || has(".metadata")
            || has("android") && has("ios")
        {
            add("Flutter");
            cmd("flutter pub get");
        } else {
            cmd("dart pub get");
        }
    }
    if any(&["pom.xml", "mvnw", "mvnw.cmd"]) {
        add("Java");
        add("Maven");
        strong |= has("pom.xml");
        let s = read(root, "pom.xml");
        if s.contains("spring-boot") {
            add("Spring Boot");
        }
        if s.contains("<modules>") {
            add("Maven modules");
        }
        if s.contains("../") {
            warn("Maven references a parent path.");
        }
        cmd(if has("mvnw") {
            "./mvnw clean install"
        } else {
            "mvn clean install"
        });
    }
    if any(&[
        "gradlew",
        "build.gradle",
        "settings.gradle",
        "settings.gradle.kts",
        "build.gradle.kts",
    ]) {
        add("Gradle");
        strong |= any(&[
            "build.gradle",
            "build.gradle.kts",
            "settings.gradle",
            "settings.gradle.kts",
        ]);
        let s = [
            "build.gradle",
            "build.gradle.kts",
            "settings.gradle",
            "settings.gradle.kts",
        ]
        .map(|f| read(root, f))
        .join(" ");
        if has("build.gradle.kts") || s.contains("kotlin") {
            add("Kotlin");
        } else {
            add("Java");
        }
        if any(&["settings.gradle", "settings.gradle.kts"]) {
            add("Gradle modules");
        }
        if s.contains("com.android")
            || root.ends_with("android")
            || root.join("src/main/AndroidManifest.xml").is_file()
        {
            add("Android");
        }
        if s.contains("springframework.boot") {
            add("Spring Boot");
        }
        if s.contains("../") || s.contains("includeBuild") {
            warn("Gradle may require external build paths.");
        }
        cmd(if has("gradlew") {
            "./gradlew build"
        } else {
            "gradle build"
        });
    }
    if any(&[
        "pyproject.toml",
        "requirements.txt",
        "setup.py",
        "setup.cfg",
        "Pipfile",
        "Pipfile.lock",
        "uv.lock",
        "poetry.lock",
        "environment.yml",
    ]) || n
        .iter()
        .any(|s| s.starts_with("requirements-") && s.ends_with(".txt"))
    {
        add("Python");
        strong |= any(&[
            "pyproject.toml",
            "setup.py",
            "setup.cfg",
            "requirements.txt",
            "environment.yml",
            "Pipfile",
        ]) || n
            .iter()
            .any(|s| s.starts_with("requirements-") && s.ends_with(".txt"));
        let py = read(root, "pyproject.toml");
        if let Some(v) = version(&read(root, ".python-version")) {
            d.versions.insert(format!("Python {v}"));
        }
        if read(root, "requirements.txt")
            .lines()
            .any(|l| l.trim().starts_with("-e") || l.contains("../"))
            || py.contains("path =")
        {
            warn("Editable installs or local Python packages may need separate files.");
        }
        if has("uv.lock") {
            add("uv");
            if has("pyproject.toml") {
                cmd("uv sync --frozen");
            } else {
                warn("Recover pyproject.toml before restoring the uv environment.");
            }
        } else if has("poetry.lock") || py.contains("[tool.poetry]") {
            add("Poetry");
            if has("pyproject.toml") {
                cmd("poetry install");
            } else {
                warn("Recover pyproject.toml before restoring the Poetry environment.");
            }
        } else if has("environment.yml") {
            add("Conda");
            cmd("conda env create -f environment.yml");
        } else if any(&["Pipfile", "Pipfile.lock"]) {
            add("Pipenv");
            if has("Pipfile") {
                cmd(if has("Pipfile.lock") {
                    "pipenv sync"
                } else {
                    "pipenv install"
                });
            } else {
                warn("Recover the missing Pipfile before restoring the Pipenv environment.");
            }
        } else {
            add("pip");
            cmd("python -m venv .venv");
            if has("requirements.txt") {
                cmd("python -m pip install -r requirements.txt");
            } else if n
                .iter()
                .any(|s| s.starts_with("requirements-") && s.ends_with(".txt"))
            {
                warn(
                    "Choose the requirements file for your environment before installing packages.",
                );
            } else if any(&["pyproject.toml", "setup.py"]) {
                cmd("python -m pip install .");
            }
        }
    }
    if any(&["Cargo.toml", "Cargo.lock"]) {
        add("Rust");
        add("Cargo");
        strong |= has("Cargo.toml");
        let s = read(root, "Cargo.toml");
        if s.contains("[workspace]") {
            add("Cargo workspace");
        }
        if s.contains("../") || s.contains("[patch.") {
            warn("Cargo path or patched dependencies need review.");
        }
        if let Some(v) = s.lines().find_map(|l| {
            l.trim()
                .strip_prefix("rust-version")?
                .trim()
                .strip_prefix('=')
                .and_then(version)
        }) {
            d.versions.insert(format!("Rust {v}"));
        }
        cmd(if has("Cargo.lock") {
            "cargo build --locked"
        } else {
            "cargo build"
        });
    }
    if any(&["go.mod", "go.sum", "go.work"]) {
        add("Go");
        strong |= any(&["go.mod", "go.work"]);
        let s = read(root, "go.mod");
        if let Some(v) = s
            .lines()
            .find_map(|l| l.strip_prefix("go ").and_then(version))
        {
            d.versions.insert(format!("Go {v}"));
        }
        if has("go.work") {
            add("Go workspace");
        }
        if s.contains("replace ") || read(root, "go.work").contains("../") {
            warn("Go workspace or replace paths need review.");
        }
        cmd("go mod download");
    }
    if has("Package.swift") || suffix(".xcodeproj") || suffix(".xcworkspace") {
        strong = true;
        add("Swift");
        if has("Package.swift") {
            add("SwiftPM");
            cmd("swift package resolve");
        }
        if suffix(".xcodeproj") || suffix(".xcworkspace") {
            add("Xcode");
        }
    }
    if has("Podfile") {
        add("CocoaPods");
        cmd("pod install");
    }
    if has("CMakeLists.txt") || has("Makefile") && (suffix(".cpp") || suffix(".c")) {
        strong = true;
        if has("CMakeLists.txt") {
            add("CMake");
            cmd("cmake -S . -B build");
        } else {
            add("Make");
        }
        if suffix(".cpp") || read(root, "CMakeLists.txt").contains("CXX") {
            add("C++");
        } else {
            add("C");
        }
    }
    for (present, lang, tool, command) in [
        (
            suffix(".csproj") || suffix(".fsproj") || suffix(".sln"),
            ".NET",
            "NuGet",
            "dotnet restore",
        ),
        (has("composer.json"), "PHP", "Composer", "composer install"),
        (has("Gemfile"), "Ruby", "Bundler", "bundle install"),
    ] {
        if present {
            strong = true;
            add(lang);
            add(tool);
            cmd(command);
        }
    }
    if has("Assets")
        && has("ProjectSettings")
        && root.join("ProjectSettings/ProjectVersion.txt").is_file()
    {
        strong = true;
        add("Unity");
        add("C#");
    }
    if d.technologies.is_empty() {
        if !d.git.is_empty() {
            d.technologies.insert("Git".into());
        } else if has("node_modules") {
            d.technologies.insert("Node.js".into());
            warn("Dependency folder only. Confirm the project root and retain all contents.");
        } else {
            return None;
        }
        d.confidence = "Hint".into();
    } else {
        d.confidence = if strong { "High" } else { "Review" }.into();
    }
    Some(d)
}
