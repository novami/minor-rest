# MinorREST

A simple and clear REST client for macOS (Apple Silicon), written in Swift (SwiftUI).

- Projects → folders → requests, stored as readable YAML files (git-friendly)
- GET, POST, PUT, PATCH, DELETE, HEAD, OPTIONS, with raw / form-urlencoded / multipart / binary bodies
- Environments, secret values in the macOS Keychain
- Authorization: Basic, OAuth2, tokens and API keys as locked headers
- Variables and headers on every level: global, project, environment, folder, request (the closest one wins)
- HTTP/1.1 / HTTP/2 (as the server allows), redirects, detailed timing, IP addresses, header and body sizes
- Saved responses with automatic versioning and a comparison of versions
- OpenAPI 3.x / Swagger 2.0 and Postman collection (v2.x) import, copy a request as cURL with one click
- Automatic updates from GitHub Releases

## Download
Get the latest `MinorREST-X.Y.Z.zip` from the [Releases](https://github.com/novami/minor-rest/releases/latest) page, unzip it and drag `MinorREST.app` to Applications. The app updates itself from the same releases.

## Requirements
- macOS 26 or later, **Apple Silicon (arm64) only**.
- Dependencies: [minor-swift-core](https://github.com/novami/minor-swift-core) (logging, Keychain, updater). YAML is handled by the app's own parser in `Core/YAML`. Everything else is a system framework.

## Build and tests
```bash
xcodebuild test -scheme MinorREST -destination 'platform=macOS,arch=arm64'
swiftlint lint --strict
python3 Scripts/check-i18n.py
python3 Scripts/check-ui.py
```
The Debug build is signed "to run locally" (no certificate) and the updater is off in it. Structure and rules: [CONTRIBUTING.md](CONTRIBUTING.md).

## Sensitive data
Secret variables, passwords, locked headers and `Authorization` / `Cookie` values are stored in the macOS Keychain (service `MinorREST`), and only the `{{keychain}}` marker stays in the YAML files. Existing projects are migrated automatically when opened. Headers and bodies are never written to logs.

## Distribution and updates
Developer ID and notarization, updates from GitHub Releases (`MinorUpdater` checks the SHA-256, the Developer ID signature with the same Team ID, the Bundle ID and a higher version). A release is made by a tag `X.Y.Z` on `main` (`git tag 1.2.3 && git push origin 1.2.3`) and the asset is named `MinorREST-X.Y.Z.zip`.

Before tagging, rewrite `updates.notes` in `App/Localizable.xcstrings` (every language) for the version being released: 3 to 6 short sentences, one per line. The window shown after an update lists them as bullets.

**The release workflow fails without the repository secrets:** `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (lint and tests work without them). `DEVELOPMENT_TEAM` must be set in `Config/App.xcconfig`.

Status: in development, releases are listed in the [CHANGELOG](CHANGELOG.md).

## License

[MIT](LICENSE). The app bundles no third-party code.
