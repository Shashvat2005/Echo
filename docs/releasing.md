# Platform branches and releases

Develop on main. The macos and windows branches share its sources, tests, packaging configuration and workflows. Only the root README and export exclusions are generated per branch. Edit the [macOS](platform/macos.md) or [Windows](platform/windows.md) template on main before synchronizing. Never merge a platform README back into main.

Builds run on native GitHub-hosted desktops. Workflow artifacts expire after 14 days. A successful job must include the packaged engine checks. The Windows installer must also pass installed file comparisons, launch and uninstall checks. Keep signing keys outside the repository. Never replace an existing published binary or move a release tag.

For a development pre-release, record each source SHA, inspect the completed job, verify checksums and test the candidate separately. Include only the verified platforms. Publish SHA256SUMS.txt with exact filenames. Test each downloaded asset and update all README templates only after publication.

## Synchronize after merging to main

Use a clean checkout with Python 3.9 or later. Fetch before rendering, and keep the platform refs checked out nowhere. Never mirror all refs. The helper prepares both local refs atomically, and stops if either platform contains changes that the previous templates do not explain.

```sh
git switch main
git fetch origin
git merge --ff-only origin/main
python3 tool/sync_platforms.py
python3 tool/sync_platforms.py --check
git diff --stat main macos --
git diff --stat main windows --
git push --atomic origin macos windows
```

Each new tip includes main and preserves the earlier platform tip. The two generated files are README.md and .gitattributes. Git checkouts keep both toolchains so Flutter can resolve all plugins. Platform source archives exclude the other runner and its platform-only packaging tools with export-ignore. The compiled distributions contain only their own platform.
