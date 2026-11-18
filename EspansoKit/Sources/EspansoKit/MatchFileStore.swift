import Foundation

/// Reads and writes the YAML files in Espanso's `match` folder.
public enum MatchFileStore {
    /// `~/Library/Application Support/espanso`, Espanso's default config folder on macOS.
    public static var defaultEspansoDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/espanso", directoryHint: .isDirectory)
    }

    /// Where copies of files are kept before they are overwritten or deleted.
    public static var defaultBackupDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/EspansoUI/Backups", directoryHint: .isDirectory)
    }

    /// How many launches' worth of backup folders to keep.
    public static let backupLaunchesKept = 5

    public static func matchDirectory(in espansoDirectory: URL) -> URL {
        espansoDirectory.appending(path: "match", directoryHint: .isDirectory)
    }

    /// Every `.yml`/`.yaml` file under `matchDirectory`, including subfolders such as
    /// `packages/<name>/package.yml`, sorted by relative path.
    public static func matchFileURLs(in matchDirectory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: matchDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        let urls = enumerator.compactMap { $0 as? URL }.filter { url in
            ["yml", "yaml"].contains(url.pathExtension.lowercased())
                && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        return urls.sorted {
            relativePath(of: $0, in: matchDirectory)
                .localizedStandardCompare(relativePath(of: $1, in: matchDirectory)) == .orderedAscending
        }
    }

    public static func relativePath(of url: URL, in directory: URL) -> String {
        let base = directory.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : url.lastPathComponent
    }

    /// Reads the date from the file system every time. (`URL.resourceValues` caches values on
    /// the URL instance, which hides changes made by other apps.)
    public static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.modificationDate] as? Date
    }

    public static func load(_ url: URL) throws -> MatchFile {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return try MatchFile.parse(text)
    }

    /// Writes `file` to `url` atomically, after copying the current version to `backupDirectory`.
    /// - Returns: The new modification date.
    @discardableResult
    public static func save(_ file: MatchFile, to url: URL, backupDirectory: URL?, relativePath: String) throws -> Date? {
        let text = try file.verifiedYAMLText()
        if let backupDirectory {
            try backup(url, relativePath: relativePath, to: backupDirectory)
        }
        let isNew = !FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        if isNew {
            // Snippets can hold passwords and keys, so new files are readable only by the user.
            // Existing files keep their permissions: the atomic write preserves them.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path(percentEncoded: false))
        }
        return modificationDate(of: url)
    }

    /// Copies `url` into a timestamped folder inside `directory`, if it exists.
    public static func backup(_ url: URL, relativePath: String, to directory: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        let destination = directory
            .appending(path: sessionFolderName, directoryHint: .isDirectory)
            .appending(path: relativePath)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
            // The first backup of a launch session holds the oldest version; keep it.
            return
        }
        try FileManager.default.copyItem(at: url, to: destination)
        pruneBackups(in: directory)
    }

    /// One backup folder per app launch, so a file edited many times is backed up once.
    private static let sessionFolderName = sessionFolderFormatter.string(from: Date())

    private static let sessionFolderFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return formatter
    }()

    /// Deletes all but the newest `count` backup folders. Only folders named like a backup
    /// session (`yyyy-MM-dd_HH-mm-ss`) are touched. The app calls this at launch and after
    /// each new backup.
    public static func pruneBackups(in directory: URL, keeping count: Int = backupLaunchesKept) {
        guard let folders = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return }
        let sessions = folders.filter { sessionFolderFormatter.date(from: $0.lastPathComponent) != nil }
        let sorted = sessions.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for folder in sorted.dropFirst(count) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Deletes every backup session folder, including this launch's. Other folders are left alone.
    public static func deleteAllBackups(in directory: URL) {
        pruneBackups(in: directory, keeping: 0)
    }

    /// Turns a group name into a safe file name (without extension).
    public static func sanitizedFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
        let cleaned = name.unicodeScalars.map { invalid.contains($0) ? "-" : String($0) }.joined()
        return cleaned.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
    }
}
