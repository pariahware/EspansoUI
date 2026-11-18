import AppKit
import EspansoKit
import SwiftUI

struct ContentView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 480)
        } detail: {
            DetailView()
                .navigationSplitViewColumnWidth(min: 520, ideal: 700)
        }
        .searchable(text: $model.filterText, placement: .sidebar, prompt: "Filter")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button("New Snippet", systemImage: "plus") { model.newSnippet() }
                    .help("New snippet (⌘N)")
                Button("New Group", systemImage: "folder.badge.plus") { model.newGroup() }
                    .help("New group (⇧⌘N)")
                Button("Delete", systemImage: "trash", action: deleteSelection)
                    .help(deleteHelp)
                    .disabled(!canDelete)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings")
                Button("Help", systemImage: "questionmark.circle") {
                    openURL(URL(string: "https://espanso.org/docs/matches/basics/")!)
                }
                .help("Espanso documentation")
            }
        }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message))
        }
        .confirmationDialog(
            "Delete the group “\(model.groupPendingDeletion?.name ?? "")”?",
            isPresented: Binding(get: { model.groupPendingDeletion != nil }, set: { if !$0 { model.groupPendingDeletion = nil } }),
            presenting: model.groupPendingDeletion
        ) { group in
            Button("Move to Trash", role: .destructive) { model.delete(group) }
        } message: { group in
            Text("The file \(group.relativePath) and its \(group.file.matches.count) snippets will be moved to the Trash. You can undo this with ⌘Z.")
        }
        .onAppear { model.undoManager = undoManager }
        .onChange(of: undoManager) { model.undoManager = undoManager }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.reloadAll()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            // Switching apps (for example to try a snippet) saves the abbreviation being typed.
            model.saveAll(committingAbbreviations: true)
        }
    }

    private var canDelete: Bool {
        guard let group = model.selectedGroup else { return false }
        if case .snippet = model.selection { return !group.isReadOnly }
        return true
    }

    private var deleteHelp: String {
        if case .group = model.selection { return "Delete the selected group" }
        return "Delete the selected snippet"
    }

    private func deleteSelection() {
        switch model.selection {
        case .snippet(let groupID, let snippetID):
            if let group = model.group(groupID) { model.delete(snippetID, in: group) }
        case .group(let groupID):
            model.groupPendingDeletion = model.group(groupID)
        case nil:
            break
        }
    }
}

private struct DetailView: View {
    @Environment(LibraryModel.self) private var model

    var body: some View {
        switch model.selection {
        case .snippet(let groupID, let snippetID):
            if let group = model.group(groupID), let binding = model.binding(for: snippetID, in: group) {
                VStack(spacing: 0) {
                    GroupBanners(group: group)
                    SnippetEditorView(snippet: binding, group: group)
                }
                // Measured at narrow widths, wrapped text would report a huge minimum height and
                // stretch the whole window's layout. The editor fits at its real width.
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                .id(snippetID)
                .navigationTitle(binding.wrappedValue.displayName)
                .navigationSubtitle(group.name)
            } else {
                placeholder
            }
        case .group(let groupID):
            if let group = model.group(groupID) {
                GroupDetailView(group: group)
                    .id(groupID)
                    .navigationTitle(group.name)
            } else {
                placeholder
            }
        case nil:
            placeholder
        }
    }

    private var placeholder: some View {
        ContentUnavailableView(
            "No Snippet Selected",
            systemImage: "text.bubble",
            description: Text("Select a snippet to edit it, or click + to make a new one.")
        )
        .navigationTitle("EspansoUI")
    }
}

/// Read-only and conflict notices for a group, shown above its editor.
struct GroupBanners: View {
    @Environment(LibraryModel.self) private var model
    let group: GroupDocument

    var body: some View {
        if let error = group.loadError {
            banner {
                Text("This file couldn’t be read and is read-only: \(error)")
            }
        }
        if group.changedOnDisk {
            banner {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Another app changed “\(group.name)” while you were editing it. Changes here aren’t being saved until you choose a version.")
                    HStack {
                        Button("Keep My Version") { model.keepMyVersion(of: group) }
                        Button("Use Version on Disk") { model.useVersionOnDisk(of: group) }
                    }
                }
            }
        }
    }

    private func banner(@ViewBuilder _ content: () -> some View) -> some View {
        Label {
            content()
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
        }
        .font(.callout)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12))
    }
}

/// Shown when a group (file) is selected rather than a snippet.
private struct GroupDetailView: View {
    @Environment(LibraryModel.self) private var model
    let group: GroupDocument
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupBanners(group: group)
            VStack(alignment: .leading, spacing: 14) {
                FieldBox(title: "Group Name:") {
                    TextField("Group Name", text: $name)
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .focused($nameFocused)
                        .onSubmit(commitRename)
                }
                .disabled(group.relativePath.contains("/"))

                LabeledContent("File") {
                    Text(group.url.path(percentEncoded: false))
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                LabeledContent("Snippets") { Text(group.file.matches.count, format: .number) }
                if group.relativePath.hasPrefix("packages/") {
                    Text("This group was installed from the Espanso Hub. Changes may be lost when the package is updated.")
                        .font(.callout)
                }
                if group.url.lastPathComponent.hasPrefix("_") {
                    Text("Espanso doesn’t load files whose names start with “_” unless another file imports them.")
                        .font(.callout)
                }

                HStack {
                    Button("New Snippet") { model.newSnippet(in: group) }
                        .disabled(group.isReadOnly)
                    Button("Show in Finder") { model.revealInFinder(group) }
                    Spacer()
                    Button("Delete Group…", role: .destructive) { model.groupPendingDeletion = group }
                }
                Spacer()
            }
            .padding()
        }
        .onAppear { name = (group.url.lastPathComponent as NSString).deletingPathExtension }
        .onChange(of: group.relativePath) { name = (group.url.lastPathComponent as NSString).deletingPathExtension }
        .onChange(of: nameFocused) { if !nameFocused { commitRename() } }
    }

    private func commitRename() {
        model.rename(group, to: name)
        name = (group.url.lastPathComponent as NSString).deletingPathExtension
    }
}
