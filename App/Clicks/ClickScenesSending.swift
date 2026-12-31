#if DEBUG
    import AppKit
    import Carbon.HIToolbox

    /// Přihlášení, potvrzení před odesláním, úrovně nastavení a tabulky.
    extension ClickCheck {
        func auth() {
            open("Login")
            section("Auth")
            choose("OAuth 2.0", in: all("Inherit", .popUpButton).first)
            check("the form of OAuth 2.0 is shown", sees("Token URL"))
            type("{{base}}/token", in: field("Token URL"))
            type("clicks", in: field("Client ID"))
            type("wrong", in: field("Client secret"))
            hands.picture("form")
            click("Get token")
            check("a wrong secret says why", hands.until(4) { any { $0.contains("invalid_client") } })
            hands.picture("wrong")
            type("right", in: field("Client secret"))
            click("Get token")
            check("the token is there", hands.until(4) { any { $0.hasPrefix("Token valid until") } })
            check("the error is gone", !any { $0.contains("invalid_client") })
            check("it is sent", send()?.headers["authorization"] == "Bearer client_credentials-header", state)
            click("Refresh")
            check("the token is refreshed", send()?.headers["authorization"] == "Bearer refresh_token-header", state)
            hands.picture("token")
            click("Body", .radioButton)
            click("Query parameter", .radioButton)
            check("the prefix is not needed in the address", hands.until(1) { all("Prefix", .staticText).isEmpty })
            click("Delete")
            check("the token is deleted", sees("No token"))
            check(
                "a new one goes to the address",
                send()?.path.contains("access_token=client_credentials-body") == true, state)
            click("Header", .radioButton)
            choose("Password", in: all("Client credentials", .popUpButton).first)
            type("dana", in: field("Username"))
            type("pass", in: field("Password"))
            check("the password grant signs in", send()?.headers["authorization"] == "Bearer password-body", state)
            hands.key("s", .command)
            check(
                "the secrets stay out of the file",
                hands.until(2) { file("login.req.yaml").contains("oauth2") }
                    && !file("login.req.yaml").contains("right") && !file("login.req.yaml").contains("pass\n"),
                file("login.req.yaml"))
            choose("Basic auth", in: all("OAuth 2.0", .popUpButton).first)
            type("dana", in: field("Username"))
            type("pass", in: field("Password"))
            check("Basic auth is sent", send()?.headers["authorization"] == "Basic ZGFuYTpwYXNz", state)
        }

        private func any(_ test: (String) -> Bool) -> Bool {
            hands.front.map { ClickElement.all(in: $0).contains { test($0.value) || test($0.label) } } ?? false
        }

        // MARK: Potvrzení

        func consent() {
            open("Secure")
            let refused = hands.answering("Cancel") {
                click("Send"); _ = hands.until(2) { false }
            }
            check(
                "a server without a valid certificate is asked about", refused?.contains("127.0.0.1") == true,
                refused ?? "no dialog")
            check("Cancel sends nothing", run == nil, state)
            hands.answering("Send without verification") {
                click("Send"); _ = received()
            }
            check("the answer sends it", received()?.port == ports[2], state)
            check("the consent is remembered", send()?.port == ports[2], state)

            open("Away")
            let away = hands.answering("Cancel") {
                click("Send"); _ = received()
            }
            check(
                "a redirect with a body is asked about", away?.contains(":\(ports[1])") == true, away ?? "no dialog")
            check("Cancel shows the redirect", run?.result?.status == 307, state)
            hands.answering("Send body") {
                click("Send"); _ = received()
            }
            check("the answer sends the body there", received()?.port == ports[1] && received()?.body == "{}", state)

            hands.key("e", .command)
            select("Global")
            section("Headers")
            add("X-Key", "hush")
            click("Secret value (stored in Keychain)", inRow: "X-Key")
            click("Save")
            check("the settings close", hands.until(2) { model.scopeSettings == nil })
            check("the value is not in the file", !globals.contains("hush") && globals.contains("X-Key"), globals)
            open("Login")
            let secret = hands.answering("Cancel") {
                click("Send"); _ = hands.until(2) { false }
            }
            check("a global locked header is asked about", secret?.contains("X-Key") == true, secret ?? "no dialog")
            check("Cancel sends nothing", run == nil, state)
            hands.answering("Send") {
                click("Send"); _ = received()
            }
            check("the answer sends it", received()?.headers["x-key"] == "hush", state)
            check("it is asked once", send()?.headers["x-key"] == "hush", state)
        }

        private var globals: String {
            (try? String(contentsOf: folder.appending(path: "app/globals.yaml"), encoding: .utf8)) ?? ""
        }

        // MARK: Úrovně nastavení

        func levels() {
            hands.key("e", .command)
            check(
                "⌘E opens the environment in use",
                sees("Environment name") || fields().first?.first?.stringValue == "Dev")
            add("secret1", "s3cret")
            click("Secret value (stored in Keychain)", inRow: "secret1")
            check(
                "the secret value is hidden",
                hands.until(1) { fields().joined().contains { $0 is NSSecureTextField } })
            click("Show secret values", nil)
            check("it can be shown", hands.until(1) { !fields().joined().contains { $0 is NSSecureTextField } })
            select("Shop")
            section("Headers")
            add("X-Project", "p")
            select("Users")
            check("the tab stays when another level is chosen", sees("Bulk edit", nil))
            add("X-Folder", "{{secret1}}")
            hands.picture("levels")
            click("Save")
            check("three levels are saved at once", hands.until(2) { model.scopeSettings == nil })
            check(
                "the environment is in its file",
                file("environments/dev.yaml").contains("secret1")
                    && !file("environments/dev.yaml").contains("s3cret"), file("environments/dev.yaml"))
            check("the project too", file("minorrest.yaml").contains("X-Project"), file("minorrest.yaml"))
            check("the folder too", file("users/_folder.yaml").contains("X-Folder"), file("users/_folder.yaml"))
            open("Alfa", in: "Users")
            let echo = send()
            check(
                "the request takes them all",
                echo?.headers["x-project"] == "p" && echo?.headers["x-folder"] == "s3cret", state)
            menus.alone {
                click("Effective variables")
                check("the overview hides the secret value", sees("secret1") && sees("••••"))
                hands.picture("overview")
                hands.key(kVK_Escape)
            }
            check("Escape closes the overview", hands.until(2) { all("••••").isEmpty })
            section("Headers")
            check("the inherited headers are listed", sees("Folder: Users") || sees("Project"))
            hands.picture("inherited")
            click("Turn off", nil, 0)
            let rest = send()?.headers
            check(
                "one can be turned off for the request",
                rest != nil && (rest?["x-folder"] == nil) != (rest?["x-project"] == nil), state)
            hands.key("s", .command)
            environments()
        }

        private func environments() {
            hands.key("e", .command)
            click("Add environment")
            type("Live", in: fields().first?.first)
            click("Duplicate environment")
            check(
                "the copy has its name", hands.until(1) { fields().first?.first?.stringValue == "Live – copy" },
                fields().first?.first?.stringValue ?? "")
            click("Delete environment")
            select("Dev")
            click("Delete environment")
            click("Save")
            check("the changes are saved", hands.until(2) { model.scopeSettings == nil })
            check(
                "only the new one is left",
                hands.until(2) { model.environments.environments(model.projects.activeID).map(\.name) == ["Live"] },
                model.environments.environments(model.projects.activeID).map(\.name))
            check(
                "the deleted one is in the trash",
                file("../trash/dev.yaml").contains("Dev") && file("environments/dev.yaml").isEmpty)
            check("no environment is in use", model.environments.active(model.projects.activeID) == nil)
            // Nabídky v liště o sobě název neříkají, první jsou projekty a druhá prostředí.
            let menus = ClickElement.all(in: hands.front ?? NSWindow()).filter {
                $0.role == NSAccessibility.Role.menuButton.rawValue
            }
            choose(
                "Live", in: menus.sorted { ($1.center.y, $0.center.x) < ($0.center.y, $1.center.x) }.dropFirst().first
            )
            check(
                "the toolbar chooses one",
                hands.until(2) { model.environments.active(model.projects.activeID)?.name == "Live" })
            hands.key("e", .command)
            check("⌘E opens it", hands.until(3) { fields().first?.first?.stringValue == "Live" })
            type("Lost", in: fields().first?.first)
            hands.key(kVK_Escape)
            check(
                "Escape closes without saving",
                hands.until(2) { model.scopeSettings == nil } && !file("environments/live.yaml").isEmpty)
        }

        // MARK: Tabulky

        func tables() {
            open("Login")
            section("Params")
            add("first", "1")
            type("second", in: newRow()?.first)
            check("writing to the last row adds one", query == ["first", "second"], query)
            click("", .checkBox, 0)
            check("a switched off row is not sent", send()?.path == "/echo?second=", state)
            click("Bulk edit", nil)
            hands.wait(0.3)
            check("the bulk edit has the rows", any { $0.contains("//") && $0.contains("second") })
            click("Table", nil)
            click("Delete row", inRow: "first")
            check("the row is deleted", query == ["second"], query)
            locking()
        }

        private var query: [String] { model.tabs.active?.draft.params.query.map(\.name) ?? [] }

        private func locking() {
            section("Headers")
            add("X-Token", "abc")
            click("Secret value (stored in Keychain)", inRow: "X-Token")
            hands.key(kVK_Tab)
            check(
                "the locked value is hidden",
                hands.until(1) { fields().joined().contains { $0 is NSSecureTextField } })
            check("it is sent", send()?.headers["x-token"] == "abc", state)
            hands.key("s", .command)
            check(
                "it is not in the file",
                hands.until(2) { file("login.req.yaml").contains("X-Token") }
                    && !file("login.req.yaml").contains("abc"), file("login.req.yaml"))
            click("Show secret values", nil)
            check("it can be shown", hands.until(1) { !fields().joined().contains { $0 is NSSecureTextField } })
            click("Secret value (stored in Keychain)", inRow: "X-Token")
            check("it can be unlocked", model.tabs.active?.draft.headers.first?.secret == false)
            type("Authorization", in: newRow()?.first)
            hands.key(kVK_Escape)
            check("a sensitive name is locked by itself", model.tabs.active?.draft.headers.last?.isSecret == true)
            hands.picture("headers")
        }
    }
#endif
