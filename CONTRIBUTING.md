# Contributing

macOS 26+ on Apple Silicon, Xcode 26+, SwiftLint.

| Command | Purpose |
|---|---|
| `xcodebuild test -scheme MinorREST -destination 'platform=macOS,arch=arm64'` | tests (before every push, CI runs them only on `main` after the merge and on forks) |
| `swiftlint lint --strict` | lint (CI runs it with `--strict` too) |
| `python3 Scripts/check-i18n.py` | translations: complete cs/en, matching `{placeholders}`, used keys exist, no hard-coded UI texts |
| `python3 Scripts/check-ui.py` | fonts: only `AppFonts` roles, no system text styles or fixed sizes in views |

Build settings live only in `Config/*.xcconfig` (the app identity in `App.xcconfig`, the version in `Version.xcconfig`).

## Structure
- `App/` – `@main`, `AppDelegate`, window model, menu, resources (localization, assets).
- `Core/` – logic without UI (model, YAML, storage, HTTP, variables, import/export), `nonisolated`.
- `Features/` – UI by feature (`Request`, `Response`, `Sidebar`, `Environment`, `Settings`, `Shared`).
- `Tests/` – tests, only the main path and the most important edge cases. `Fixtures/Go` holds YAML from the Go version (the format does not change) and `Fixtures/OpenAPI` sample specifications.
- `Scripts/` – helper scripts (`check-i18n.py`, `check-ui.py`).

## Rules
- Sensitive values belong in the Keychain (`Secrets`/`RequestSecrets`), and headers or bodies never go to logs.
- No further external dependencies without explicit approval.
- Versions are `MAJOR.MINOR.PATCH`, and tag = version = GitHub Release name.
- Core errors are `CoreError` with a code, and UI texts live only in `App/Localizable.xcstrings`, through `t()`.
- Text in views uses only the `AppFonts` roles (`ui`, `small`, `heading`, `title`, `code`, `smallCode`, `badge`, `AppFonts.icon` for symbols) from the environment, never `.headline`, `.caption` or `.system(size:`, so the whole app scales from one place.
- The release procedure is described only in the [README](README.md#distribution-and-updates).
