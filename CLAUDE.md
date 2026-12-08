# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

EspansoUI is a macOS SwiftUI app for editing [Espanso](https://espanso.org) snippets through a two-pane snippet-manager UI. Each YAML file in Espanso's `match` folder (default `~/Library/Application Support/espanso/match`, including subfolders such as `packages/<name>/package.yml`) is shown as an expandable group. Each entry in a file's `matches:` list is a snippet. Edits save automatically: about a second after the last change, when the app moves to the background, and when it quits.

## Build and test

Run these from this directory (the one that holds `EspansoUI.xcodeproj`):

```sh
# App (macOS only). The project's default configuration is Release, so pass Debug explicitly.
xcodebuild -project EspansoUI.xcodeproj -scheme EspansoUI -destination 'platform=macOS' -configuration Debug build

# Unit tests live in the local package, not in the Xcode project
cd EspansoKit && swift test
cd EspansoKit && swift test --filter MatchFileTests/roundTripsWithoutChanges   # single test
```

`scripts/release.sh` builds a signed, notarized and stapled DMG in `build/release/` (git-ignored). It uses the `EspansoUI-notary` keychain profile and the Developer ID Application certificate for the team in the `TEAM_ID` environment variable (`SIGNING_IDENTITY` overrides the certificate). Each run uploads to Apple's notary service twice (app, then DMG) and takes several minutes.

Tests use Swift Testing (`@Test`, `#expect`). There are two test targets:
- `EspansoKitTests` covers parsing, writing and file storage.
- `EspansoAppModelTests` covers the app's `LibraryModel`: autosave, undo and redo, conflicts with other apps, and holding back snippets without an abbreviation. It runs against a temporary folder. `Sources/EspansoAppModel/LibraryModel.swift` is a **symlink** to `EspansoUI/LibraryModel.swift`, so the same file is compiled by both the app and the package. Keep `LibraryModel.swift` free of dependencies on other app files.

`realEspansoFilesRoundTrip` and `editingOneSnippetLeavesOthersUntouched` read the user's real Espanso folder if it exists. They write only to temporary copies, never to the real folder.

Debug builds accept `-selectTrigger "<abbreviation>"` on launch to preselect a snippet. This is useful for screenshots: run the binary inside `EspansoUI.app/Contents/MacOS/` directly.

## Layout

- `EspansoKit/`: a local Swift package (depends on [Yams](https://github.com/jpsim/Yams)) holding everything that doesn't need UI. The app target links it.
  - `YAMLValue`: an order-preserving YAML tree. Plain scalars (`.plain`) are kept verbatim so `true`, `42` or `~` keep their meaning. Quoted and block scalars become `.string`.
  - `Snippet`: one match. The keys the UI edits (`trigger`/`triggers`, `regex`, `label`, the content key, `word`, `propagate_case`, `vars`) are typed properties. Every other key goes into `extraEntries`, and `keyOrder` records the original order so saves produce small diffs.
  - `MatchFile`: parses and writes a whole file. It keeps the header comment block, other top-level keys (`imports`, `global_vars`), comments above each match (`leadingComments`) and trailing comments.
  - `YAMLWriter`: the emitter. Strings are double-quoted, or written as `|2` literal blocks when they span lines.
  - `MatchFileStore`: file discovery, atomic saves, and per-launch backups to `~/Library/Application Support/EspansoUI/Backups`. Only the newest `backupLaunchesKept` (5) session folders are kept. Pruning runs at launch and after each backup, and only touches folders named `yyyy-MM-dd_HH-mm-ss`. File > Delete All Backups calls `deleteAllBackups(in:)`, which does the same with a limit of 0. New match files are created with `0600` permissions because snippets can hold secrets. The atomic write keeps an existing file's permissions.
  - `Placeholders`: date/time format catalogs and the helpers behind the insert menus.
- `EspansoUI/`: the app.
  - `LibraryModel` (`@Observable`, `@MainActor`) owns the `GroupDocument`s, the selection, the filter, autosave, and every create, delete, move and save action. Each `GroupDocument` holds `file` (what the UI shows) and `savedFile` (what's on disk). It is dirty when `writableFile` (`file` minus snippets with no abbreviation) differs from `savedFile`.
  - **Undo:** typing goes through `LibraryModel.binding(for:in:)`, and the text fields handle its undo themselves. Every other change must go through `LibraryModel.edit(_:in:actionName:_:)` or call `recordUndo(_:_:)` first. These snapshot the group's `MatchFile` into the window's `UndoManager`. Creating, renaming and deleting a group register their own inverse actions.
  - `ContentTextEditor` wraps an `NSTextView` (TextKit 1) for the snippet text. `InvisiblesLayoutManager` draws the Show Invisibles symbols (`InvisibleCharacter` in EspansoKit) without changing the text. Selections are UTF-16 `NSRange`s, because Swift counts CRLF as one character. AppKit's typing undo stores text ranges and throws if the text changed underneath, so those steps are removed when the view goes away and when `GroupDocument.reloadCount` changes. Any code that replaces `file` without an undo step must increase it.
  - `SidebarView` and `SnippetEditorView` are the two panes. `InsertToolbar` holds the date, time, cursor, fill-in and script menus.

## Invariants worth keeping

- **Never lose data on save.** `MatchFile.verifiedYAMLText()` re-parses the generated YAML and refuses to save if it doesn't match what the app meant to write. Keep that check in the save path, and add a test in `MatchFileTests.roundTripsTrickyStrings` for any new scalar edge case.
- Unknown keys must round-trip. When adding a field to the UI, add its key to `Snippet.modeledKeys`, parse it in `Snippet.init(yaml:)`, and write it in `yamlValue`. Otherwise leave it in `extraEntries`.
- Comments are only kept at file and match level. Comments inside a match, or next to other top-level keys, are dropped when that file is saved.
- Yams expands YAML anchors and aliases, so they are written back as plain copies.
- Inserting a variable (date, clipboard, shell, form field) both adds an entry to `vars` and inserts a `{{name}}` token. Identical variables are reused. Fill-ins in Plain Text, Markdown and HTML snippets go into a single `form` variable (`{{form.field}}`). In Form snippets they go into `form_fields` (`[[field]]`).
- Files that fail to parse are shown read-only with the error. They are never written.
- Autosave never overwrites a file that another app changed after it was loaded. The group is marked `changedOnDisk` and its saving pauses until the user picks Keep My Version or Use Version on Disk. Modification dates are read through `FileManager`, not `URL.resourceValues`, because the latter caches the date on the `URL` instance.
- Snippets with an empty abbreviation stay in memory only, because Espanso rejects them. They're shown with an orange "No abbreviation" badge and listed in the warnings popover. Quitting warns that they'll be discarded.
- Abbreviation badge colors come from `GroupColor.palette` (in `LibraryModel.swift`). Each color is chosen for at least 4.5:1 contrast against white text, so check any new color before adding it. Colors are assigned in sidebar order: each new group gets the least-used color that differs from the group above it. Assignments are saved in UserDefaults (`groupColors`, keyed by relative path), and renaming a group carries its color over.
- **Abbreviation hold:** while the Abbreviation field has focus, `GroupDocument.heldAbbreviation` keeps the snippet's previous triggers. `writableFile` writes those, so Espanso never loads a half-typed trigger. The hold ends when the field loses focus or Return is pressed. `saveAll(committingAbbreviations: true)`, used by Save Now, switching apps and quitting, saves the typed value but keeps holding.
- Removing a variable also removes its `{{name}}` and `{{name.field}}` references from the content (`Snippet.removeVariable(at:)`). `VariableSummary.isUsed` flags variables that nothing in the snippet references.
- Dragging a snippet row carries the plain-text payload `espansoui-snippet:<groupID>:<snippetID>`. `onInsert` on another group's rows drops it at a position, and dropping on a group row appends it. `onMove` handles reordering within a group.

## Project settings

- The project file is Xcode 27's JSON-style `EspansoUI.xcodeproj/project.xcproj`. Change it with `xcrun xcodeproj` (`setting set`, `pkg add`, and so on) rather than by hand. The `EspansoUI/` source folder is a folder reference, so new Swift files are compiled automatically.
- The app target is macOS only, with **App Sandbox off** so it can read and write `~/Library/Application Support/espanso` directly. The hardened runtime is on, and Release builds set `CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO` so they don't carry `get-task-allow`.
- `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, and the `MemberImportVisibility` upcoming feature is on. Every module used must be imported in each file (for example `UniformTypeIdentifiers` for `.image`).
- SwiftUI layout gotcha: the detail pane is measured at narrow widths, where wrapped text reports a huge minimum height that stretched the whole window. `DetailView` wraps the editor in `.frame(minHeight: 0, maxHeight: .infinity)`, and `FieldBox` titles use `.fixedSize()`. Keep both.
