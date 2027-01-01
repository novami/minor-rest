# Changelog

Format after [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), versions `MAJOR.MINOR.PATCH`.

## [Unreleased]

## [0.11.0] - 2027-01-01

### Changed

- Tabs of the settings window are in one frame, the selected one has the accent color.

### Fixed

- Choosing OAuth 2.0 in Auth for the first time did nothing, the type stayed as it was until it was chosen again.
- After a change of the language the tabs and the title of the settings window kept the old one until the window was opened again.
- Buttons with an icon and tabs of requests have names for VoiceOver, and a request tab can be switched with it.
- Details of errors in JSON, JSONPath, YAML, addresses and imports are in the language of the app. Those of YAML were always in Czech, the others in English.
- The settings showed a version that waits for an administrator, and why an update failed, in English.

## [0.10.0] - 2026-12-31

### Changed

- Lines between panels are easier to see and labels, tabs and frames have the same rounded corners, as in the other Minor apps.

## [0.9.1] - 2026-12-30

### Fixed

- A restart for an update started in the settings asks first when a dialog with unsaved changes is open.
- Menus of projects and environments show a checkmark at the chosen one on macOS 27.
- Texts of the buttons in the toolbar do not end right at their edges.

## [0.9.0] - 2026-12-29

### Changed

- The app never restarts by itself for an update. A new version is downloaded and verified in the background and installed when you quit, or at once with the button in the toolbar. After 7 days without the update a bar over the request reminds you, once a day at most.
- Tabs of the request and of the response look the same and show the number of items in a colored badge beside the name.

## [0.8.0] - 2026-12-29

### Added

- Headers can be set globally and per environment too, in the same order as variables: global, project, environment, folder, request. The closest level wins.
- Any header can be locked. Its value is stored in the Keychain and hidden in history and masked cURL. A locked global header is sent to a new server only after you confirm it.
- A request lists the headers it inherits, where they come from, and can turn each of them off.

### Changed

- Auth offers only Basic and OAuth 2.0. A Bearer token or an API key is a locked header, and existing ones move there automatically. An API key already set to be sent in the query keeps working.
- Global, project, environment and folder settings share one window.
- Auth set closer to the request replaces an inherited `Authorization` header. No auth on a folder or request also leaves out inherited locked headers.
- The Auth tab says when an `Authorization` header signs the request in, and from which level it comes.
- Projects with many imported requests open with fewer Keychain operations.
- Request variables show only when the request has some.
- Importing an API with a Bearer or header API key scheme adds one locked header that the requests inherit.
- Imported parameters with an explicit example are enabled right away.
- Project and folder settings use highlighted cards with more padding, and folder icons in the sidebar are larger.
- The path parameters table starts at the left edge, and the count in a request tab is separated by a dot.

### Fixed

- Saving a request, folder or project on a Mac that does not have a secret value in its Keychain keeps the marker in the file, so others do not lose it.
- Bulk edit of headers hides locked values.
- Inherited HTTP settings of a project and request show the values from the app settings that are really used.
- After an update the app opens its window and works at once. What is new shows in a window of its own that nothing waits for.

## [0.7.4] - 2026-12-25

### Security

- An update that needs the password of an administrator is checked again right before it replaces the app. The old one comes back when the replacement fails, and the window no longer waits for the password.

## [0.7.3] - 2026-12-23

### Fixed
- The app no longer hangs when it restarts for an update and you choose to save unsaved requests.
- The app no longer hangs when Cmd+W without an open tab quits it and you choose to save unsaved requests of another project.

## [0.7.2] - 2026-12-22

### Security
- Passwords and tokens saved for a request or folder belong to its project, so another project that copies their ID cannot read them. Secrets of projects already on your list are carried over.
- When a project's settings turn off certificate verification, the app asks before sending to that host for the first time.
- A redirect to another address that would send the request body there again asks first. If you cancel, the redirect response is shown.
- The app asks before a project sends your global secret variables to a host for the first time.
- Secret variables from an imported Postman collection are stored in the Keychain instead of the project files.

