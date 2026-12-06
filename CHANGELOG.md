# Changelog

Formát dle [Keep a Changelog](https://keepachangelog.com/cs/1.1.0/), verze `MAJOR.MINOR.PATCH`.

## [Nevydáno]

## [0.1.1] - 2026-12-06
- Aktualizace se instalují automaticky (aplikace se restartuje), jen když nejsou neuložené taby. Aplikace spuštěná z dočasné kopie jen pro čtení teď napíše, jak to opravit, místo otevření GitHubu.

## [0.1.0] - 2026-12-04
- Migrace na `minor-swift-core` a šablonu `minor-swift-starter` (xcconfig, CI, release, updater, logování, Keychain).
- macOS 26+, hardened runtime, Bundle ID `cz.novami.minor.rest`.
- Hesla, tokeny a hodnoty `Authorization`/`Cookie` v requestech jsou v Keychainu; stávající projekty se zmigrují.
- OAuth2 `authorization_code` odstraněn (žádný lokální listener).
