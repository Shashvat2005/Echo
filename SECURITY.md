# Security and data safety

Echo is a development preview. Use disposable data for validation. Keep independent backups. ZIPs, reports and the local index may contain sensitive data.

## Reporting a problem

If available, use **Security → Report a vulnerability** on the GitHub repository. Otherwise open a minimal issue requesting a private reporting channel. Withhold reproduction details that could put others at risk until a private channel is agreed. Never attach credentials, personal paths, real databases, bookmarks or private archives.

Include the build, OS and filesystem, the expected safeguard, and a minimal reproduction using generated files. If files may be at risk, stop writes, preserve the original, bin and journal, and record the last completed action. Never empty the bin to test recovery.

## Release checks

Use the repository release page and compare the download to its SHA-256 entry. A digest detects a changed download. It cannot establish publisher identity. Public development packages may lack distribution signatures or notarization.
