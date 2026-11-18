import AppKit
import EspansoKit
import SwiftUI

struct SettingsView: View {
    @Environment(LibraryModel.self) private var model
    @AppStorage(LibraryModel.directoryDefaultsKey) private var directoryPath = ""
    @AppStorage(LibraryModel.backupDefaultsKey) private var backUpBeforeSaving = true

    var body: some View {
        Form {
            Section {
                LabeledContent("Espanso folder") {
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(model.espansoDirectory.path(percentEncoded: false))
                            .textSelection(.enabled)
                            .truncationMode(.middle)
                            .lineLimit(2)
                        HStack {
                            Button("Use Default") { model.useDefaultEspansoFolder() }
                                .disabled(directoryPath.isEmpty)
                            Button("Choose…") { model.chooseEspansoFolder() }
                        }
                    }
                }
            } footer: {
                Text("The folder that holds Espanso’s “config” and “match” folders. Run `espanso path` in Terminal to find it.")
                    .font(.callout)
            }

            Section {
                Toggle("Back up files before changing or deleting them", isOn: $backUpBeforeSaving)
                Button("Show Backups in Finder") {
                    let url = MatchFileStore.defaultBackupDirectory
                    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(url)
                }
            } footer: {
                Text("Changes are saved automatically. Each launch keeps one copy of every file as it was before the app changed it, for the 5 most recent launches. Older copies are deleted automatically. To delete them all now, choose File > Delete All Backups.")
                    .font(.callout)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}
