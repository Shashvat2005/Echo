# Echo on macOS

Read the [macOS guide](platform/macos.md) for installation and access, [build instructions](../BUILDING.md) for dependencies and [release checks](RELEASE.md) for packaging. Flutter's native build hook produces both Rust slices. The Swift runner provides Finder integration, Quick Look and optional read-only bookmarks.

## Acceptance checklist

Use generated directories in a disposable account. Test folder selection, drop, access revocation and reconnects. Reopen a saved location and verify that a stale grant cannot authorize changes. Check Finder reveal and open behavior. For release validation use both ABI probes and an actual launch. A successful native engine probe cannot establish end-to-end sandbox access.