### Fixed
- Pasting a cURL command with `-m inf` or a similar value no longer crashes the app, and an OpenAPI file with a broken `$ref` no longer does either.
- cURL import keeps the data of `-G` when the address already has a query, no longer takes the value of options such as `--retry-delay` for the address, and reads emoji and Windows line breaks correctly.
- Importing a JSON specification with escaped emoji no longer fails.
- Importing a large OpenAPI specification with schemas that reference each other no longer freezes the app.
- A failed import into an existing project leaves no unfinished folder behind.
- Cancel also works while the app is waiting for an OAuth 2.0 token, and the request is then not sent.
- A long response cut at the size limit no longer shows broken accented characters. Saved versions, history and variable extraction respect the encoding of the response.
- Word and Excel files in a response are treated as binary instead of unreadable text.
- Comparing two large, very different versions no longer freezes the app.
- Formatting HTML with many unclosed tags no longer uses up all memory.
- Saving a version of an older response whose body is no longer available reports an error instead of saving an empty body.
- A label being edited or versions selected in one request no longer carry over to another request.
- Request bodies between 64 and 256 kB are kept in the history.
- When saving environments fails, you can fix the problem and save again without duplicates. Changed project variables show up right away.
- A request sent right after launch uses the active environment.
- An address without a scheme that contains another address in its path works.
- An automatic update no longer restarts the app while environments, project or folder settings, a new project or an import are open.
- A project no longer disappears from the list when moving its folder fails or when you decline to open it at launch.
- Locating a missing project refuses the folder of a different project.
- A missing project that you open again is no longer listed twice.

## [0.7.1] - 2026-12-22

### Security
- A project with a crafted ID can no longer write its cookie file outside the app folder or point at other secrets in the Keychain.
- Copy as cURL quotes an unusual HTTP method, so pasting it into a terminal cannot run another command.
- Cookies set for a whole top-level domain are ignored.
- The cookie file is readable only by your user account.
- OAuth 2.0 tokens belong to the project that obtained them. Existing tokens have to be obtained again.

### Fixed
- The main window stays maximized after the app restarts.

## [0.7.0] - 2026-12-21

### Changed
- The window shown after an update lists what is new in the installed version.

## [0.6.0] - 2026-12-19

### Changed
- A project whose folder was moved or deleted stays in the project list as not found, where it can be located at its new place or removed.
- Project settings show the project folder and can move it.
- Text sizes, spacing and the size of dialogs are unified across the app, so some small labels are slightly larger and dialogs share one width.

### Fixed
- Saving a request no longer freezes the window while the Keychain and the disk are written.
- Extracting variables from a response larger than 64 MB is skipped with a message instead of loading the whole body into memory.

## [0.5.0] - 2026-12-18

### Added
- Import of Postman collections (v2.x) next to OpenAPI and Swagger.

### Changed
- New projects are created in `~/Projects/MinorREST` by default.
- The app uses its own YAML parser instead of Yams, so the Yams dependency and its license are gone; YAML parsing is much faster and uses less memory.
- YAML with duplicate mapping keys is rejected with the position of the repeated key, as it was with Yams.
- The About window no longer links third-party licenses, because the app bundles no third-party code.

### Fixed
- Clicking quickly through the sidebar opens the request that was clicked last.

## [0.4.0] - 2026-12-16

### Added
- The app ships the license texts of its third-party software, linked from the About window.

### Changed
- The About window shows a short description, the repository link, licenses and the copyright.

### Fixed
- The About window no longer shows the version number twice.

## [0.3.0] - 2026-12-16

### Changed
- Parameter, header and form tables use rounded fields like the variables and extraction tables, which are aligned with them.

### Fixed
- Launch arguments are no longer treated as files to open, which raised an alert that the file cannot be opened.
- Names and values in the parameter, header and form tables no longer stick to the column line, and the hints in the empty row are dimmed.

## [0.2.0] - 2026-12-16

