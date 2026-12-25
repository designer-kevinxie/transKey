import Foundation

/// Portable JSON backup archive for user's personal Chinese input memory, glossary, and per-app profiles.
/// Never includes API keys or credentials.
public struct TransKeyBackupArchive: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var exportedAt: Date
    public var userMemory: UserMemorySnapshot
    public var glossary: [GlossaryEntry]
    public var appProfiles: [AppInputProfile]

    public init(
        version: Int = TransKeyBackupArchive.currentVersion,
        exportedAt: Date = Date(),
        userMemory: UserMemorySnapshot,
        glossary: [GlossaryEntry],
        appProfiles: [AppInputProfile]
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.userMemory = userMemory
        self.glossary = glossary
        self.appProfiles = appProfiles
    }
}

public struct BackupImportSummary: Equatable, Sendable {
    public let importedMemoryEntries: Int
    public let importedGlossaryEntries: Int
    public let importedAppProfiles: Int
}

/// Pure encoder/decoder and merge helper for portable TransKey user data backups.
public enum TransKeyBackupStore {
    public static func exportJSON(
        lexicon: PinyinLexicon,
        glossary: [GlossaryEntry],
        appProfiles: [String: AppInputProfile]
    ) throws -> Data {
        let snapshot = lexicon.exportMemorySnapshot()
        let archive = TransKeyBackupArchive(
            userMemory: snapshot,
            glossary: glossary,
            appProfiles: Array(appProfiles.values).sorted { $0.bundleIdentifier < $1.bundleIdentifier }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }

    public static func decodeJSON(_ data: Data) throws -> TransKeyBackupArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(TransKeyBackupArchive.self, from: data)
    }

    @MainActor
    public static func importArchive(
        _ archive: TransKeyBackupArchive,
        into lexicon: PinyinLexicon,
        settings: SettingsStore
    ) -> BackupImportSummary {
        let memImported = lexicon.mergeMemorySnapshot(archive.userMemory)

        // Merge glossary by sourceTerm (update or insert)
        var glossaryImported = 0
        var mergedGlossary = settings.glossary
        for entry in archive.glossary {
            if let idx = mergedGlossary.firstIndex(where: { $0.sourceTerm == entry.sourceTerm }) {
                mergedGlossary[idx] = entry
            } else {
                mergedGlossary.append(entry)
            }
            glossaryImported += 1
        }
        settings.glossary = mergedGlossary

        var profileImported = 0
        for profile in archive.appProfiles {
            settings.appProfiles[profile.bundleIdentifier] = profile
            profileImported += 1
        }

        return BackupImportSummary(
            importedMemoryEntries: memImported,
            importedGlossaryEntries: glossaryImported,
            importedAppProfiles: profileImported
        )
    }
}
