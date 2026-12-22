# Platform branches and releases

Develop on main. The macos and windows branches share its sources, tests, packaging configuration and workflows. Only the root README and export exclusions are generated per branch. Edit the [macOS](platform/macos.md) or [Windows](platform/windows.md) template on main before synchronizing. Never merge a platform README back into main.

Builds run on native GitHub-hosted desktops. Workflow artifacts expire after 14 days. A successful job must include the packaged engine checks. The Windows installer must also pass installed file comparisons, launch and uninstall checks. Keep signing keys outside the repository. Never replace an existing published binary or move a release tag.

For a development pre-release, record each source SHA, inspect the completed job, verify checksums and test the candidate separately. Include only the verified platforms. Publish SHA256SUMS.txt with exact filenames. Test each downloaded asset and update all README templates only after publication.