### Added
- A plus button next to the search field in the sidebar creates a new request in the selected folder.
- After a restart for an update the app says that it was updated, and a failed automatic update is reported once (minor-swift-core 0.1.18).
- Several requests from one folder can be selected (⌘ or ⇧ click) and moved or deleted at once.
- The sidebar context menu sorts a folder's content once, by name or by request method.

### Changed
- The tab close button is on the left and appears on hover.
- The interface uses the system font on every display, the monospaced font stays for URLs, values and code.
- Request sections are a native segmented control, and the response panel is a thin bar until a request is sent.
- The parameter and header tables have grid lines and resizable columns.
- Auth, request settings, new project, import and project settings use native grouped forms that start at the left edge.
- The project name in the toolbar is bold and has a folder icon.
- The launch setting is now labelled "Open the last project and tabs on launch".

### Fixed
- The environment list in the Environments window is no longer centred and detached from its buttons.
- A project that cannot be opened on launch is no longer removed from the workspace.

## [0.1.9] - 2026-12-09

### Changed
- The automatic update check runs every hour (minor-swift-core 0.1.15).
- Importing an OpenAPI description from a URL accepts only http and https and stops at 50 MB. A failed import removes the half-created project.

### Fixed
- Saved responses no longer use an unchecked request id as a directory name, so a foreign project cannot make the app write outside `.responses`.
- Keychain items of a moved, renamed or deleted sensitive header are removed when the request, folder or project is saved.
- A failed cookie write no longer skips the history entry.

## [0.1.8] - 2026-12-08

### Added
- ⌘⇧S saves the response of the active tab as a new version and ⌘⇧C copies its cURL (both were menu placeholders). The history can be turned off (limit 0).

### Changed
- Folder secrets (auth, `Authorization`/`Cookie` headers) and secret variables of the project, folders and requests are stored in the Keychain, not in the YAML. A folder gets an `id` in `_folder.yaml` when it first has a secret. Removing or un-marking a secret variable also deletes its Keychain item. Items of deleted requests and folders stay so they can be restored from the Trash.
- Sending a file from outside the project (binary body, multipart) asks for confirmation once per project and file.
- Opening a project directory whose ID belongs to a project at another location asks for confirmation, because the stored secrets are bound to the project ID. A project that is already open under the same ID is not opened twice and the user is told.

### Fixed
- A redirect to a different origin no longer sends secret headers (`Authorization`, `Cookie`, API keys), and the OAuth2 token endpoint does not follow such redirects.
- Masking also covers secrets that appear URL-encoded or form-encoded. History files are readable only by the user.

## [0.1.7] - 2026-12-08

### Fixed
- The New project dialog no longer keeps opening and closing in a loop.

## [0.1.6] - 2026-12-08

### Changed
- Settings › Updates: the last check time is also updated when the check fails, and the reason is shown in red.

## [0.1.5] - 2026-12-08

### Fixed
- An app that macOS runs from a temporary read-only copy (the quarantine mark was not removed) can now update. Settings › Updates offers to remove the quarantine mark and restart.

## [0.1.4] - 2026-12-08

The release 0.1.3 was never published, its changes are here.

### Changed
- Update downloads show their progress.
- Settings tabs have no hover effect and rows are edited in a sheet.
- Responses of closed tabs are released from memory, and the history is not reloaded after a request is sent.

## [0.1.2] - 2026-12-07

### Changed
- The Updates tab is the same in every Minor app (automatic updates switch, current version, last check, check-and-update button). The menu item Check for Updates was removed.

## [0.1.1] - 2026-12-06
- Updates are installed automatically (the app restarts), but only when there are no unsaved tabs. An app that runs from a temporary read-only copy now says how to fix it instead of opening GitHub.

## [0.1.0] - 2026-12-04
- Migration to `minor-swift-core` and the `minor-swift-starter` template (xcconfig, CI, release, updater, logging, Keychain).
- macOS 26+, hardened runtime, Bundle ID `cz.novami.minor.rest`.
- Passwords, tokens and `Authorization`/`Cookie` values in requests are in the Keychain, and existing projects are migrated.
- OAuth2 `authorization_code` removed (no local listener).
