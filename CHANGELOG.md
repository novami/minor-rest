# Changelog

Format after [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), versions `MAJOR.MINOR.PATCH`.

## [Unreleased]

### Changed
- Updates moved from their own tab to the bottom of General, the same section as in the other Minor apps (automatic updates switch, current version, last check, check-and-update button). The menu item Check for Updates was removed.

## [0.1.1] - 2026-12-06
- Updates are installed automatically (the app restarts), but only when there are no unsaved tabs. An app that runs from a temporary read-only copy now says how to fix it instead of opening GitHub.

## [0.1.0] - 2026-12-04
- Migration to `minor-swift-core` and the `minor-swift-starter` template (xcconfig, CI, release, updater, logging, Keychain).
- macOS 26+, hardened runtime, Bundle ID `cz.novami.minor.rest`.
- Passwords, tokens and `Authorization`/`Cookie` values in requests are in the Keychain, and existing projects are migrated.
- OAuth2 `authorization_code` removed (no local listener).
