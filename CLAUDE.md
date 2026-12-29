# MinorREST

REST klient pro macOS 26+ (Apple Silicon), Swift: SwiftUI + AppKit, URLSession, YAML (vlastní parser v `Core/YAML`), tajemství v Keychain, aktualizace `MinorUpdater` z `novami/minor-swift-core`. Go/Wails verze je jen v tagu `go-wails-f4` (reference). Struktura a pravidla: `CONTRIBUTING.md`, příkazy a release: `README.md`.

## Konvence kódu
- Logika v `Core/` (bez SwiftUI/AppKit, `nonisolated`, testovatelná); `Features/` a `App/` jen views a `@Observable @MainActor` stores.
- Swift 6 strict concurrency; modely `struct … : Codable, Sendable, Equatable`, sdílený stav v `actor` nebo za zámkem.
- Build jen v `Config/*.xcconfig`; `MinorREST.xcodeproj` je commitnutý. Jediná závislost je `minor-swift-core`.
- Do logů nikdy `Authorization`/`Cookie` ani těla; citlivé hodnoty requestů jen v Keychainu (`RequestSecrets`).
- Jednořádková pole s proměnnými = `VarField` (ne `CodeTextView`). JSON formátovat `JSONFormatter` z jádra, ne `JSONSerialization`.
- Chyby jako `CoreError` s kódem, UI texty jen v `Localizable.xcstrings` přes `t()`.
- UTF-8 + NFC; názvy souborů ASCII slug, diakritika jen v poli `name`; YAML formát zpětně čitelný z Go verze, navíc jen nepovinná pole (`secret` u hlaviček, `headers` u prostředí a globálních).
- Složky s velkým počátečním písmenem (výjimka `.github`). Dokumentace (.md) anglicky, texty v aplikaci česky a anglicky.
- Testy: hlavní cesta + nejdůležitější edge case, Swift Testing (`@Test(arguments:)`); případy z Go testů v tagu `go-wails-f4`.
