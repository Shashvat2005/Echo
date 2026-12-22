# Contributing to Echo

Start from main. For risky changes, describe the expected behavior and failure cases before sending a pull request. Keep platform code behind the appropriate adapter. Shared changes, packaging scripts and edits to platform README templates belong on main.

1. Follow [BUILDING.md](BUILDING.md) on the target OS.
2. Reproduce the issue with generated data and include a regression test. Never use personal projects or real removable drives as destructive fixtures.
3. Run the shared checks and any affected package checks. Clearly distinguish local, translated, cross-compiled and native test results.
4. Submit a focused pull request. Include generated screenshots for visible changes and any safety or migration implications.

Preserve single-use cleanup plans, confirmation, survivor checks, journaling and native recycling. Avoid automatic cleanup of similar content. Do not commit installers, local settings, secrets or private data. Follow [SECURITY.md](SECURITY.md) for sensitive findings and [the branch strategy](docs/releasing.md) for platform updates.
