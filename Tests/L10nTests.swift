import MinorUpdater
import XCTest

@testable import MinorREST

@MainActor
final class L10nTests: XCTestCase {
    func testLanguageSwitchesAtRuntimeAndKeepsPlaceholders() {
        let l10n = L10n.shared
        let saved = l10n.language
        defer { l10n.language = saved }
        l10n.language = .cs
        XCTAssertEqual(t("menu.save"), "Uložit")
        XCTAssertEqual(t("import.done", ["count": "3"]), "Naimportováno požadavků: 3")
        l10n.language = .en
        XCTAssertEqual(t("menu.save"), "Save")
        XCTAssertEqual(t("import.done", ["count": "3"]), "Requests imported: 3")
    }

    func testDetailsOfErrorsAreInTheLanguageOfTheApp() throws {
        let saved = L10n.shared.language
        defer { L10n.shared.language = saved }
        L10n.shared.language = .cs
        func yaml(_ text: String) -> String {
            do { _ = try YamlParser.parse(text) } catch { return detailText((error as? CoreError)?.detail ?? "") }
            return ""
        }
        XCTAssertEqual(yaml("a: 1\na: 2\n"), "řádek 2, sloupec 1: duplicitní klíč \"a\", „a: 2“")
        XCTAssertEqual(detailText("3: invalid character ''' after object key"),
                       "3: neplatný znak ''' za klíčem objektu")
        XCTAssertEqual(detailText("2: expected ',' or '}' in object"), "2: v objektu očekáváno ',' nebo '}'")
        XCTAssertEqual(detailText("5: count() takes 1 argument"), "5: count() má mít počet argumentů 1")
        XCTAssertEqual(detailText("a: b.yaml: not UTF-8"), "a: b.yaml: není v UTF-8")
        XCTAssertEqual(detailText("already exists: /x: y"), "už existuje: /x: y")
        XCTAssertEqual(detailText("HTTP 404"), "HTTP 404")
        XCTAssertEqual(updateErrorText(UpdateError.http(503).localizedDescription),
                       "Server aktualizací odpověděl chybou HTTP 503.")
        XCTAssertEqual(updateErrorText(UpdateError.digestMismatch.localizedDescription),
                       "Stažená aktualizace neprošla ověřením, proto se nenainstalovala.")
        XCTAssertTrue(updateErrorText(UpdateError.quarantineNotRemoved("/A b.app").localizedDescription)
            .contains("com.apple.quarantine /A b.app a znovu"))
        XCTAssertEqual(updateErrorText("Jiná chyba"), "Jiná chyba")
        L10n.shared.language = .en
        XCTAssertEqual(yaml("a: 1\na: 2\n"), "line 2, column 1: duplicate key \"a\", “a: 2”")
    }
}
