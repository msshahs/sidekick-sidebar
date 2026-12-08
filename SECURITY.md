# Security

## Supported versions

Only the latest release gets security fixes.

## Reporting a vulnerability

Please use GitHub's private vulnerability reporting (Security › Report a vulnerability) rather than a public issue.
You should hear back within 7 days.

In scope: anything that lets another app or web page drive the sidebar's browser windows, read the saved Spaces,
or reach the app's local socket; the Chrome extension acting on windows or tabs it didn't open; and the update
path (appcast and signatures).

## How releases are made

Releases are built from a tagged commit, signed with a Developer ID and the hardened runtime, notarized by Apple
and published with a SHA-256 checksum. Updates are delivered with Sparkle and must carry the project's EdDSA
signature and the same Developer ID, or they are refused.
