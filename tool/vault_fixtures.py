"""Generate disposable project trees for vault discovery and roundtrip checks.

Only standard-library operations are used. ``generate`` requires an existing,
empty directory and returns expected project paths (relative to that directory)
with one technology label per project.
"""
from pathlib import Path


def generate(root: Path) -> dict[str, str]:
    root = Path(root)
    if not root.is_dir() or any(root.iterdir()):
        raise ValueError("fixture root must be an existing empty directory")

    expected: dict[str, str] = {}

    def put(rel: str, content: str) -> None:
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def project(rel: str, label: str, files: dict[str, str]) -> None:
        expected[rel] = label
        for name, content in files.items():
            put(f"{rel}/{name}", content)

    project("node-app", "Node.js", {
        "package.json": '{"name":"echo-node-fixture","version":"1.0.0"}\n',
        "src/index.js": 'console.log("generated node fixture");\n',
    })
    project("next-app", "Next.js", {
        "package.json": '{"name":"echo-next-fixture","dependencies":{"next":"15.0.0","react":"19.0.0"}}\n',
        "app/page.tsx": 'export default function Page() { return <main>Fixture</main>; }\n',
    })
    project("flutter-app", "Flutter", {
        "pubspec.yaml": 'name: echo_flutter_fixture\ndependencies:\n  flutter:\n    sdk: flutter\nenvironment:\n  sdk: ">=3.0.0 <4.0.0"\n',
        "lib/main.dart": 'void main() {}\n',
        "android/settings.gradle": "rootProject.name = 'echo_flutter_fixture'\n",
        "android/app/build.gradle": "plugins { id 'com.android.application' }\n",
        "android/app/src/main/AndroidManifest.xml": '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application /></manifest>\n',
        "rust-plugin/Cargo.toml": '[package]\nname = "echo-flutter-rust-plugin"\nversion = "0.1.0"\nedition = "2021"\n',
        "rust-plugin/src/lib.rs": 'pub fn generated() -> bool { true }\n',
    })
    expected["flutter-app/rust-plugin"] = "Rust"
    project("spring-maven", "Spring Boot", {
        "pom.xml": '<project><modelVersion>4.0.0</modelVersion><groupId>local.fixture</groupId><artifactId>echo-spring-fixture</artifactId><version>1.0</version><parent><groupId>org.springframework.boot</groupId><artifactId>spring-boot-starter-parent</artifactId><version>3.3.0</version></parent></project>\n',
        "src/main/java/local/fixture/App.java": 'package local.fixture; public class App { public static void main(String[] args) {} }\n',
    })
    project("android-gradle", "Android", {
        "settings.gradle": "pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }; rootProject.name = 'EchoFixture'; include ':app'\n",
        "build.gradle": "plugins { id 'com.android.application' version '8.5.0' apply false }\n",
        "app/build.gradle": "plugins { id 'com.android.application' }; android { namespace 'local.fixture'; compileSdk 35 }\n",
        "app/src/main/AndroidManifest.xml": '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application /></manifest>\n',
    })
    project("python-venv", "Python", {
        ".venv/pyvenv.cfg": 'home = /generated/fixture/python\ninclude-system-site-packages = false\nversion = 3.12.0\n',
        "pyproject.toml": '[project]\nname = "echo-python-fixture"\nversion = "0.1.0"\n',
        "requirements.txt": "",
        "src/echo_fixture.py": 'def value():\n    return "generated"\n',
    })
    project("rust-app", "Rust", {
        "Cargo.toml": '[package]\nname = "echo-rust-fixture"\nversion = "0.1.0"\nedition = "2021"\n',
        "src/main.rs": 'fn main() { println!("generated rust fixture"); }\n',
    })
    project("go-app", "Go", {
        "go.mod": 'module example.invalid/echo-fixture\n\ngo 1.20\n',
        "main.go": 'package main\nfunc main() {}\n',
    })
    project("mixed-workspace", "Node.js", {
        "README.md": 'Generated mixed workspace.\n',
        "package.json": '{"name":"echo-mixed-workspace","private":true}\n',
        "Cargo.toml": '[workspace]\nmembers = ["rust-member"]\nresolver = "2"\n',
        "rust-member/Cargo.toml": '[package]\nname = "echo-mixed-rust-member"\nversion = "0.1.0"\nedition = "2021"\n',
        "rust-member/src/lib.rs": 'pub fn generated() -> bool { true }\n',
        "python/pyproject.toml": '[project]\nname = "echo-mixed-python"\nversion = "0.1.0"\n',
    })

    # Two nested repositories model repository boundaries. No repository command runs.
    project("nested-repositories", "Node.js", {
        ".git/HEAD": 'ref: refs/heads/main\n',
        "package.json": '{"name":"echo-parent-repository"}\n',
        "child/.git/HEAD": 'ref: refs/heads/main\n',
        "child/Cargo.toml": '[package]\nname = "echo-nested-rust"\nversion = "0.1.0"\nedition = "2021"\n',
        "child/src/main.rs": 'fn main() {}\n',
    })
    expected["nested-repositories/child"] = "Rust"

    project("local-dependency", "Node.js", {
        "package.json": '{"name":"echo-local-dependency-host","dependencies":{"fixture-lib":"file:vendor/fixture-lib"}}\n',
        "package-lock.json": '{"name":"echo-local-dependency-host","lockfileVersion":3,"requires":true,"packages":{"":{"name":"echo-local-dependency-host","dependencies":{"fixture-lib":"file:vendor/fixture-lib"}},"node_modules/fixture-lib":{"version":"0.0.1","resolved":"file:vendor/fixture-lib"}}}\n',
        "vendor/fixture-lib/package.json": '{"name":"fixture-lib","version":"0.0.1"}\n',
        "vendor/fixture-lib/index.js": 'module.exports = "locally edited dependency";\n',
        "vendor/fixture-lib/LOCAL_EDIT.txt": 'Edited fixture content; preserve through roundtrip.\n',
    })

    # Deliberate false positives: names or isolated markers without project context.
    put("false-positives/package.json.txt", '{"name":"not-a-project"}\n')
    put("false-positives/Cargo.toml.example", '[package]\nname="example-only"\n')
    put("false-positives/random/.gitignore", 'target/\n')
    put("false-positives/readme.md", 'No project metadata here.\n')
    put("false-positives/node_modules/README.md", 'Dependency-only marker fixture.\n')
    put("unknown-project/notes.txt", 'No project manifest or source marker.\n')
    return expected
