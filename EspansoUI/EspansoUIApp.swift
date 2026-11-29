import AppKit
import EspansoKit
import SwiftUI

@main
struct EspansoUIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = LibraryModel()
    @AppStorage(ContentTextEditor.showInvisiblesDefaultsKey) private var showsInvisibles = false

    var body: some Scene {
        Window("EspansoUI", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 520)
                .onAppear { appDelegate.model = model }
        }
        .defaultSize(width: 1000, height: 680)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Snippet") { model.newSnippet() }
                    .keyboardShortcut("n")
                Button("New Group") { model.newGroup() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .saveItem) {
                // Changes save automatically; this saves pending edits right away.
                Button("Save Now") { model.saveAll(committingAbbreviations: true) }
                    .keyboardShortcut("s")
                Divider()
                Button("Reload from Disk") { model.reloadAll() }
                    .keyboardShortcut("r")
                Divider()
                Button("Delete All Backups…", action: confirmDeleteAllBackups)
            }
            CommandGroup(before: .toolbar) {
                Toggle("Show Invisibles", isOn: $showsInvisibles)
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Divider()
            }
            CommandGroup(replacing: .help) {
                Link("Espanso Documentation", destination: URL(string: "https://espanso.org/docs/")!)
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

/// Deleting backups can't be undone, so it asks first.
@MainActor private func confirmDeleteAllBackups() {
    let alert = NSAlert()
    alert.messageText = "Delete all backups?"
    alert.informativeText = "This permanently deletes every copy in ~/Library/Application Support/EspansoUI/Backups. Your Espanso files aren’t affected. You can’t undo this."
    alert.alertStyle = .warning
    alert.addButton(withTitle: "Cancel")
    let delete = alert.addButton(withTitle: "Delete Backups")
    delete.hasDestructiveAction = true
    if alert.runModal() == .alertSecondButtonReturn {
        MatchFileStore.deleteAllBackups(in: MatchFileStore.defaultBackupDirectory)
    }
}

/// Saves pending changes when the app quits, and warns about anything that can't be saved.
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: LibraryModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MatchFileStore.pruneBackups(in: MatchFileStore.defaultBackupDirectory)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        model.saveAll(committingAbbreviations: true)

        var problems: [String] = []
        let incomplete = model.groupsWithIncompleteSnippets.reduce(0) { $0 + $1.incompleteSnippets.count }
        if incomplete > 0 {
            problems.append(incomplete == 1
                ? "1 snippet has no abbreviation and will be discarded."
                : "\(incomplete) snippets have no abbreviation and will be discarded.")
        }
        for group in model.groupsWithConflicts {
            problems.append("“\(group.name)” was changed by another app, so your edits to it weren’t saved.")
        }
        for group in model.groups where group.saveError != nil && group.isDirty {
            problems.append("“\(group.name)” couldn’t be saved: \(group.saveError ?? "")")
        }
        guard !problems.isEmpty else { return .terminateNow }

        let alert = NSAlert()
        alert.messageText = "Some changes can’t be saved."
        alert.informativeText = problems.joined(separator: "\n\n")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}
