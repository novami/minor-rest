# Security

## Reporting a vulnerability

Do not report vulnerabilities in a public issue. Use
[Private vulnerability reporting](https://github.com/novami/minor-rest/security/advisories/new)
on GitHub (the Security tab → Report a vulnerability).

Only the latest released version is supported.

## Principles

- Secret values (passwords, tokens) are stored in the macOS Keychain, not in the project YAML files.
- The app has no telemetry. Network traffic consists only of the requests the user sends.
- The repository must contain no keys, certificates or provisioning profiles. Release signing keys belong in GitHub Secrets.
- Updates are downloaded by `MinorUpdater` from GitHub Releases and verified by the SHA-256, the Developer ID signature (same Team ID), the Bundle ID and a higher version.
