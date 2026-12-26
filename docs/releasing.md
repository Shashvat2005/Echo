# Platform branches and releases

Use one `pubspec.yaml` version and build number for both platforms. Stage the two native jobs together and publish their checksums in the same pre-release. If either package needs a code change after publication, increment the shared build number and rebuild both.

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

## Stage a development pre-release

1. Add release notes at `docs/notes/<full pubspec version>.md` on main. Synchronize the two platform branches and wait for their native jobs. Use the platform workflow IDs, not the parent CI run.
2. Dispatch **Prepare development release** from main. Supply the macOS run ID and, when successful, the Windows run ID. Leave **Create a GitHub draft** off for verification only. The workflow validates trusted branch names, workflow paths, source revisions, package signatures in the file format, and checksums. It refuses mismatched build inputs.
3. Review the verified-release artifact, package checks and generated source links. Draft mode needs contents write permission only on the final job. It refuses an existing tag or release. The draft is never automatically published.
4. Inspect the draft assets. Verify their exact names and remote digests against SHA256SUMS.txt. Publish as a pre-release only after acceptance. If Windows is pending, say so in the notes. Add it only after rechecking its source and native install evidence. Never overwrite an existing installer.
5. Download each asset from its public URL into a new directory, verify the checksums again, then update the download sections of README.md and both templates. Synchronize again. Record source and release commits separately.

A checksum ties bytes to the build record. It does not replace platform signing. Local builds can embed SDK and account paths. Use clean runners and inspect packaging evidence before uploading.
