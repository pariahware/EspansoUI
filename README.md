# EspansoUI

A Mac app for editing [Espanso](https://espanso.org) text-expansion snippets with a familiar two-pane snippet-manager layout instead of editing YAML by hand.

- Every `.yml` file in Espanso's `match` folder appears as an expandable group in the sidebar, with each snippet's abbreviation shown as a badge.
- The editor covers content type (Plain Text, Markdown, HTML, Image, Form), label, abbreviation or regex, case handling, and whole-word matching.
- Insert menus add the date, time, cursor position, clipboard contents, fill-in fields (single-line, multi-line, popup menu), shell command output, or another snippet. Each one writes the matching Espanso `vars` entry for you.
- Changes save automatically, and Undo/Redo (⌘Z / ⇧⌘Z) covers every edit, including deleting snippets and groups. Only files you changed are rewritten. Comments and any Espanso options the app doesn't edit are kept. Each changed file is backed up first to `~/Library/Application Support/EspansoUI/Backups`. Backups from the 5 most recent launches are kept, and older ones are deleted automatically. File > Delete All Backups removes them all.
- If another app changes a file while you're editing it, EspansoUI stops saving that file and asks which version to keep.
- A new snippet isn't saved until it has an abbreviation. While you type an abbreviation, Espanso keeps using the old one until you leave the field, press Return, or switch to another app, so half-typed triggers never go live.
- View > Show Invisibles (⇧⌘I, or the ¶ button above the text) marks line breaks (⏎), carriage returns (␍) and tabs (→). The marks are only drawn, so they never end up in a snippet.
- Drag snippets to reorder them or move them to another group. Double-click a group, or select it and press Return, to rename it.
- The warning button at the bottom of the sidebar lists duplicate abbreviations, snippets with no abbreviation, files changed by another app, and files that couldn't be read or saved.

Espanso reloads its configuration automatically when files change, so saved edits take effect right away.

## Requirements

- macOS 27.2 or later, Xcode 27
- Espanso, with its config at `~/Library/Application Support/espanso`. You can choose another folder in Settings.

## Building

```sh
xcodebuild -project EspansoUI.xcodeproj -scheme EspansoUI -destination 'platform=macOS' -configuration Debug build
cd EspansoKit && swift test
```

## Releasing

`scripts/release.sh` archives the app, signs it with the Developer ID certificate, notarizes and staples it, and wraps it in a notarized DMG at `build/release/EspansoUI-<version>.dmg`. It needs a "Developer ID Application" certificate in the keychain and notary credentials saved under the profile name `EspansoUI-notary` (`xcrun notarytool store-credentials`). Run it as `TEAM_ID=<your team ID> scripts/release.sh`; set `SIGNING_IDENTITY` to choose a certificate other than the team's Developer ID Application one. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` first, with `xcrun xcodeproj setting set --target EspansoUI`.

## License

MIT. See [LICENSE](LICENSE). It uses [Yams](https://github.com/jpsim/Yams), also MIT.
