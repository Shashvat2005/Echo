"""Small offline marker matrix for Project Vault discovery.

Usage: python3 tool/vault_detection.py /absolute/path/to/echo_core
All project content is generated in a temporary directory.
"""
import sys
import tempfile
from pathlib import Path

from smoke import request


def put(root: Path, rel: str, content: str = "generated fixture\n") -> int:
    path = root / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    data = content.encode()
    path.write_bytes(data)
    return len(data)


def check_bundle(library: str) -> None:
    Path(library).resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="echo-vault-detection-") as tmp:
        base = Path(tmp).resolve() / "projects"
        base.mkdir()
        # Each tuple is a minimal root marker and the label expected from it.
        cases = {
            "react": ("package.json", '{"dependencies":{"react":"1"}}\n', "React"),
            "vue": ("package.json", '{"dependencies":{"vue":"1"}}\n', "Vue"),
            "angular": ("angular.json", "{}\n", "Angular"),
            "pnpm": ("pnpm-lock.yaml", "lockfileVersion: '9.0'\n", "pnpm"),
            "yarn": ("yarn.lock", "# generated\n", "Yarn"),
            "bun": ("bun.lock", "generated\n", "Bun"),
            "vite": ("vite.config.ts", "export default {};\n", "Vite"),
            "npm-workspace": ("package.json", '{"workspaces":["packages/*"]}\n', "Workspaces"),
            "yarn-workspace": ("package.json", '{"packageManager":"yarn@4.0.0","workspaces":["services/*"]}\n', "Yarn"),
            "python-uv": ("uv.lock", "version = 1\n", "uv"),
            "python-pipenv": ("Pipfile.lock", "{}\n", "Pipenv"),
            "python-conda": ("environment.yml", "name: generated\n", "Conda"),
            "svelte": ("svelte.config.js", "export default {};\n", "Svelte"),
            "electron": ("package.json", '{"dependencies":{"electron":"1"}}\n', "Electron"),
            "express": ("package.json", '{"dependencies":{"express":"1"}}\n', "Express"),
            "nestjs": ("package.json", '{"dependencies":{"@nestjs/core":"1"}}\n', "NestJS"),
            "nx": ("nx.json", "{}\n", "Nx"),
            "turbo": ("turbo.json", "{}\n", "Turborepo"),
            "python-lock": ("poetry.lock", "# generated\n", "Poetry"),
            "workspace": ("pnpm-workspace.yaml", "packages:\n  - apps/*\n", "Workspaces"),
            "swift": ("Package.swift", "// generated\n", "SwiftPM"),
            "xcode": ("Demo.xcodeproj/project.pbxproj", "// generated\n", "Xcode"),
            "php": ("composer.json", '{"require":{"php":"^8"}}\n', "PHP"),
            "ruby": ("Gemfile", "source 'https://invalid.example'\n", "Ruby"),
            "dotnet": ("Demo.csproj", "<Project />\n", ".NET"),
            "cmake": ("CMakeLists.txt", "project(generated CXX)\n", "CMake"),
            "unity": ("ProjectSettings/ProjectVersion.txt", "2022.3.0f1\n", "Unity"),
        }
        expected: dict[str, str] = {}
        sizes: dict[str, int] = {}
        for name, (marker, content, label) in cases.items():
            root = base / name
            root.mkdir()
            sizes[name] = put(root, marker, content)
            # Add a second ordinary file so size checks cover recursive inventory.
            sizes[name] += put(root, "src/generated.txt", f"{name} bytes\n")
            expected[str(root.resolve())] = label
        # Unity identification requires both conventional directories.
        sizes["unity"] += put(base / "unity", "Assets/.keep", "generated asset\n")
        # Git worktree recognition uses generated metadata and a worktree pointer.
        worktree = base / "git-worktree"
        put(worktree, ".git", "gitdir: ../git-main/.git/worktrees/generated\n")
        put(worktree, "README.md", "generated\n")
        expected[str(worktree.resolve())] = "Git"
        sizes["git-worktree"] = len(b"gitdir: ../git-main/.git/worktrees/generated\n") + len(b"generated\n")

        # Unsupported markerless folders and package-shaped files under dependency roots
        # are negative controls and must never become discoveries.
        negative = base / "unsupported-negative"
        put(negative, "notes.txt", "nothing that identifies a project\n")
        for dep in (base / "node_modules" / "fake", base / "vendor" / "fake"):
            put(dep, "package.json", '{"dependencies":{"react":"1"}}\n')
        found = request(Path(tmp) / "index.sqlite", "vaultDiscover", roots=[str(base)])
        projects = found["projects"]
        by_path = {str(Path(p["path"]).resolve()): p for p in projects}
        # A root-level Node marker makes the generated container a weak hint.
        expected[str(base.resolve())] = "Node.js"
        assert by_path[str(base.resolve())]['confidence'] == 'Hint'
        assert by_path[str(worktree.resolve())]['git'] == 'Linked Git'
        for rel in ['python-pipenv','python-lock','python-uv']:
            incomplete=by_path[str(base/rel)]
            assert incomplete['confidence'] == 'Review' and not incomplete['commands']
        without_hints = request(Path(tmp) / "index.sqlite", "vaultDiscover",
                                roots=[str(base)], hints=False)
        assert {Path(p['path']).name for p in without_hints['projects']} == set(cases)
        assert without_hints['size'] == sum(sizes[k] for k in cases)
        assert len(by_path) == len(projects), "duplicate discovery paths"
        assert set(by_path) == set(expected), ("discovery paths differ", set(by_path) ^ set(expected))
        for path, label in expected.items():
            assert label in by_path[path]["technologies"], (path, label, by_path[path])
            assert not by_path[path]["excluded"], (path, by_path[path])
        assert str(negative.resolve()) not in by_path
        assert all("node_modules" not in Path(p).parts and "vendor" not in Path(p).parts
                   for p in by_path)
        expected_size = sum(file.stat().st_size for file in base.rglob("*")
                            if file.is_file())
        assert found["size"] == expected_size, (found["size"], expected_size)
        measured = [path for path in expected if Path(path) != base]
        assert all(by_path[path]["size"] == sizes[Path(path).name] for path in measured), (
            "fixture byte totals differ", [(path, by_path[path]["size"], sizes[Path(path).name])
                                            for path in measured
                                            if by_path[path]["size"] != sizes[Path(path).name]])
        print(f"Vault discovery matrix passed: {len(expected)} expected paths including hints, 3 negative controls, "
              f"{found['size']} aggregate generated bytes.")


if __name__ == "__main__":
    check_bundle(sys.argv[1])
