# Architecture guide

The [architecture reference](../ARCHITECTURE.md) describes ownership, invariants and storage. These are the main entry points for contributors.

| Area | Start here |
| --- | --- |
| Desktop shell and commands | [main.dart](../lib/main.dart), [engine.dart](../lib/engine.dart), [Rust dispatcher](../native/src/lib.rs) |
| Platform integration | [Swift](../macos/Runner/MainFlutterWindow.swift), [Windows C++](../windows/runner/flutter_window.cpp), [native build hook](../hook/build.dart) |
| Scanning and review | [Scan pipeline](../native/src/scan.rs), [review UI](../lib/review.dart), [folder pairs](../native/src/folder_index.rs) |
| Guarded operations | [Filesystem checks](../native/src/files.rs), [safety](../native/src/safety.rs), [database schema](../native/src/schema.sql) |
| Project Vault | [Workflow](../PROJECT_VAULT.md), [plan](../native/src/vault/plan.rs), [ZIP verification](../native/src/vault/archive.rs) |
