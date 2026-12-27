import Foundation

public enum ArenaPaths {
    public static var defaultPlayerLogURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Wizards Of The Coast/MTGA/Player.log")
    }

    public static var defaultMTGARawDownloadsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.wizards.mtga/Downloads/Raw")
    }

    public static var fallbackAppBundleRawURL: URL {
        URL(fileURLWithPath: "/Applications/MTGA.app/Contents/Resources/Data/Downloads/Raw")
    }

    public static var epicGamesRawURL: URL {
        URL(fileURLWithPath: "/Users/Shared/Epic Games/MagicTheGathering/MTGA.app/Contents/Resources/Data/Downloads/Raw")
    }

    public static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("ArenaPal", isDirectory: true)
    }

    public static var defaultDatabaseURL: URL {
        appSupportDirectory.appendingPathComponent("arenapal.sqlite")
    }

    public static var defaultLogArchiveDirectoryURL: URL {
        appSupportDirectory.appendingPathComponent("logs", isDirectory: true)
    }

    public static func discoverMTGACardDatabases() -> [URL] {
        let candidates = [defaultMTGARawDownloadsURL, fallbackAppBundleRawURL, epicGamesRawURL]
        var results: [URL] = []
        let fm = FileManager.default
        for dir in candidates {
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            let dbs = items.filter {
                let name = $0.lastPathComponent
                return (name.hasPrefix("Raw_CardDatabase_") || name.hasPrefix("Raw_cards_")) && name.hasSuffix(".mtga")
            }
            results.append(contentsOf: dbs)
        }
        return results.sorted { lhs, rhs in
            // Prefer Raw_CardDatabase_*.mtga SQLite over Raw_cards_*.mtga JSON, then newest first
            let lIsSQLite = lhs.lastPathComponent.hasPrefix("Raw_CardDatabase_")
            let rIsSQLite = rhs.lastPathComponent.hasPrefix("Raw_CardDatabase_")
            if lIsSQLite != rIsSQLite { return lIsSQLite }
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }
    }
}
