import Foundation
import SQLite3

public enum DatabaseError: Error, LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case backupFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "Failed to open SQLite database: \(msg)"
        case .prepareFailed(let msg): return "SQLite prepare error: \(msg)"
        case .stepFailed(let msg): return "SQLite execution error: \(msg)"
        case .backupFailed(let msg): return "SQLite backup error: \(msg)"
        }
    }
}

public struct DatabaseBackupSummary: Equatable, Sendable {
    public let backupsDirectoryURL: URL
    public let backupCount: Int
    public let totalSizeBytes: Int64
    public let latestBackupDate: Date?
    public let latestBackupURL: URL?

    public init(
        backupsDirectoryURL: URL,
        backupCount: Int,
        totalSizeBytes: Int64,
        latestBackupDate: Date?,
        latestBackupURL: URL?
    ) {
        self.backupsDirectoryURL = backupsDirectoryURL
        self.backupCount = backupCount
        self.totalSizeBytes = totalSizeBytes
        self.latestBackupDate = latestBackupDate
        self.latestBackupURL = latestBackupURL
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private final class SQLiteHandleBox: @unchecked Sendable {
    let pointer: OpaquePointer

    init(_ pointer: OpaquePointer) {
        self.pointer = pointer
    }

    deinit {
        sqlite3_close(pointer)
    }
}

public actor DatabaseManager {
    private let handleBox: SQLiteHandleBox
    private var db: OpaquePointer? { handleBox.pointer }
    public nonisolated let databasePath: String

    public init(databaseURL: URL? = ArenaPaths.defaultDatabaseURL) throws {
        if let url = databaseURL {
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.databasePath = url.path
        } else {
            self.databasePath = ":memory:"
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(databasePath, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let errMsg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            if let handle { sqlite3_close(handle) }
            throw DatabaseError.openFailed(errMsg)
        }
        self.handleBox = SQLiteHandleBox(handle)
        try Self.migrate(db: handle)
    }

    private static func migrate(db: OpaquePointer) throws {
        let statements = [
            "PRAGMA journal_mode = WAL;",
            "PRAGMA foreign_keys = ON;",
            """
            CREATE TABLE IF NOT EXISTS opponents (
                id TEXT PRIMARY KEY,
                display_name TEXT NOT NULL,
                notes TEXT NOT NULL DEFAULT '',
                tags_json TEXT NOT NULL DEFAULT '[]',
                first_seen_at REAL NOT NULL,
                last_seen_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS decks (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                format TEXT NOT NULL DEFAULT '',
                colors_json TEXT NOT NULL DEFAULT '[]',
                command_zone_json TEXT NOT NULL DEFAULT '[]',
                main_deck_json TEXT NOT NULL DEFAULT '[]',
                sideboard_json TEXT NOT NULL DEFAULT '[]',
                updated_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS matches (
                id TEXT PRIMARY KEY,
                event_id TEXT NOT NULL DEFAULT '',
                format TEXT NOT NULL DEFAULT 'Constructed',
                deck_id TEXT NOT NULL DEFAULT '',
                deck_name TEXT NOT NULL DEFAULT 'Unknown Deck',
                opponent_id TEXT NOT NULL DEFAULT '',
                opponent_name TEXT NOT NULL DEFAULT 'Opponent',
                player_seat_id INTEGER NOT NULL DEFAULT 1,
                on_play INTEGER,
                result TEXT NOT NULL DEFAULT 'incomplete',
                winning_team_id INTEGER,
                games_won INTEGER NOT NULL DEFAULT 0,
                games_lost INTEGER NOT NULL DEFAULT 0,
                turn_count INTEGER NOT NULL DEFAULT 0,
                duration_seconds REAL NOT NULL DEFAULT 0,
                started_at REAL NOT NULL,
                ended_at REAL,
                opponent_colors_json TEXT NOT NULL DEFAULT '[]',
                opponent_seen_cards_json TEXT NOT NULL DEFAULT '[]',
                turn_events_json TEXT NOT NULL DEFAULT '[]',
                notes TEXT NOT NULL DEFAULT ''
            );
            """,
            "CREATE INDEX IF NOT EXISTS idx_matches_started_at ON matches(started_at DESC);",
            "CREATE INDEX IF NOT EXISTS idx_matches_opponent_id ON matches(opponent_id);",
            "CREATE INDEX IF NOT EXISTS idx_matches_deck_id ON matches(deck_id);",
            """
            CREATE TABLE IF NOT EXISTS opponent_decks (
                id TEXT PRIMARY KEY,
                opponent_id TEXT NOT NULL,
                name TEXT NOT NULL,
                format TEXT NOT NULL DEFAULT '',
                colors_json TEXT NOT NULL DEFAULT '[]',
                commander_cards_json TEXT NOT NULL DEFAULT '[]',
                seen_cards_json TEXT NOT NULL DEFAULT '[]',
                notes TEXT NOT NULL DEFAULT '',
                first_seen_at REAL NOT NULL,
                last_seen_at REAL NOT NULL
            );
            """,
            "CREATE INDEX IF NOT EXISTS idx_opponent_decks_opponent_id ON opponent_decks(opponent_id);",
            """
            CREATE TABLE IF NOT EXISTS deck_versions (
                id TEXT PRIMARY KEY,
                deck_id TEXT NOT NULL,
                version_number INTEGER NOT NULL,
                name TEXT NOT NULL,
                format TEXT NOT NULL DEFAULT '',
                command_zone_json TEXT NOT NULL DEFAULT '[]',
                main_deck_json TEXT NOT NULL DEFAULT '[]',
                sideboard_json TEXT NOT NULL DEFAULT '[]',
                added_cards_json TEXT NOT NULL DEFAULT '[]',
                removed_cards_json TEXT NOT NULL DEFAULT '[]',
                created_at REAL NOT NULL
            );
            """,
            "CREATE INDEX IF NOT EXISTS idx_deck_versions_deck_id ON deck_versions(deck_id, version_number DESC);",
            """
            CREATE TABLE IF NOT EXISTS cards_cache (
                grp_id INTEGER PRIMARY KEY,
                name TEXT NOT NULL,
                mana_cost TEXT NOT NULL DEFAULT '',
                cmc REAL NOT NULL DEFAULT 0,
                colors_json TEXT NOT NULL DEFAULT '[]',
                type_line TEXT NOT NULL DEFAULT '',
                set_code TEXT NOT NULL DEFAULT '',
                rules_text TEXT NOT NULL DEFAULT '',
                image_url TEXT NOT NULL DEFAULT '',
                source TEXT NOT NULL DEFAULT 'unknown',
                updated_at REAL NOT NULL
            );
            """
        ]

        for sql in statements {
            try executeRaw(db: db, sql: sql)
        }

        try ensureColumnExists(db: db, table: "decks", column: "command_zone_json", definition: "TEXT NOT NULL DEFAULT '[]'")
        try ensureColumnExists(db: db, table: "matches", column: "opponent_deck_id", definition: "TEXT NOT NULL DEFAULT ''")
        try ensureColumnExists(db: db, table: "matches", column: "opponent_commander_cards_json", definition: "TEXT NOT NULL DEFAULT '[]'")
        try ensureColumnExists(db: db, table: "matches", column: "turn_events_json", definition: "TEXT NOT NULL DEFAULT '[]'")
        try ensureColumnExists(db: db, table: "opponent_decks", column: "commander_cards_json", definition: "TEXT NOT NULL DEFAULT '[]'")
        try ensureColumnExists(db: db, table: "cards_cache", column: "rules_text", definition: "TEXT NOT NULL DEFAULT ''")
        try ensureColumnExists(db: db, table: "cards_cache", column: "image_url", definition: "TEXT NOT NULL DEFAULT ''")

        // Remove orphaned placeholder deck rows from earlier parser runs
        let cleanupSQL = """
        DELETE FROM decks
        WHERE name IN ('', '?', 'Course Deck', 'Active Deck', 'Unknown Deck', 'Live Deck')
          AND id NOT IN (SELECT DISTINCT deck_id FROM matches WHERE deck_id != '');
        """
        try executeRaw(db: db, sql: cleanupSQL)

        // Clear any bogus cached card names written by earlier localization column mismatch
        let cleanupCardsSQL = """
        DELETE FROM cards_cache
        WHERE name IN ('', '0', '1') OR name LIKE 'Card #%';
        """
        try executeRaw(db: db, sql: cleanupCardsSQL)

        // Reclassify previously recorded Competitive Brawl matches from generic Brawl
        let competitiveBrawlSQL = """
        UPDATE matches
        SET format = 'Competitive Brawl'
        WHERE format = 'Brawl'
          AND (lower(event_id) LIKE '%ladder%'
               OR lower(event_id) LIKE '%competitive%'
               OR lower(event_id) LIKE '%comp%'
               OR lower(event_id) LIKE '%ranked%'
               OR lower(event_id) LIKE '%metagame%'
               OR lower(event_id) LIKE '%challenge%'
               OR lower(event_id) LIKE '%bo3%'
               OR lower(event_id) LIKE '%trad%');
        """
        try executeRaw(db: db, sql: competitiveBrawlSQL)

        // Treat incomplete matches as draws going forward
        let incompleteToDrawSQL = """
        UPDATE matches
        SET result = 'draw'
        WHERE result = 'incomplete';
        """
        try executeRaw(db: db, sql: incompleteToDrawSQL)
    }

    private static func executeRaw(db: OpaquePointer, sql: String) throws {
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errPtr)
        if rc != SQLITE_OK {
            let msg = errPtr.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errPtr)
            throw DatabaseError.stepFailed(msg)
        }
    }

    private static func ensureColumnExists(db: OpaquePointer, table: String, column: String, definition: String) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return
        }
        defer { sqlite3_finalize(stmt) }
        var found = false
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let ptr = sqlite3_column_text(stmt, 1),
               String(cString: ptr).caseInsensitiveCompare(column) == .orderedSame {
                found = true
                break
            }
        }
        if !found {
            try executeRaw(db: db, sql: "ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        guard let db else { throw DatabaseError.openFailed("Database closed") }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
            throw DatabaseError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        guard let stmt else {
            throw DatabaseError.prepareFailed("Statement was nil")
        }
        return stmt
    }

    private func lastErrorMessage() -> String {
        guard let db else { return "Database closed" }
        return String(cString: sqlite3_errmsg(db))
    }

    // MARK: - Opponents

    public func upsertOpponent(_ opponent: OpponentRecord) throws {
        let sql = """
        INSERT INTO opponents (id, display_name, notes, tags_json, first_seen_at, last_seen_at)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            display_name = excluded.display_name,
            last_seen_at = MAX(opponents.last_seen_at, excluded.last_seen_at),
            notes = CASE WHEN excluded.notes != '' THEN excluded.notes ELSE opponents.notes END,
            tags_json = CASE WHEN excluded.tags_json != '[]' THEN excluded.tags_json ELSE opponents.tags_json END;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: opponent.id)
        bindText(stmt, index: 2, value: opponent.displayName)
        bindText(stmt, index: 3, value: opponent.notes)
        bindText(stmt, index: 4, value: encodeJSON(opponent.tags, fallback: "[]"))
        sqlite3_bind_double(stmt, 5, opponent.firstSeenAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 6, opponent.lastSeenAt.timeIntervalSince1970)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(lastErrorMessage())
        }
    }

    public func ensureOpponentSeen(id: String, displayName: String, seenAt: Date = Date()) throws {
        guard !id.isEmpty else { return }
        let sql = """
        INSERT INTO opponents (id, display_name, notes, tags_json, first_seen_at, last_seen_at)
        VALUES (?, ?, '', '[]', ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            display_name = CASE WHEN excluded.display_name != '' THEN excluded.display_name ELSE opponents.display_name END,
            last_seen_at = MAX(opponents.last_seen_at, excluded.last_seen_at);
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id)
        bindText(stmt, index: 2, value: displayName)
        sqlite3_bind_double(stmt, 3, seenAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 4, seenAt.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(lastErrorMessage())
        }
    }

    public func updateOpponentNotes(id: String, notes: String, tags: [String]? = nil) throws {
        if let tags {
            let sql = "UPDATE opponents SET notes = ?, tags_json = ? WHERE id = ?;"
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: notes)
            bindText(stmt, index: 2, value: encodeJSON(tags, fallback: "[]"))
            bindText(stmt, index: 3, value: id)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.stepFailed(lastErrorMessage())
            }
        } else {
            let sql = "UPDATE opponents SET notes = ? WHERE id = ?;"
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: notes)
            bindText(stmt, index: 2, value: id)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.stepFailed(lastErrorMessage())
            }
        }
    }

    public func fetchOpponent(id: String) throws -> OpponentRecord? {
        let sql = "SELECT id, display_name, notes, tags_json, first_seen_at, last_seen_at FROM opponents WHERE id = ?;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return readOpponentRow(stmt)
    }

    public func fetchOpponentSummaries(search: String = "") throws -> [OpponentSummary] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let sql: String
        if trimmed.isEmpty {
            sql = "SELECT id, display_name, notes, tags_json, first_seen_at, last_seen_at FROM opponents ORDER BY last_seen_at DESC;"
        } else {
            sql = """
            SELECT id, display_name, notes, tags_json, first_seen_at, last_seen_at
            FROM opponents
            WHERE display_name LIKE ? OR notes LIKE ? OR tags_json LIKE ?
            ORDER BY last_seen_at DESC;
            """
        }
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        if !trimmed.isEmpty {
            let pattern = "%\(trimmed)%"
            bindText(stmt, index: 1, value: pattern)
            bindText(stmt, index: 2, value: pattern)
            bindText(stmt, index: 3, value: pattern)
        }

        var opponents: [OpponentRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            opponents.append(readOpponentRow(stmt))
        }

        let allMatches = try fetchMatches(limit: 5000)
        let allOppDecks = try fetchAllOpponentDecks()
        let matchesByOpp = Dictionary(grouping: allMatches, by: { $0.opponentId })
        let decksByOpp = Dictionary(grouping: allOppDecks, by: { $0.opponentId })
        return opponents.map { opp in
            summarizeOpponent(opp, matches: matchesByOpp[opp.id] ?? [], decks: decksByOpp[opp.id] ?? [])
        }
    }

    public func fetchOpponentSummary(id: String) throws -> OpponentSummary? {
        guard let opp = try fetchOpponent(id: id) else { return nil }
        let matches = try fetchMatches(opponentId: id, limit: 500)
        let decks = try fetchOpponentDecks(opponentId: id)
        return summarizeOpponent(opp, matches: matches, decks: decks)
    }

    private func summarizeOpponent(_ opp: OpponentRecord, matches: [MatchRecord], decks: [OpponentDeckRecord]) -> OpponentSummary {
        var wins = 0, losses = 0, draws = 0
        var playWins = 0, playLosses = 0, drawWins = 0, drawLosses = 0
        for match in matches {
            switch match.result {
            case .win:
                wins += 1
                if let onPlay = match.onPlay {
                    if onPlay { playWins += 1 } else { drawWins += 1 }
                }
            case .loss:
                losses += 1
                if let onPlay = match.onPlay {
                    if onPlay { playLosses += 1 } else { drawLosses += 1 }
                }
            case .draw:
                draws += 1
            case .incomplete:
                break
            }
        }

        let matchesByDeck = Dictionary(grouping: matches, by: { $0.opponentDeckId })
        let deckSummaries: [OpponentDeckSummary] = decks.map { deck in
            let deckMatches = matchesByDeck[deck.id] ?? []
            var dWins = 0, dLosses = 0, dDraws = 0
            var dPlayW = 0, dPlayL = 0, dDrawW = 0, dDrawL = 0
            for m in deckMatches {
                switch m.result {
                case .win:
                    dWins += 1
                    if let onPlay = m.onPlay {
                        if onPlay { dPlayW += 1 } else { dDrawW += 1 }
                    }
                case .loss:
                    dLosses += 1
                    if let onPlay = m.onPlay {
                        if onPlay { dPlayL += 1 } else { dDrawL += 1 }
                    }
                case .draw:
                    dDraws += 1
                case .incomplete:
                    break
                }
            }
            return OpponentDeckSummary(
                deck: deck,
                wins: dWins,
                losses: dLosses,
                draws: dDraws,
                playWins: dPlayW,
                playLosses: dPlayL,
                drawWins: dDrawW,
                drawLosses: dDrawL,
                totalMatches: deckMatches.count
            )
        }.sorted { lhs, rhs in
            if lhs.deck.lastSeenAt != rhs.deck.lastSeenAt {
                return lhs.deck.lastSeenAt > rhs.deck.lastSeenAt
            }
            return lhs.totalMatches > rhs.totalMatches
        }

        let latest = matches.first
        return OpponentSummary(
            opponent: opp,
            wins: wins,
            losses: losses,
            draws: draws,
            playWins: playWins,
            playLosses: playLosses,
            drawWins: drawWins,
            drawLosses: drawLosses,
            totalMatches: matches.count,
            recentColors: latest?.opponentColors ?? [],
            lastFormat: latest?.format,
            decks: deckSummaries
        )
    }

    // MARK: - Opponent Decks

    public func fetchOpponentDecks(opponentId: String) throws -> [OpponentDeckRecord] {
        let sql = """
        SELECT id, opponent_id, name, format, colors_json, commander_cards_json, seen_cards_json, notes, first_seen_at, last_seen_at
        FROM opponent_decks
        WHERE opponent_id = ?
        ORDER BY last_seen_at DESC;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: opponentId)
        var results: [OpponentDeckRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            results.append(readOpponentDeckRow(stmt))
        }
        return results
    }

    private func fetchAllOpponentDecks() throws -> [OpponentDeckRecord] {
        let sql = """
        SELECT id, opponent_id, name, format, colors_json, commander_cards_json, seen_cards_json, notes, first_seen_at, last_seen_at
        FROM opponent_decks
        ORDER BY last_seen_at DESC;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        var results: [OpponentDeckRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            results.append(readOpponentDeckRow(stmt))
        }
        return results
    }

    public func upsertOpponentDeck(_ deck: OpponentDeckRecord) throws {
        let sql = """
        INSERT INTO opponent_decks (id, opponent_id, name, format, colors_json, commander_cards_json, seen_cards_json, notes, first_seen_at, last_seen_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            name = CASE WHEN excluded.name != '' THEN excluded.name ELSE opponent_decks.name END,
            format = CASE WHEN excluded.format != '' THEN excluded.format ELSE opponent_decks.format END,
            colors_json = CASE WHEN excluded.colors_json != '[]' THEN excluded.colors_json ELSE opponent_decks.colors_json END,
            commander_cards_json = CASE WHEN excluded.commander_cards_json != '[]' THEN excluded.commander_cards_json ELSE opponent_decks.commander_cards_json END,
            seen_cards_json = CASE WHEN excluded.seen_cards_json != '[]' THEN excluded.seen_cards_json ELSE opponent_decks.seen_cards_json END,
            notes = CASE WHEN excluded.notes != '' THEN excluded.notes ELSE opponent_decks.notes END,
            first_seen_at = MIN(opponent_decks.first_seen_at, excluded.first_seen_at),
            last_seen_at = MAX(opponent_decks.last_seen_at, excluded.last_seen_at);
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: deck.id)
        bindText(stmt, index: 2, value: deck.opponentId)
        bindText(stmt, index: 3, value: deck.name)
        bindText(stmt, index: 4, value: deck.format)
        bindText(stmt, index: 5, value: encodeJSON(deck.colors, fallback: "[]"))
        bindText(stmt, index: 6, value: encodeJSON(deck.commanderCardIds, fallback: "[]"))
        bindText(stmt, index: 7, value: encodeJSON(deck.seenCardIds, fallback: "[]"))
        bindText(stmt, index: 8, value: deck.notes)
        sqlite3_bind_double(stmt, 9, deck.firstSeenAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 10, deck.lastSeenAt.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(lastErrorMessage())
        }
    }

    public func updateOpponentDeck(id: String, name: String, notes: String) throws {
        let sql = "UPDATE opponent_decks SET name = ?, notes = ? WHERE id = ?;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: name)
        bindText(stmt, index: 2, value: notes)
        bindText(stmt, index: 3, value: id)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(lastErrorMessage())
        }
    }

    public func assignMatch(_ matchId: String, toOpponentDeckId deckId: String) throws {
        let sql = "UPDATE matches SET opponent_deck_id = ? WHERE id = ?;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: deckId)
        bindText(stmt, index: 2, value: matchId)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(lastErrorMessage())
        }
    }

    public func backfillOpponentDecksIfNeeded() throws {
        let matches = try fetchMatches(limit: 5000).filter { !$0.opponentId.isEmpty && $0.opponentDeckId.isEmpty }
        // Process oldest first so firstSeenAt and deck creation order are chronological
        for match in matches.reversed() {
            let deckId = try resolveAndUpsertOpponentDeck(for: match)
            if !deckId.isEmpty {
                try assignMatch(match.id, toOpponentDeckId: deckId)
            }
        }
    }

    private func resolveAndUpsertOpponentDeck(for match: MatchRecord) throws -> String {
        guard !match.opponentId.isEmpty else { return "" }
        let existingDecks = try fetchOpponentDecks(opponentId: match.opponentId)

        if !match.opponentDeckId.isEmpty,
           var matched = existingDecks.first(where: { $0.id == match.opponentDeckId }) {
            mergeMatch(match, into: &matched)
            try upsertOpponentDeck(matched)
            return matched.id
        }

        let matchCommanders = Set(match.opponentCommanderCardIds)
        let matchCards = Set(match.opponentSeenCardIds)
        let matchColors = Set(match.opponentColors)
        var bestDeck: OpponentDeckRecord?
        var bestScore = 0.0

        for candidate in existingDecks {
            if !match.format.isEmpty && !candidate.format.isEmpty && candidate.format != match.format {
                continue
            }

            let candCommanders = Set(candidate.commanderCardIds)
            if !matchCommanders.isEmpty && !candCommanders.isEmpty {
                if matchCommanders.intersection(candCommanders).isEmpty {
                    // Different commanders -> different decks
                    continue
                }
                let score = 100.0 + Double(matchCommanders.intersection(candCommanders).count)
                if score > bestScore {
                    bestScore = score
                    bestDeck = candidate
                }
                continue
            }

            let candColors = Set(candidate.colors)
            // If both have colors and they are completely disjoint, treat as different decks
            if !matchColors.isEmpty && !candColors.isEmpty && matchColors.intersection(candColors).isEmpty {
                continue
            }

            let candCards = Set(candidate.seenCardIds)
            let sharedCount = matchCards.intersection(candCards).count
            let minCount = min(matchCards.count, candCards.count)
            let overlapRatio = minCount > 0 ? Double(sharedCount) / Double(minCount) : 0.0

            if sharedCount >= 2 || (minCount > 0 && overlapRatio >= 0.4) {
                let score = Double(sharedCount) + overlapRatio
                if score > bestScore {
                    bestScore = score
                    bestDeck = candidate
                }
            } else if matchCards.isEmpty && candCards.isEmpty && !matchColors.isEmpty && matchColors == candColors {
                bestDeck = candidate
                bestScore = 0.5
            }
        }

        if var matched = bestDeck {
            mergeMatch(match, into: &matched)
            try upsertOpponentDeck(matched)
            return matched.id
        }

        let commanderName = resolveCommanderDeckName(commanderCardIds: match.opponentCommanderCardIds)
        let deckName = commanderName ?? Self.defaultOpponentDeckName(colors: match.opponentColors, format: match.format)

        let newDeck = OpponentDeckRecord(
            id: "oppdeck-\(UUID().uuidString)",
            opponentId: match.opponentId,
            name: deckName,
            format: match.format,
            colors: match.opponentColors,
            commanderCardIds: match.opponentCommanderCardIds,
            seenCardIds: Array(Set(match.opponentSeenCardIds)).sorted(),
            notes: "",
            firstSeenAt: match.startedAt,
            lastSeenAt: match.endedAt ?? match.startedAt
        )
        try upsertOpponentDeck(newDeck)
        return newDeck.id
    }

    private func resolveCommanderDeckName(commanderCardIds: [Int]) -> String? {
        let names = commanderCardIds.compactMap { grpId -> String? in
            guard let card = try? fetchCard(grpId: grpId),
                  !card.name.isEmpty,
                  !card.name.hasPrefix("Card #") else { return nil }
            return card.name
        }
        guard !names.isEmpty else { return nil }
        return names.joined(separator: " & ")
    }

    private func mergeMatch(_ match: MatchRecord, into deck: inout OpponentDeckRecord) {
        var combinedColors = deck.colors
        for c in match.opponentColors where !combinedColors.contains(c) {
            combinedColors.append(c)
        }
        deck.colors = combinedColors
        for cmdId in match.opponentCommanderCardIds where !deck.commanderCardIds.contains(cmdId) {
            deck.commanderCardIds.append(cmdId)
        }
        // If deck still has an auto-generated color/format name and we now know its commander, name it after the commander
        if !deck.commanderCardIds.isEmpty,
           let commanderName = resolveCommanderDeckName(commanderCardIds: deck.commanderCardIds),
           deck.name == Self.defaultOpponentDeckName(colors: deck.colors, format: deck.format) || deck.name.hasPrefix("Unknown") {
            deck.name = commanderName
        }
        deck.seenCardIds = Array(Set(deck.seenCardIds).union(match.opponentSeenCardIds)).sorted()
        let matchTime = match.endedAt ?? match.startedAt
        if match.startedAt < deck.firstSeenAt { deck.firstSeenAt = match.startedAt }
        if matchTime > deck.lastSeenAt { deck.lastSeenAt = matchTime }
        if deck.format.isEmpty { deck.format = match.format }
    }

    private func readOpponentDeckRow(_ stmt: OpaquePointer) -> OpponentDeckRecord {
        OpponentDeckRecord(
            id: columnText(stmt, 0),
            opponentId: columnText(stmt, 1),
            name: columnText(stmt, 2),
            format: columnText(stmt, 3),
            colors: decodeJSON(columnText(stmt, 4), fallback: []),
            commanderCardIds: decodeJSON(columnText(stmt, 5), fallback: []),
            seenCardIds: decodeJSON(columnText(stmt, 6), fallback: []),
            notes: columnText(stmt, 7),
            firstSeenAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8)),
            lastSeenAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))
        )
    }

    public static func defaultOpponentDeckName(colors: [ManaColor], format: String) -> String {
        let ordered: [ManaColor] = [.white, .blue, .black, .red, .green]
        let key = ordered.filter { colors.contains($0) }.map(\.rawValue).joined()
        let colorLabel: String
        switch key {
        case "W": colorLabel = "Mono-White"
        case "U": colorLabel = "Mono-Blue"
        case "B": colorLabel = "Mono-Black"
        case "R": colorLabel = "Mono-Red"
        case "G": colorLabel = "Mono-Green"
        case "WU": colorLabel = "Azorius"
        case "UB": colorLabel = "Dimir"
        case "BR": colorLabel = "Rakdos"
        case "RG": colorLabel = "Gruul"
        case "WG": colorLabel = "Selesnya"
        case "WB": colorLabel = "Orzhov"
        case "UR": colorLabel = "Izzet"
        case "BG": colorLabel = "Golgari"
        case "WR": colorLabel = "Boros"
        case "UG": colorLabel = "Simic"
        case "WUB": colorLabel = "Esper"
        case "UBR": colorLabel = "Grixis"
        case "BRG": colorLabel = "Jund"
        case "WRG": colorLabel = "Naya"
        case "WUG": colorLabel = "Bant"
        case "WBG": colorLabel = "Abzan"
        case "WUR": colorLabel = "Jeskai"
        case "UBG": colorLabel = "Sultai"
        case "WBR": colorLabel = "Mardu"
        case "URG": colorLabel = "Temur"
        case "WUBRG": colorLabel = "Five-Color"
        default:
            colorLabel = key.isEmpty ? "Unknown" : key
        }
        return format.isEmpty ? "\(colorLabel) Deck" : "\(colorLabel) (\(format))"
    }

    private func readOpponentRow(_ stmt: OpaquePointer) -> OpponentRecord {
        let id = columnText(stmt, 0)
        let name = columnText(stmt, 1)
        let notes = columnText(stmt, 2)
        let tagsJSON = columnText(stmt, 3)
        let firstSeen = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
        let lastSeen = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
        let tags: [String] = decodeJSON(tagsJSON, fallback: [])
        return OpponentRecord(
            id: id,
            displayName: name,
            notes: notes,
            tags: tags,
            firstSeenAt: firstSeen,
            lastSeenAt: lastSeen
        )
    }

    // MARK: - Decks

    private static let placeholderDeckNamesSQL = "('', '?', 'Course Deck', 'Active Deck', 'Unknown Deck', 'Live Deck')"

    public func upsertDeck(_ deck: DeckRecord) throws {
        let isRealName = !MTGALogParser.isPlaceholderDeckName(deck.name)
        let sql = """
        INSERT INTO decks (id, name, format, colors_json, command_zone_json, main_deck_json, sideboard_json, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            name = CASE
                WHEN excluded.name NOT IN \(Self.placeholderDeckNamesSQL) THEN excluded.name
                WHEN decks.name IN \(Self.placeholderDeckNamesSQL) THEN excluded.name
                ELSE decks.name
            END,
            format = CASE WHEN excluded.format != '' THEN excluded.format ELSE decks.format END,
            colors_json = CASE WHEN excluded.colors_json != '[]' THEN excluded.colors_json ELSE decks.colors_json END,
            command_zone_json = CASE WHEN excluded.command_zone_json != '[]' THEN excluded.command_zone_json ELSE decks.command_zone_json END,
            main_deck_json = CASE WHEN excluded.main_deck_json != '[]' THEN excluded.main_deck_json ELSE decks.main_deck_json END,
            sideboard_json = CASE WHEN excluded.sideboard_json != '[]' THEN excluded.sideboard_json ELSE decks.sideboard_json END,
            updated_at = excluded.updated_at;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: deck.id)
        bindText(stmt, index: 2, value: deck.name)
        bindText(stmt, index: 3, value: deck.format)
        bindText(stmt, index: 4, value: encodeJSON(deck.colors, fallback: "[]"))
        bindText(stmt, index: 5, value: encodeJSON(deck.commandZone, fallback: "[]"))
        bindText(stmt, index: 6, value: encodeJSON(deck.mainDeck, fallback: "[]"))
        bindText(stmt, index: 7, value: encodeJSON(deck.sideboard, fallback: "[]"))
        sqlite3_bind_double(stmt, 8, deck.updatedAt.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(lastErrorMessage())
        }

        if isRealName && !deck.id.isEmpty {
            let backfillSQL = """
            UPDATE matches
            SET deck_name = ?
            WHERE deck_id = ? AND deck_name IN \(Self.placeholderDeckNamesSQL);
            """
            let backfillStmt = try prepare(backfillSQL)
            defer { sqlite3_finalize(backfillStmt) }
            bindText(backfillStmt, index: 1, value: deck.name)
            bindText(backfillStmt, index: 2, value: deck.id)
            guard sqlite3_step(backfillStmt) == SQLITE_DONE else {
                throw DatabaseError.stepFailed(lastErrorMessage())
            }
        }

        if !deck.commandZone.isEmpty || !deck.mainDeck.isEmpty || !deck.sideboard.isEmpty {
            try recordDeckVersionIfChanged(deck)
        }
    }

    public func backfillInitialDeckVersionsIfNeeded() throws {
        let decks = try fetchDecks()
        for deck in decks where !MTGALogParser.isPlaceholderDeckName(deck.name) {
            if !deck.commandZone.isEmpty || !deck.mainDeck.isEmpty || !deck.sideboard.isEmpty {
                let existing = try fetchDeckVersions(deckId: deck.id)
                if existing.isEmpty {
                    try recordDeckVersionIfChanged(deck)
                }
            }
        }
    }

    private func recordDeckVersionIfChanged(_ deck: DeckRecord) throws {
        let normalizedCmd = Self.normalizeCounts(deck.commandZone)
        let normalizedMain = Self.normalizeCounts(deck.mainDeck)
        let normalizedSide = Self.normalizeCounts(deck.sideboard)

        let existing = try fetchDeckVersions(deckId: deck.id)
        if let latest = existing.first {
            let latestCmd = Self.normalizeCounts(latest.commandZone)
            let latestMain = Self.normalizeCounts(latest.mainDeck)
            let latestSide = Self.normalizeCounts(latest.sideboard)

            if latestCmd == normalizedCmd && latestMain == normalizedMain && latestSide == normalizedSide {
                return
            }

            let cmdDiff = Self.diffSection(from: latestCmd, to: normalizedCmd, section: .commander)
            let mainDiff = Self.diffSection(from: latestMain, to: normalizedMain, section: .main)
            let sideDiff = Self.diffSection(from: latestSide, to: normalizedSide, section: .sideboard)

            let added = cmdDiff.added + mainDiff.added + sideDiff.added
            let removed = cmdDiff.removed + mainDiff.removed + sideDiff.removed

            let resolvedName = (try? fetchDeckName(id: deck.id)) ?? deck.name
            let version = DeckVersionRecord(
                id: "deckver-\(UUID().uuidString)",
                deckId: deck.id,
                versionNumber: latest.versionNumber + 1,
                name: resolvedName,
                format: deck.format,
                commandZone: normalizedCmd,
                mainDeck: normalizedMain,
                sideboard: normalizedSide,
                addedCards: added,
                removedCards: removed,
                createdAt: deck.updatedAt
            )
            try insertDeckVersion(version)
        } else {
            let resolvedName = (try? fetchDeckName(id: deck.id)) ?? deck.name
            let version = DeckVersionRecord(
                id: "deckver-\(UUID().uuidString)",
                deckId: deck.id,
                versionNumber: 1,
                name: resolvedName,
                format: deck.format,
                commandZone: normalizedCmd,
                mainDeck: normalizedMain,
                sideboard: normalizedSide,
                addedCards: [],
                removedCards: [],
                createdAt: deck.updatedAt
            )
            try insertDeckVersion(version)
        }
    }

    private func insertDeckVersion(_ version: DeckVersionRecord) throws {
        let sql = """
        INSERT INTO deck_versions (
            id, deck_id, version_number, name, format,
            command_zone_json, main_deck_json, sideboard_json,
            added_cards_json, removed_cards_json, created_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: version.id)
        bindText(stmt, index: 2, value: version.deckId)
        sqlite3_bind_int(stmt, 3, Int32(version.versionNumber))
        bindText(stmt, index: 4, value: version.name)
        bindText(stmt, index: 5, value: version.format)
        bindText(stmt, index: 6, value: encodeJSON(version.commandZone, fallback: "[]"))
        bindText(stmt, index: 7, value: encodeJSON(version.mainDeck, fallback: "[]"))
        bindText(stmt, index: 8, value: encodeJSON(version.sideboard, fallback: "[]"))
        bindText(stmt, index: 9, value: encodeJSON(version.addedCards, fallback: "[]"))
        bindText(stmt, index: 10, value: encodeJSON(version.removedCards, fallback: "[]"))
        sqlite3_bind_double(stmt, 11, version.createdAt.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(lastErrorMessage())
        }
    }

    public func fetchDeckVersions(deckId: String) throws -> [DeckVersionRecord] {
        let sql = """
        SELECT id, deck_id, version_number, name, format,
               command_zone_json, main_deck_json, sideboard_json,
               added_cards_json, removed_cards_json, created_at
        FROM deck_versions
        WHERE deck_id = ?
        ORDER BY version_number DESC;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: deckId)
        var results: [DeckVersionRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            results.append(readDeckVersionRow(stmt))
        }
        return results
    }

    public func fetchAllDeckVersions() throws -> [String: [DeckVersionRecord]] {
        let sql = """
        SELECT id, deck_id, version_number, name, format,
               command_zone_json, main_deck_json, sideboard_json,
               added_cards_json, removed_cards_json, created_at
        FROM deck_versions
        ORDER BY version_number DESC;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        var all: [DeckVersionRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            all.append(readDeckVersionRow(stmt))
        }
        return Dictionary(grouping: all, by: { $0.deckId })
    }

    private func readDeckVersionRow(_ stmt: OpaquePointer) -> DeckVersionRecord {
        DeckVersionRecord(
            id: columnText(stmt, 0),
            deckId: columnText(stmt, 1),
            versionNumber: Int(sqlite3_column_int(stmt, 2)),
            name: columnText(stmt, 3),
            format: columnText(stmt, 4),
            commandZone: decodeJSON(columnText(stmt, 5), fallback: []),
            mainDeck: decodeJSON(columnText(stmt, 6), fallback: []),
            sideboard: decodeJSON(columnText(stmt, 7), fallback: []),
            addedCards: decodeJSON(columnText(stmt, 8), fallback: []),
            removedCards: decodeJSON(columnText(stmt, 9), fallback: []),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10))
        )
    }

    private static func normalizeCounts(_ items: [CardCount]) -> [CardCount] {
        var map: [Int: Int] = [:]
        for item in items where item.grpId > 0 && item.quantity > 0 {
            map[item.grpId, default: 0] += item.quantity
        }
        return map.map { CardCount(grpId: $0.key, quantity: $0.value) }.sorted { $0.grpId < $1.grpId }
    }

    private static func diffSection(
        from old: [CardCount],
        to new: [CardCount],
        section: DeckSection
    ) -> (added: [CardDiffEntry], removed: [CardDiffEntry]) {
        let oldMap = Dictionary(uniqueKeysWithValues: old.map { ($0.grpId, $0.quantity) })
        let newMap = Dictionary(uniqueKeysWithValues: new.map { ($0.grpId, $0.quantity) })
        let allIds = Set(oldMap.keys).union(newMap.keys).sorted()

        var added: [CardDiffEntry] = []
        var removed: [CardDiffEntry] = []
        for grpId in allIds {
            let oldQty = oldMap[grpId] ?? 0
            let newQty = newMap[grpId] ?? 0
            if newQty > oldQty {
                added.append(CardDiffEntry(section: section, grpId: grpId, quantity: newQty - oldQty))
            } else if oldQty > newQty {
                removed.append(CardDiffEntry(section: section, grpId: grpId, quantity: oldQty - newQty))
            }
        }
        return (added, removed)
    }

    public func fetchDeckName(id: String) throws -> String? {
        guard !id.isEmpty else { return nil }
        let sql = "SELECT name FROM decks WHERE id = ?;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let name = columnText(stmt, 0)
        return MTGALogParser.isPlaceholderDeckName(name) ? nil : name
    }

    public func fetchDecks() throws -> [DeckRecord] {
        let sql = "SELECT id, name, format, colors_json, command_zone_json, main_deck_json, sideboard_json, updated_at FROM decks ORDER BY updated_at DESC;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        var decks: [DeckRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = columnText(stmt, 0)
            let name = columnText(stmt, 1)
            let format = columnText(stmt, 2)
            let colors: [ManaColor] = decodeJSON(columnText(stmt, 3), fallback: [])
            let commandZone: [CardCount] = decodeJSON(columnText(stmt, 4), fallback: [])
            let mainDeck: [CardCount] = decodeJSON(columnText(stmt, 5), fallback: [])
            let sideboard: [CardCount] = decodeJSON(columnText(stmt, 6), fallback: [])
            let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
            decks.append(DeckRecord(
                id: id,
                name: name,
                format: format,
                colors: colors,
                commandZone: commandZone,
                mainDeck: mainDeck,
                sideboard: sideboard,
                updatedAt: updatedAt
            ))
        }
        return decks
    }

    // MARK: - Matches

    public func upsertMatch(_ match: MatchRecord) throws {
        if !match.opponentId.isEmpty {
            try ensureOpponentSeen(
                id: match.opponentId,
                displayName: match.opponentName,
                seenAt: match.endedAt ?? match.startedAt
            )
        }

        var resolvedDeckName = match.deckName
        if MTGALogParser.isPlaceholderDeckName(resolvedDeckName),
           let storedName = try fetchDeckName(id: match.deckId) {
            resolvedDeckName = storedName
        }

        let resolvedOpponentDeckId: String
        if !match.opponentId.isEmpty {
            resolvedOpponentDeckId = try resolveAndUpsertOpponentDeck(for: match)
        } else {
            resolvedOpponentDeckId = match.opponentDeckId
        }

        let sql = """
        INSERT INTO matches (
            id, event_id, format, deck_id, deck_name, opponent_id, opponent_name, opponent_deck_id,
            player_seat_id, on_play, result, winning_team_id, games_won, games_lost,
            turn_count, duration_seconds, started_at, ended_at,
            opponent_colors_json, opponent_commander_cards_json, opponent_seen_cards_json, turn_events_json, notes
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            event_id = excluded.event_id,
            format = excluded.format,
            deck_id = CASE WHEN excluded.deck_id != '' THEN excluded.deck_id ELSE matches.deck_id END,
            deck_name = CASE
                WHEN excluded.deck_name NOT IN \(Self.placeholderDeckNamesSQL) THEN excluded.deck_name
                WHEN matches.deck_name IN \(Self.placeholderDeckNamesSQL) THEN excluded.deck_name
                ELSE matches.deck_name
            END,
            opponent_id = excluded.opponent_id,
            opponent_name = excluded.opponent_name,
            opponent_deck_id = CASE WHEN excluded.opponent_deck_id != '' THEN excluded.opponent_deck_id ELSE matches.opponent_deck_id END,
            player_seat_id = excluded.player_seat_id,
            on_play = excluded.on_play,
            result = excluded.result,
            winning_team_id = excluded.winning_team_id,
            games_won = excluded.games_won,
            games_lost = excluded.games_lost,
            turn_count = excluded.turn_count,
            duration_seconds = CASE WHEN excluded.duration_seconds > 0 THEN excluded.duration_seconds ELSE matches.duration_seconds END,
            started_at = matches.started_at,
            ended_at = COALESCE(matches.ended_at, excluded.ended_at),
            opponent_colors_json = excluded.opponent_colors_json,
            opponent_commander_cards_json = CASE WHEN excluded.opponent_commander_cards_json != '[]' THEN excluded.opponent_commander_cards_json ELSE matches.opponent_commander_cards_json END,
            opponent_seen_cards_json = excluded.opponent_seen_cards_json,
            turn_events_json = CASE WHEN excluded.turn_events_json != '[]' THEN excluded.turn_events_json ELSE matches.turn_events_json END,
            notes = CASE WHEN excluded.notes != '' THEN excluded.notes ELSE matches.notes END;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: match.id)
        bindText(stmt, index: 2, value: match.eventId)
        bindText(stmt, index: 3, value: match.format)
        bindText(stmt, index: 4, value: match.deckId)
        bindText(stmt, index: 5, value: resolvedDeckName)
        bindText(stmt, index: 6, value: match.opponentId)
        bindText(stmt, index: 7, value: match.opponentName)
        bindText(stmt, index: 8, value: resolvedOpponentDeckId)
        sqlite3_bind_int(stmt, 9, Int32(match.playerSeatId))
        if let onPlay = match.onPlay {
            sqlite3_bind_int(stmt, 10, onPlay ? 1 : 0)
        } else {
            sqlite3_bind_null(stmt, 10)
        }
        bindText(stmt, index: 11, value: match.result.rawValue)
        if let winningTeam = match.winningTeamId {
            sqlite3_bind_int(stmt, 12, Int32(winningTeam))
        } else {
            sqlite3_bind_null(stmt, 12)
        }
        sqlite3_bind_int(stmt, 13, Int32(match.gamesWon))
        sqlite3_bind_int(stmt, 14, Int32(match.gamesLost))
        sqlite3_bind_int(stmt, 15, Int32(match.turnCount))
        sqlite3_bind_double(stmt, 16, match.durationSeconds)
        sqlite3_bind_double(stmt, 17, match.startedAt.timeIntervalSince1970)
        if let endedAt = match.endedAt {
            sqlite3_bind_double(stmt, 18, endedAt.timeIntervalSince1970)
        } else {
            sqlite3_bind_null(stmt, 18)
        }
        bindText(stmt, index: 19, value: encodeJSON(match.opponentColors, fallback: "[]"))
        bindText(stmt, index: 20, value: encodeJSON(match.opponentCommanderCardIds, fallback: "[]"))
        bindText(stmt, index: 21, value: encodeJSON(match.opponentSeenCardIds, fallback: "[]"))
        bindText(stmt, index: 22, value: encodeJSON(match.turnEvents, fallback: "[]"))
        bindText(stmt, index: 23, value: match.notes)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(lastErrorMessage())
        }
    }

    public func updateMatchNotes(id: String, notes: String) throws {
        let sql = "UPDATE matches SET notes = ? WHERE id = ?;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: notes)
        bindText(stmt, index: 2, value: id)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(lastErrorMessage())
        }
    }

    public func deleteMatch(id: String) throws {
        let sql = "DELETE FROM matches WHERE id = ?;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(lastErrorMessage())
        }
    }

    public func fetchMatches(
        search: String = "",
        format: String? = nil,
        deckId: String? = nil,
        opponentId: String? = nil,
        limit: Int = 500
    ) throws -> [MatchRecord] {
        var clauses: [String] = []
        var bindings: [String] = []

        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            clauses.append("(deck_name LIKE ? OR opponent_name LIKE ? OR format LIKE ? OR event_id LIKE ? OR notes LIKE ?)")
            let pat = "%\(trimmed)%"
            bindings.append(contentsOf: [pat, pat, pat, pat, pat])
        }
        if let format, !format.isEmpty, format != "All" {
            clauses.append("format = ?")
            bindings.append(format)
        }
        if let deckId, !deckId.isEmpty {
            clauses.append("deck_id = ?")
            bindings.append(deckId)
        }
        if let opponentId, !opponentId.isEmpty {
            clauses.append("opponent_id = ?")
            bindings.append(opponentId)
        }

        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let sql = """
        SELECT id, event_id, format, deck_id, deck_name, opponent_id, opponent_name, opponent_deck_id,
               player_seat_id, on_play, result, winning_team_id, games_won, games_lost,
               turn_count, duration_seconds, started_at, ended_at,
               opponent_colors_json, opponent_commander_cards_json, opponent_seen_cards_json, turn_events_json, notes
        FROM matches
        \(whereSQL)
        ORDER BY started_at DESC
        LIMIT ?;
        """

        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        for (idx, val) in bindings.enumerated() {
            bindText(stmt, index: Int32(idx + 1), value: val)
        }
        sqlite3_bind_int(stmt, Int32(bindings.count + 1), Int32(limit))

        var rows: [MatchRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append(readMatchRow(stmt))
        }
        return rows
    }

    private func readMatchRow(_ stmt: OpaquePointer) -> MatchRecord {
        let id = columnText(stmt, 0)
        let eventId = columnText(stmt, 1)
        let format = columnText(stmt, 2)
        let deckId = columnText(stmt, 3)
        let deckName = columnText(stmt, 4)
        let opponentId = columnText(stmt, 5)
        let opponentName = columnText(stmt, 6)
        let opponentDeckId = columnText(stmt, 7)
        let seatId = Int(sqlite3_column_int(stmt, 8))
        let onPlay: Bool? = sqlite3_column_type(stmt, 9) == SQLITE_NULL ? nil : (sqlite3_column_int(stmt, 9) != 0)
        let resultRaw = columnText(stmt, 10)
        let result = MatchResult(rawValue: resultRaw) ?? .incomplete
        let winningTeam: Int? = sqlite3_column_type(stmt, 11) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 11))
        let gamesWon = Int(sqlite3_column_int(stmt, 12))
        let gamesLost = Int(sqlite3_column_int(stmt, 13))
        let turnCount = Int(sqlite3_column_int(stmt, 14))
        let durationSeconds = sqlite3_column_double(stmt, 15)
        let startedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 16))
        let endedAt: Date? = sqlite3_column_type(stmt, 17) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 17))
        let oppColors: [ManaColor] = decodeJSON(columnText(stmt, 18), fallback: [])
        let oppCommanders: [Int] = decodeJSON(columnText(stmt, 19), fallback: [])
        let oppCards: [Int] = decodeJSON(columnText(stmt, 20), fallback: [])
        let turnEvents: [TurnEvent] = decodeJSON(columnText(stmt, 21), fallback: [])
        let notes = columnText(stmt, 22)

        return MatchRecord(
            id: id,
            eventId: eventId,
            format: format,
            deckId: deckId,
            deckName: deckName,
            opponentId: opponentId,
            opponentName: opponentName,
            opponentDeckId: opponentDeckId,
            playerSeatId: seatId,
            onPlay: onPlay,
            result: result,
            winningTeamId: winningTeam,
            gamesWon: gamesWon,
            gamesLost: gamesLost,
            turnCount: turnCount,
            durationSeconds: durationSeconds,
            startedAt: startedAt,
            endedAt: endedAt,
            opponentColors: oppColors,
            opponentCommanderCardIds: oppCommanders,
            opponentSeenCardIds: oppCards,
            turnEvents: turnEvents,
            notes: notes
        )
    }

    // MARK: - Cards Cache

    public func upsertCards(_ cards: [CardInfo]) throws {
        guard !cards.isEmpty else { return }
        guard let db else { throw DatabaseError.openFailed("Database closed") }
        try Self.executeRaw(db: db, sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            let sql = """
            INSERT INTO cards_cache (grp_id, name, mana_cost, cmc, colors_json, type_line, set_code, rules_text, image_url, source, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(grp_id) DO UPDATE SET
                name = excluded.name,
                mana_cost = CASE WHEN excluded.mana_cost != '' THEN excluded.mana_cost ELSE cards_cache.mana_cost END,
                cmc = CASE WHEN excluded.cmc > 0 THEN excluded.cmc ELSE cards_cache.cmc END,
                colors_json = CASE WHEN excluded.colors_json != '[]' THEN excluded.colors_json ELSE cards_cache.colors_json END,
                type_line = CASE WHEN excluded.type_line != '' THEN excluded.type_line ELSE cards_cache.type_line END,
                set_code = CASE WHEN excluded.set_code != '' THEN excluded.set_code ELSE cards_cache.set_code END,
                rules_text = CASE WHEN excluded.rules_text != '' THEN excluded.rules_text ELSE cards_cache.rules_text END,
                image_url = CASE WHEN excluded.image_url != '' THEN excluded.image_url ELSE cards_cache.image_url END,
                source = excluded.source,
                updated_at = excluded.updated_at;
            """
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }
            for card in cards {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_int(stmt, 1, Int32(card.grpId))
                bindText(stmt, index: 2, value: card.name)
                bindText(stmt, index: 3, value: card.manaCost)
                sqlite3_bind_double(stmt, 4, card.cmc)
                bindText(stmt, index: 5, value: encodeJSON(card.colors, fallback: "[]"))
                bindText(stmt, index: 6, value: card.typeLine)
                bindText(stmt, index: 7, value: card.setCode)
                bindText(stmt, index: 8, value: card.rulesText)
                bindText(stmt, index: 9, value: card.imageURL)
                bindText(stmt, index: 10, value: card.source)
                sqlite3_bind_double(stmt, 11, card.updatedAt.timeIntervalSince1970)
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw DatabaseError.stepFailed(lastErrorMessage())
                }
            }
            try Self.executeRaw(db: db, sql: "COMMIT;")
        } catch {
            try? Self.executeRaw(db: db, sql: "ROLLBACK;")
            throw error
        }
    }

    public func fetchCard(grpId: Int) throws -> CardInfo? {
        let sql = "SELECT grp_id, name, mana_cost, cmc, colors_json, type_line, set_code, rules_text, image_url, source, updated_at FROM cards_cache WHERE grp_id = ?;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(grpId))
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return readCardRow(stmt)
    }

    public func fetchCachedCardCount() throws -> Int {
        let stmt = try prepare("SELECT COUNT(*) FROM cards_cache;")
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int(stmt, 0))
    }

    public func databaseFileSizeBytes() -> Int64 {
        guard databasePath != ":memory:" else { return 0 }
        let fm = FileManager.default
        let paths = [databasePath, databasePath + "-wal", databasePath + "-shm"]
        var total: Int64 = 0
        for path in paths {
            if let attrs = try? fm.attributesOfItem(atPath: path),
               let size = attrs[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    public nonisolated var backupsDirectoryURL: URL {
        URL(fileURLWithPath: databasePath)
            .deletingLastPathComponent()
            .appendingPathComponent("backups", isDirectory: true)
    }

    private static func backupDateString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func listBackupFiles(in directory: URL) -> [URL] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls
            .filter { $0.lastPathComponent.hasPrefix("arenapal-backup-") && $0.pathExtension == "sqlite" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    @discardableResult
    public func createDailyBackupIfNeeded(keepCount: Int = 14) throws -> URL? {
        try createBackup(force: false, keepCount: keepCount, date: Date())
    }

    @discardableResult
    public func createBackup(force: Bool = false, keepCount: Int = 14, date: Date = Date()) throws -> URL? {
        guard databasePath != ":memory:", let sourceDB = db else { return nil }
        let fm = FileManager.default
        let dir = backupsDirectoryURL
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let stamp = Self.backupDateString(for: date)
        let destURL = dir.appendingPathComponent("arenapal-backup-\(stamp).sqlite")
        if !force && fm.fileExists(atPath: destURL.path) {
            pruneBackups(in: dir, keepCount: keepCount)
            return nil
        }

        let tempURL = dir.appendingPathComponent("arenapal-backup-\(stamp)-\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tempURL) }

        var destDB: OpaquePointer?
        let openRC = sqlite3_open_v2(
            tempURL.path,
            &destDB,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard openRC == SQLITE_OK, let destHandle = destDB else {
            let msg = destDB.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "code \(openRC)"
            if let destDB { sqlite3_close(destDB) }
            throw DatabaseError.backupFailed("Failed to open backup file: \(msg)")
        }
        defer { sqlite3_close(destHandle) }

        guard let backup = sqlite3_backup_init(destHandle, "main", sourceDB, "main") else {
            let msg = String(cString: sqlite3_errmsg(destHandle))
            throw DatabaseError.backupFailed("sqlite3_backup_init failed: \(msg)")
        }

        let stepRC = sqlite3_backup_step(backup, -1)
        let finishRC = sqlite3_backup_finish(backup)
        guard stepRC == SQLITE_DONE, finishRC == SQLITE_OK else {
            let msg = String(cString: sqlite3_errmsg(destHandle))
            throw DatabaseError.backupFailed("SQLite backup failed (step \(stepRC), finish \(finishRC)): \(msg)")
        }

        if fm.fileExists(atPath: destURL.path) {
            try fm.removeItem(at: destURL)
        }
        try fm.moveItem(at: tempURL, to: destURL)
        pruneBackups(in: dir, keepCount: keepCount)
        return destURL
    }

    private func pruneBackups(in directory: URL, keepCount: Int) {
        guard keepCount > 0 else { return }
        let files = Self.listBackupFiles(in: directory)
        guard files.count > keepCount else { return }
        let fm = FileManager.default
        for old in files.dropFirst(keepCount) {
            try? fm.removeItem(at: old)
        }
    }

    public func fetchBackupSummary() -> DatabaseBackupSummary {
        guard databasePath != ":memory:" else {
            return DatabaseBackupSummary(
                backupsDirectoryURL: backupsDirectoryURL,
                backupCount: 0,
                totalSizeBytes: 0,
                latestBackupDate: nil,
                latestBackupURL: nil
            )
        }
        let dir = backupsDirectoryURL
        let files = Self.listBackupFiles(in: dir)
        let fm = FileManager.default
        var totalBytes: Int64 = 0
        var latestDate: Date?
        for url in files {
            if let attrs = try? fm.attributesOfItem(atPath: url.path) {
                if let size = attrs[.size] as? NSNumber {
                    totalBytes += size.int64Value
                }
                if latestDate == nil, let modified = attrs[.modificationDate] as? Date {
                    latestDate = modified
                }
            }
        }
        return DatabaseBackupSummary(
            backupsDirectoryURL: dir,
            backupCount: files.count,
            totalSizeBytes: totalBytes,
            latestBackupDate: latestDate,
            latestBackupURL: files.first
        )
    }

    private func readCardRow(_ stmt: OpaquePointer) -> CardInfo {
        CardInfo(
            grpId: Int(sqlite3_column_int(stmt, 0)),
            name: columnText(stmt, 1),
            manaCost: columnText(stmt, 2),
            cmc: sqlite3_column_double(stmt, 3),
            colors: decodeJSON(columnText(stmt, 4), fallback: []),
            typeLine: columnText(stmt, 5),
            setCode: columnText(stmt, 6),
            rulesText: columnText(stmt, 7),
            imageURL: columnText(stmt, 8),
            source: columnText(stmt, 9),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10))
        )
    }

    // MARK: - Analytics & Aggregations

    public func computeDashboardStats(formatFilter: String? = nil) throws -> DashboardStats {
        let matches = try fetchMatches(format: formatFilter, limit: 10000)
        var wins = 0, losses = 0, draws = 0
        var playWins = 0, playLosses = 0
        var drawWins = 0, drawLosses = 0
        var todayWins = 0, todayLosses = 0
        var formatCounts: [String: (wins: Int, losses: Int)] = [:]
        var opponentIds: Set<String> = []

        struct DailyAccum {
            var wins = 0
            var losses = 0
            var draws = 0
            var playWins = 0
            var playLosses = 0
            var drawWins = 0
            var drawLosses = 0
            var duration = 0.0
        }
        var dailyMap: [Date: DailyAccum] = [:]

        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: Date())

        for m in matches {
            if !m.opponentId.isEmpty {
                opponentIds.insert(m.opponentId)
            }
            let fmt = m.format.isEmpty ? "Other" : m.format
            var fmtEntry = formatCounts[fmt] ?? (0, 0)
            let day = calendar.startOfDay(for: m.startedAt)
            var dayAcc = dailyMap[day] ?? DailyAccum()
            dayAcc.duration += max(0, m.durationSeconds)

            switch m.result {
            case .win:
                wins += 1
                fmtEntry.wins += 1
                dayAcc.wins += 1
                if m.startedAt >= startOfToday { todayWins += 1 }
                if let onPlay = m.onPlay {
                    if onPlay {
                        playWins += 1
                        dayAcc.playWins += 1
                    } else {
                        drawWins += 1
                        dayAcc.drawWins += 1
                    }
                }
            case .loss:
                losses += 1
                fmtEntry.losses += 1
                dayAcc.losses += 1
                if m.startedAt >= startOfToday { todayLosses += 1 }
                if let onPlay = m.onPlay {
                    if onPlay {
                        playLosses += 1
                        dayAcc.playLosses += 1
                    } else {
                        drawLosses += 1
                        dayAcc.drawLosses += 1
                    }
                }
            case .draw:
                draws += 1
                dayAcc.draws += 1
            case .incomplete:
                break
            }
            formatCounts[fmt] = fmtEntry
            dailyMap[day] = dayAcc
        }

        // Current streak (matches are sorted newest-first)
        var streak = 0
        for m in matches {
            if m.result == .win {
                if streak >= 0 { streak += 1 } else { break }
            } else if m.result == .loss {
                if streak <= 0 { streak -= 1 } else { break }
            } else if m.result == .draw {
                break
            }
        }

        // Longest win/loss streaks with dates (chronological order)
        var bestWin = StreakInfo.empty
        var bestLoss = StreakInfo.empty
        var runWin = 0
        var runWinStart: Date?
        var runLoss = 0
        var runLossStart: Date?

        for m in matches.reversed() {
            switch m.result {
            case .win:
                if runWin == 0 { runWinStart = m.startedAt }
                runWin += 1
                runLoss = 0
                runLossStart = nil
                if runWin >= bestWin.length {
                    bestWin = StreakInfo(length: runWin, startDate: runWinStart, endDate: m.startedAt)
                }
            case .loss:
                if runLoss == 0 { runLossStart = m.startedAt }
                runLoss += 1
                runWin = 0
                runWinStart = nil
                if runLoss >= bestLoss.length {
                    bestLoss = StreakInfo(length: runLoss, startDate: runLossStart, endDate: m.startedAt)
                }
            case .draw:
                runWin = 0
                runWinStart = nil
                runLoss = 0
                runLossStart = nil
            case .incomplete:
                break
            }
        }

        let breakdowns = formatCounts
            .map { FormatBreakdown(format: $0.key, wins: $0.value.wins, losses: $0.value.losses) }
            .sorted { $0.total > $1.total }

        let dailyStats = dailyMap
            .map {
                DailyMatchStats(
                    day: $0.key,
                    wins: $0.value.wins,
                    losses: $0.value.losses,
                    draws: $0.value.draws,
                    playWins: $0.value.playWins,
                    playLosses: $0.value.playLosses,
                    drawWins: $0.value.drawWins,
                    drawLosses: $0.value.drawLosses,
                    totalDurationSeconds: $0.value.duration
                )
            }
            .sorted { $0.day < $1.day }

        return DashboardStats(
            totalMatches: matches.count,
            wins: wins,
            losses: losses,
            draws: draws,
            playWins: playWins,
            playLosses: playLosses,
            drawWins: drawWins,
            drawLosses: drawLosses,
            todayWins: todayWins,
            todayLosses: todayLosses,
            currentStreak: streak,
            longestWinStreakInfo: bestWin,
            longestLossStreakInfo: bestLoss,
            uniqueOpponents: opponentIds.count,
            formatBreakdowns: breakdowns,
            dailyStats: dailyStats
        )
    }

    public func computeDeckSummaries() throws -> [DeckSummary] {
        let decks = try fetchDecks()
        let deckMap = Dictionary(uniqueKeysWithValues: decks.map { ($0.id, $0) })
        let matches = try fetchMatches(limit: 10000)

        struct Accum {
            var id: String
            var name: String
            var format: String
            var colors: [ManaColor]
            var wins = 0
            var losses = 0
            var playWins = 0
            var playLosses = 0
            var drawWins = 0
            var drawLosses = 0
            var runWin = 0
            var runWinStart: Date?
            var bestWin = StreakInfo.empty
            var runLoss = 0
            var runLossStart: Date?
            var bestLoss = StreakInfo.empty
            var lastPlayed: Date?
        }

        var map: [String: Accum] = [:]
        for d in decks where !MTGALogParser.isPlaceholderDeckName(d.name) {
            map[d.id] = Accum(id: d.id, name: d.name, format: d.format, colors: d.colors)
        }

        // Process chronologically so streaks and streak dates are accurate
        for m in matches.reversed() {
            let key = m.deckId.isEmpty ? "name:\(m.deckName)" : m.deckId
            let deckRecord = deckMap[m.deckId]
            var acc = map[key] ?? Accum(
                id: key,
                name: deckRecord?.name ?? m.deckName,
                format: deckRecord?.format.isEmpty == false ? deckRecord!.format : m.format,
                colors: deckRecord?.colors ?? []
            )
            if acc.lastPlayed == nil || m.startedAt > acc.lastPlayed! {
                acc.lastPlayed = m.startedAt
            }
            if acc.format.isEmpty { acc.format = m.format }

            switch m.result {
            case .win:
                acc.wins += 1
                if acc.runWin == 0 { acc.runWinStart = m.startedAt }
                acc.runWin += 1
                acc.runLoss = 0
                acc.runLossStart = nil
                if acc.runWin >= acc.bestWin.length {
                    acc.bestWin = StreakInfo(length: acc.runWin, startDate: acc.runWinStart, endDate: m.startedAt)
                }
                if let onPlay = m.onPlay {
                    if onPlay { acc.playWins += 1 } else { acc.drawWins += 1 }
                }
            case .loss:
                acc.losses += 1
                if acc.runLoss == 0 { acc.runLossStart = m.startedAt }
                acc.runLoss += 1
                acc.runWin = 0
                acc.runWinStart = nil
                if acc.runLoss >= acc.bestLoss.length {
                    acc.bestLoss = StreakInfo(length: acc.runLoss, startDate: acc.runLossStart, endDate: m.startedAt)
                }
                if let onPlay = m.onPlay {
                    if onPlay { acc.playLosses += 1 } else { acc.drawLosses += 1 }
                }
            case .draw:
                acc.runWin = 0
                acc.runWinStart = nil
                acc.runLoss = 0
                acc.runLossStart = nil
            case .incomplete:
                break
            }
            map[key] = acc
        }

        return map.values
            .map {
                DeckSummary(
                    id: $0.id,
                    name: $0.name,
                    format: $0.format,
                    colors: $0.colors,
                    wins: $0.wins,
                    losses: $0.losses,
                    playWins: $0.playWins,
                    playLosses: $0.playLosses,
                    drawWins: $0.drawWins,
                    drawLosses: $0.drawLosses,
                    longestWinStreakInfo: $0.bestWin,
                    longestLossStreakInfo: $0.bestLoss,
                    lastPlayedAt: $0.lastPlayed
                )
            }
            .sorted { lhs, rhs in
                let lhsPlayed = lhs.lastPlayedAt ?? .distantPast
                let rhsPlayed = rhs.lastPlayedAt ?? .distantPast
                if lhsPlayed != rhsPlayed { return lhsPlayed > rhsPlayed }
                return lhs.totalDecided > rhs.totalDecided
            }
    }

    // MARK: - Sample Data Seeder

    public func seedSampleData() throws {
        let sampleCards: [CardInfo] = [
            CardInfo(grpId: 91522, name: "Monastery Swiftspear", manaCost: "{R}", cmc: 1, colors: [.red], typeLine: "Creature — Human Monk", setCode: "BRO", source: "sample"),
            CardInfo(grpId: 91528, name: "Lightning Strike", manaCost: "{1}{R}", cmc: 2, colors: [.red], typeLine: "Instant", setCode: "DMU", source: "sample"),
            CardInfo(grpId: 91601, name: "Sheoldred, the Apocalypse", manaCost: "{2}{B}{B}", cmc: 4, colors: [.black], typeLine: "Legendary Creature — Phyrexian Praetor", setCode: "DMU", source: "sample"),
            CardInfo(grpId: 91612, name: "Cut Down", manaCost: "{B}", cmc: 1, colors: [.black], typeLine: "Instant", setCode: "DMU", source: "sample"),
            CardInfo(grpId: 91704, name: "No More Lies", manaCost: "{W}{U}", cmc: 2, colors: [.white, .blue], typeLine: "Instant", setCode: "MKM", source: "sample"),
            CardInfo(grpId: 91711, name: "Sunfall", manaCost: "{3}{W}{W}", cmc: 5, colors: [.white], typeLine: "Sorcery", setCode: "MOM", source: "sample"),
            CardInfo(grpId: 91802, name: "Llanowar Elves", manaCost: "{G}", cmc: 1, colors: [.green], typeLine: "Creature — Elf Druid", setCode: "FDN", source: "sample")
        ]
        try upsertCards(sampleCards)

        let now = Date()
        let decks: [DeckRecord] = [
            DeckRecord(id: "deck-mono-red", name: "Mono-Red Prowess", format: "Standard", colors: [.red], mainDeck: [CardCount(grpId: 91522, quantity: 4), CardCount(grpId: 91528, quantity: 4)], updatedAt: now),
            DeckRecord(id: "deck-azorius", name: "Azorius Control", format: "Standard", colors: [.white, .blue], mainDeck: [CardCount(grpId: 91704, quantity: 4), CardCount(grpId: 91711, quantity: 4)], updatedAt: now.addingTimeInterval(-3600)),
            DeckRecord(id: "deck-dsk-draft", name: "Golgari Delirium Draft", format: "Premier Draft", colors: [.black, .green], mainDeck: [CardCount(grpId: 91612, quantity: 2), CardCount(grpId: 91802, quantity: 2)], updatedAt: now.addingTimeInterval(-7200))
        ]
        for d in decks { try upsertDeck(d) }

        let opponents: [OpponentRecord] = [
            OpponentRecord(id: "opp-kaito", displayName: "Kaito#48210", notes: "Plays Azorius Control; always holds up No More Lies on T2.", tags: ["Control", "Mythic"], firstSeenAt: now.addingTimeInterval(-86400 * 3), lastSeenAt: now.addingTimeInterval(-1800)),
            OpponentRecord(id: "opp-rakdos", displayName: "LilianaVess#19033", notes: "Dimir/Black midrange; beware Sheoldred on T4.", tags: ["Midrange"], firstSeenAt: now.addingTimeInterval(-86400 * 2), lastSeenAt: now.addingTimeInterval(-5400)),
            OpponentRecord(id: "opp-aggro", displayName: "ChandraFire#77412", notes: "Fast red aggro player, aggressive mulligans.", tags: ["Aggro"], firstSeenAt: now.addingTimeInterval(-86400), lastSeenAt: now.addingTimeInterval(-10800))
        ]
        for o in opponents { try upsertOpponent(o) }

        let sampleMatches: [MatchRecord] = [
            MatchRecord(
                id: "sample-match-1",
                eventId: "Ladder",
                format: "Standard",
                deckId: "deck-mono-red",
                deckName: "Mono-Red Prowess",
                opponentId: "opp-kaito",
                opponentName: "Kaito#48210",
                playerSeatId: 1,
                onPlay: true,
                result: .win,
                winningTeamId: 1,
                gamesWon: 1,
                gamesLost: 0,
                turnCount: 5,
                durationSeconds: 245,
                startedAt: now.addingTimeInterval(-2100),
                endedAt: now.addingTimeInterval(-1855),
                opponentColors: [.white, .blue],
                opponentSeenCardIds: [91704, 91711],
                notes: "Baited counterspell before lethal."
            ),
            MatchRecord(
                id: "sample-match-2",
                eventId: "Ladder",
                format: "Standard",
                deckId: "deck-mono-red",
                deckName: "Mono-Red Prowess",
                opponentId: "opp-rakdos",
                opponentName: "LilianaVess#19033",
                playerSeatId: 2,
                onPlay: false,
                result: .loss,
                winningTeamId: 1,
                gamesWon: 0,
                gamesLost: 1,
                turnCount: 7,
                durationSeconds: 360,
                startedAt: now.addingTimeInterval(-5800),
                endedAt: now.addingTimeInterval(-5440),
                opponentColors: [.black],
                opponentSeenCardIds: [91612, 91601],
                notes: "Stabilized with Sheoldred on T4."
            ),
            MatchRecord(
                id: "sample-match-3",
                eventId: "Ladder",
                format: "Standard",
                deckId: "deck-azorius",
                deckName: "Azorius Control",
                opponentId: "opp-aggro",
                opponentName: "ChandraFire#77412",
                playerSeatId: 1,
                onPlay: true,
                result: .win,
                winningTeamId: 1,
                gamesWon: 2,
                gamesLost: 1,
                turnCount: 9,
                durationSeconds: 540,
                startedAt: now.addingTimeInterval(-11400),
                endedAt: now.addingTimeInterval(-10860),
                opponentColors: [.red],
                opponentSeenCardIds: [91522, 91528],
                notes: "Sunfall swept board on turn 5."
            ),
            MatchRecord(
                id: "sample-match-4",
                eventId: "Premier_Draft_FDN",
                format: "Premier Draft",
                deckId: "deck-dsk-draft",
                deckName: "Golgari Delirium Draft",
                opponentId: "opp-kaito",
                opponentName: "Kaito#48210",
                playerSeatId: 2,
                onPlay: false,
                result: .win,
                winningTeamId: 2,
                gamesWon: 1,
                gamesLost: 0,
                turnCount: 8,
                durationSeconds: 410,
                startedAt: now.addingTimeInterval(-86400),
                endedAt: now.addingTimeInterval(-85990),
                opponentColors: [.white, .blue],
                opponentSeenCardIds: [91704],
                notes: "Won long grindy game on the draw."
            )
        ]
        for m in sampleMatches { try upsertMatch(m) }
    }

    // MARK: - Helpers

    private func bindText(_ stmt: OpaquePointer, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
    }

    private func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: ptr)
    }

    private func encodeJSON<T: Encodable>(_ value: T, fallback: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let str = String(data: data, encoding: .utf8) else {
            return fallback
        }
        return str
    }

    private func decodeJSON<T: Decodable>(_ raw: String, fallback: T) -> T {
        guard let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(T.self, from: data) else {
            return fallback
        }
        return decoded
    }
}
