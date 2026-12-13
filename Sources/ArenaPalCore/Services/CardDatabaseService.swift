import Foundation
import SQLite3

/// Reads MTG Arena's local `Raw_CardDatabase_*.mtga` SQLite database (or `Raw_cards_*.mtga` JSON)
/// and adapts dynamically to column variations across MTGA client patches.
public final class MTGARawCardReader: Sendable {
    public init() {}

    public func loadCards(from url: URL) throws -> [CardInfo] {
        if url.lastPathComponent.hasPrefix("Raw_cards_") {
            return try loadFromJSON(url: url)
        }
        return try loadFromSQLite(url: url)
    }

    private func loadFromJSON(url: URL) throws -> [CardInfo] {
        let data = try Data(contentsOf: url)
        guard let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        let now = Date()
        var cards: [CardInfo] = []
        cards.reserveCapacity(array.count)
        for item in array {
            guard let grpId = (item["grpid"] as? Int) ?? (item["GrpId"] as? Int) ?? (item["id"] as? Int) else {
                continue
            }
            let name = (item["title"] as? String)
                ?? (item["name"] as? String)
                ?? "Card #\(grpId)"
            let mana = (item["castingcost"] as? String) ?? (item["manaCost"] as? String) ?? ""
            let setCode = (item["set"] as? String) ?? ""
            let colors = Self.parseColorValues(item["colors"] ?? item["colorIdentity"])
            cards.append(CardInfo(
                grpId: grpId,
                name: name,
                manaCost: mana,
                cmc: Self.computeCMC(fromManaCost: mana),
                colors: colors,
                typeLine: (item["types"] as? String) ?? "",
                setCode: setCode,
                source: "mtga_json",
                updatedAt: now
            ))
        }
        return cards
    }

    private func loadFromSQLite(url: URL) throws -> [CardInfo] {
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            if let db { sqlite3_close(db) }
            throw DatabaseError.openFailed(msg)
        }
        defer { sqlite3_close(db) }

        let tables = fetchTableNames(db: db)
        guard let cardsTable = tables.first(where: { $0.caseInsensitiveCompare("Cards") == .orderedSame }) else {
            return []
        }

        let cardCols = fetchColumns(db: db, table: cardsTable)
        guard let grpCol = firstMatchingColumn(cardCols, candidates: ["GrpId", "Id", "CardId"]) else {
            return []
        }

        let titleIdCol = firstMatchingColumn(cardCols, candidates: ["TitleId", "LocalizationNameId", "NameId", "TitleLocId"])
        let directNameCol = firstMatchingColumn(cardCols, candidates: ["Name", "CardName", "Title"])
        let manaCol = firstMatchingColumn(cardCols, candidates: ["OldSchoolManaText", "ManaCost", "CastingCost", "ManaText"])
        let colorsCol = firstMatchingColumn(cardCols, candidates: ["Colors", "ColorIdentity", "Color"])
        let setCol = firstMatchingColumn(cardCols, candidates: ["ExpansionCode", "Set", "SetCode"])
        let typesCol = firstMatchingColumn(cardCols, candidates: ["Types", "CardTypes", "TypeLine"])
        let typeTextIdCol = firstMatchingColumn(cardCols, candidates: ["TypeTextId", "CardTypeTextId"])
        let subtypeTextIdCol = firstMatchingColumn(cardCols, candidates: ["SubtypeTextId", "SubTypeTextId"])
        let abilityIdsCol = firstMatchingColumn(cardCols, candidates: ["AbilityIds", "Abilities"])

        // Load English localizations if a localization table exists
        let localizations = loadLocalizations(db: db, tables: tables)
        let abilityTexts = loadAbilityTexts(db: db, tables: tables, localizations: localizations)

        var selectCols = [grpCol]
        if let titleIdCol { selectCols.append(titleIdCol) }
        if let directNameCol { selectCols.append(directNameCol) }
        if let manaCol { selectCols.append(manaCol) }
        if let colorsCol { selectCols.append(colorsCol) }
        if let setCol { selectCols.append(setCol) }
        if let typesCol { selectCols.append(typesCol) }
        if let typeTextIdCol { selectCols.append(typeTextIdCol) }
        if let subtypeTextIdCol { selectCols.append(subtypeTextIdCol) }
        if let abilityIdsCol { selectCols.append(abilityIdsCol) }

        let sql = "SELECT \(selectCols.joined(separator: ", ")) FROM \(cardsTable);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw DatabaseError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        let colIndex = Dictionary(uniqueKeysWithValues: selectCols.enumerated().map { ($0.element, Int32($0.offset)) })
        let now = Date()
        var cards: [CardInfo] = []

        while sqlite3_step(stmt) == SQLITE_ROW {
            let grpId = Int(sqlite3_column_int(stmt, colIndex[grpCol]!))
            guard grpId > 0 else { continue }

            var resolvedName = ""
            if let titleIdCol, let idx = colIndex[titleIdCol] {
                let locId = Int(sqlite3_column_int(stmt, idx))
                if let text = localizations[locId], !text.isEmpty {
                    resolvedName = text
                }
            }
            if resolvedName.isEmpty, let directNameCol, let idx = colIndex[directNameCol] {
                resolvedName = Self.columnText(stmt, idx)
            }
            if resolvedName.isEmpty || resolvedName == "0" || resolvedName == "1" {
                continue
            }

            let rawManaCost = manaCol.flatMap { colIndex[$0] }.map { Self.columnText(stmt, $0) } ?? ""
            let manaCost = Self.formatManaCost(rawManaCost)
            let rawColors = colorsCol.flatMap { colIndex[$0] }.map { Self.columnText(stmt, $0) } ?? ""
            let setCode = setCol.flatMap { colIndex[$0] }.map { Self.columnText(stmt, $0) } ?? ""

            var typeLine = ""
            if let typeTextIdCol, let idx = colIndex[typeTextIdCol] {
                let typeLocId = Int(sqlite3_column_int(stmt, idx))
                if let t = localizations[typeLocId], !t.isEmpty {
                    typeLine = t
                }
            }
            if let subtypeTextIdCol, let idx = colIndex[subtypeTextIdCol] {
                let subLocId = Int(sqlite3_column_int(stmt, idx))
                if let sub = localizations[subLocId], !sub.isEmpty {
                    typeLine = typeLine.isEmpty ? sub : "\(typeLine) — \(sub)"
                }
            }
            if typeLine.isEmpty {
                let rawTypes = typesCol.flatMap { colIndex[$0] }.map { Self.columnText(stmt, $0) } ?? ""
                // Only use rawTypes if it's text (not numeric enum codes like "1,2")
                if rawTypes.rangeOfCharacter(from: .letters) != nil {
                    typeLine = rawTypes
                }
            }

            var colors = Self.parseColorString(rawColors)
            if colors.isEmpty {
                colors = Self.parseColorsFromManaCost(manaCost)
            }

            var rulesLines: [String] = []
            if let abilityIdsCol, let idx = colIndex[abilityIdsCol] {
                let rawAbilities = Self.columnText(stmt, idx)
                let abilityIds = rawAbilities.split { !$0.isNumber }.compactMap { Int($0) }
                for aid in abilityIds {
                    if let text = abilityTexts[aid], !text.isEmpty, !rulesLines.contains(text) {
                        rulesLines.append(text)
                    }
                }
            }

            cards.append(CardInfo(
                grpId: grpId,
                name: resolvedName,
                manaCost: manaCost,
                cmc: Self.computeCMC(fromManaCost: rawManaCost),
                colors: colors,
                typeLine: typeLine,
                setCode: setCode,
                rulesText: rulesLines.joined(separator: "\n"),
                source: "mtga_raw",
                updatedAt: now
            ))
        }

        return cards
    }

    private func loadLocalizations(db: OpaquePointer, tables: [String]) -> [Int: String] {
        // Prefer enUS specific table first, then generic Localizations table
        let candidateTables = tables.filter {
            let lower = $0.lowercased()
            return lower == "localizations_enus" || lower == "localizations" || lower.contains("localization")
        }.sorted { lhs, rhs in
            lhs.lowercased().contains("enus") && !rhs.lowercased().contains("enus")
        }

        for table in candidateTables {
            let cols = fetchColumns(db: db, table: table)
            guard let idCol = firstMatchingColumn(cols, candidates: ["LocId", "Id", "LocalizationId"]),
                  let textCol = firstMatchingColumn(cols, candidates: ["Loc", "enUS", "Text", "Raw", "Value", "Formatted"]) else {
                continue
            }
            let langCol = firstMatchingColumn(cols, candidates: ["Language", "Locale", "Lang"])
            let formattedFlagCol = (textCol.caseInsensitiveCompare("Formatted") == .orderedSame)
                ? nil
                : firstMatchingColumn(cols, candidates: ["Formatted"])

            var sql: String
            if let langCol {
                sql = "SELECT \(idCol), \(textCol) FROM \(table) WHERE \(langCol) LIKE 'en%';"
            } else if let formattedFlagCol {
                // Prefer unformatted plain text (Formatted = 0) or formatted (Formatted = 1) deterministically
                sql = "SELECT \(idCol), \(textCol) FROM \(table) ORDER BY \(formattedFlagCol) ASC;"
            } else {
                sql = "SELECT \(idCol), \(textCol) FROM \(table);"
            }

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
            defer { sqlite3_finalize(stmt) }

            var map: [Int: String] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = Int(sqlite3_column_int(stmt, 0))
                let text = Self.columnText(stmt, 1)
                if !text.isEmpty && map[id] == nil {
                    map[id] = Self.stripMTGATags(text)
                }
            }
            if !map.isEmpty {
                return map
            }
        }
        return [:]
    }

    private func loadAbilityTexts(db: OpaquePointer, tables: [String], localizations: [Int: String]) -> [Int: String] {
        guard !localizations.isEmpty,
              let abilitiesTable = tables.first(where: { $0.caseInsensitiveCompare("Abilities") == .orderedSame }) else {
            return [:]
        }
        let cols = fetchColumns(db: db, table: abilitiesTable)
        guard let idCol = firstMatchingColumn(cols, candidates: ["Id", "AbilityId"]),
              let textIdCol = firstMatchingColumn(cols, candidates: ["TextId", "LocalizationTextId"]) else {
            return [:]
        }
        let sql = "SELECT \(idCol), \(textIdCol) FROM \(abilitiesTable);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [:] }
        defer { sqlite3_finalize(stmt) }

        var map: [Int: String] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let aid = Int(sqlite3_column_int(stmt, 0))
            let tid = Int(sqlite3_column_int(stmt, 1))
            if let text = localizations[tid], !text.isEmpty {
                map[aid] = text
            }
        }
        return map
    }

    private func fetchTableNames(db: OpaquePointer) -> [String] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table';", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var names: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            names.append(Self.columnText(stmt, 0))
        }
        return names
    }

    private func fetchColumns(db: OpaquePointer, table: String) -> [String] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var cols: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            cols.append(Self.columnText(stmt, 1))
        }
        return cols
    }

    private func firstMatchingColumn(_ available: [String], candidates: [String]) -> String? {
        for candidate in candidates {
            if let found = available.first(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }) {
                return found
            }
        }
        return nil
    }

    private static func columnText(_ stmt: OpaquePointer, _ idx: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: ptr)
    }

    private static func stripMTGATags(_ text: String) -> String {
        // Strip Unity rich text tags like <i>...</i> or <sprite=...>
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func parseColorString(_ raw: String) -> [ManaColor] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var result: [ManaColor] = []
        let upper = trimmed.uppercased()
        // Handle MTGA numeric color codes "1,2,3,4,5" or letters "W,U,B,R,G" / "oWoU"
        let tokens = upper.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if tokens.allSatisfy({ Int($0) != nil }) && !tokens.isEmpty {
            for t in tokens {
                switch t {
                case "1": appendUnique(.white, to: &result)
                case "2": appendUnique(.blue, to: &result)
                case "3": appendUnique(.black, to: &result)
                case "4": appendUnique(.red, to: &result)
                case "5": appendUnique(.green, to: &result)
                default: break
                }
            }
            return result
        }
        for ch in upper {
            switch ch {
            case "W": appendUnique(.white, to: &result)
            case "U": appendUnique(.blue, to: &result)
            case "B": appendUnique(.black, to: &result)
            case "R": appendUnique(.red, to: &result)
            case "G": appendUnique(.green, to: &result)
            default: break
            }
        }
        return result
    }

    private static func parseColorValues(_ any: Any?) -> [ManaColor] {
        if let str = any as? String { return parseColorString(str) }
        if let arr = any as? [String] { return parseColorString(arr.joined(separator: ",")) }
        if let nums = any as? [Int] { return parseColorString(nums.map(String.init).joined(separator: ",")) }
        return []
    }

    public static func parseColorsFromManaCost(_ manaCost: String) -> [ManaColor] {
        var result: [ManaColor] = []
        for ch in manaCost.uppercased() {
            switch ch {
            case "W": appendUnique(.white, to: &result)
            case "U": appendUnique(.blue, to: &result)
            case "B": appendUnique(.black, to: &result)
            case "R": appendUnique(.red, to: &result)
            case "G": appendUnique(.green, to: &result)
            default: break
            }
        }
        return result
    }

    public static func formatManaCost(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("{") { return trimmed }
        // Convert MTGA's "o2oUoU" format into "{2}{U}{U}"
        let parts = trimmed.split(separator: "o", omittingEmptySubsequences: true)
        if !parts.isEmpty && trimmed.hasPrefix("o") {
            return parts.map { "{\($0)}" }.joined()
        }
        return trimmed
    }

    public static func computeCMC(fromManaCost manaCost: String) -> Double {
        // Supports "{2}{U}{U}" or "o2oUoU"
        let cleaned = manaCost.replacingOccurrences(of: "o", with: " ")
            .replacingOccurrences(of: "{", with: " ")
            .replacingOccurrences(of: "}", with: " ")
        let tokens = cleaned.split(whereSeparator: { $0.isWhitespace })
        var total = 0.0
        for tok in tokens {
            let s = String(tok).uppercased()
            if let num = Double(s) {
                total += num
            } else if s == "X" || s == "Y" || s == "Z" {
                continue
            } else if !s.isEmpty {
                total += 1.0
            }
        }
        return total
    }

    private static func appendUnique(_ color: ManaColor, to array: inout [ManaColor]) {
        if !array.contains(color) { array.append(color) }
    }
}

/// Manages card resolution across in-memory cache, local ArenaPal SQLite cache,
/// MTGA's `Raw_CardDatabase_*.mtga`, and optional Scryfall API fallback.
public actor CardDatabaseService {
    private let database: DatabaseManager
    private let rawReader = MTGARawCardReader()
    private var memoryCache: [Int: CardInfo] = [:]
    private var inFlightScryfall: Set<Int> = []
    public var allowScryfallFallback: Bool = true
    public private(set) var loadedMTGADatabasePath: String?
    public private(set) var lastLoadStatus: String = "Not loaded"

    public init(database: DatabaseManager) {
        self.database = database
    }

    public func setScryfallFallback(_ enabled: Bool) {
        self.allowScryfallFallback = enabled
    }

    public func preloadFromMTGAIfAvailable(customURL: URL? = nil) async -> Int {
        let candidates = customURL.map { [$0] } ?? ArenaPaths.discoverMTGACardDatabases()
        guard let dbURL = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            lastLoadStatus = "No local MTGA Raw_CardDatabase_*.mtga found"
            return 0
        }

        do {
            let cards = try rawReader.loadCards(from: dbURL)
            for card in cards {
                memoryCache[card.grpId] = card
            }
            if !cards.isEmpty {
                try await database.upsertCards(cards)
            }
            loadedMTGADatabasePath = dbURL.path
            lastLoadStatus = "Loaded \(cards.count) cards from \(dbURL.lastPathComponent)"
            return cards.count
        } catch {
            lastLoadStatus = "Failed reading \(dbURL.lastPathComponent): \(error.localizedDescription)"
            return 0
        }
    }

    public func getCachedCard(_ grpId: Int) async -> CardInfo? {
        if let hit = memoryCache[grpId], !Self.isBogusCardName(hit.name) {
            return hit
        }
        if let dbCard = try? await database.fetchCard(grpId: grpId), !Self.isBogusCardName(dbCard.name) {
            memoryCache[grpId] = dbCard
            return dbCard
        }
        return nil
    }

    private static func isBogusCardName(_ name: String) -> Bool {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t == "0" || t == "1" || t.hasPrefix("Card #")
    }

    public func resolveCard(_ grpId: Int) async -> CardInfo? {
        if let cached = await getCachedCard(grpId) {
            return cached
        }
        return await fetchFromScryfall(grpId: grpId, fallbackName: nil, existing: nil)
    }

    /// Ensures a card has rulesText and imageURL populated (fetching from Scryfall when missing).
    public func enrichCardDetails(_ grpId: Int) async -> CardInfo? {
        let existing = await getCachedCard(grpId)
        if let existing, !existing.rulesText.isEmpty && !existing.imageURL.isEmpty {
            return existing
        }
        guard allowScryfallFallback else {
            return existing
        }
        if let enriched = await fetchFromScryfall(grpId: grpId, fallbackName: existing?.name, existing: existing) {
            return enriched
        }
        return existing
    }

    private func fetchFromScryfall(grpId: Int, fallbackName: String?, existing: CardInfo?) async -> CardInfo? {
        guard allowScryfallFallback, !inFlightScryfall.contains(grpId) else {
            return nil
        }
        inFlightScryfall.insert(grpId)
        defer { inFlightScryfall.remove(grpId) }

        if let arenaURL = URL(string: "https://api.scryfall.com/cards/arena/\(grpId)"),
           let card = await requestScryfallCard(url: arenaURL, grpId: grpId, existing: existing) {
            return card
        }

        if let fallbackName, !fallbackName.isEmpty,
           let encoded = fallbackName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let namedURL = URL(string: "https://api.scryfall.com/cards/named?exact=\(encoded)"),
           let card = await requestScryfallCard(url: namedURL, grpId: grpId, existing: existing) {
            return card
        }

        return nil
    }

    private func requestScryfallCard(url: URL, grpId: Int, existing: CardInfo?) async -> CardInfo? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("ArenaPal/1.0 (macOS)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return nil
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let scryfallName = json["name"] as? String else {
                return nil
            }

            let faces = json["card_faces"] as? [[String: Any]]
            let firstFace = faces?.first

            let manaCost = Self.nonEmpty(json["mana_cost"] as? String)
                ?? Self.nonEmpty(firstFace?["mana_cost"] as? String)
                ?? existing?.manaCost
                ?? ""
            let cmc = (json["cmc"] as? Double) ?? existing?.cmc ?? 0
            let typeLine = Self.nonEmpty(json["type_line"] as? String)
                ?? existing?.typeLine
                ?? ""
            let setCode = Self.nonEmpty(((json["set"] as? String) ?? "").uppercased())
                ?? existing?.setCode
                ?? ""

            let oracleText: String
            if let direct = json["oracle_text"] as? String, !direct.isEmpty {
                oracleText = direct
            } else if let faces {
                let faceTexts = faces.compactMap { face -> String? in
                    guard let text = face["oracle_text"] as? String, !text.isEmpty else { return nil }
                    if let faceName = face["name"] as? String, !faceName.isEmpty {
                        return "\(faceName): \(text)"
                    }
                    return text
                }
                oracleText = faceTexts.joined(separator: "\n---\n")
            } else {
                oracleText = existing?.rulesText ?? ""
            }

            let imageURIs = (json["image_uris"] as? [String: Any])
                ?? (firstFace?["image_uris"] as? [String: Any])
            let imageURL = (imageURIs?["normal"] as? String)
                ?? (imageURIs?["small"] as? String)
                ?? (imageURIs?["png"] as? String)
                ?? existing?.imageURL
                ?? ""

            let colorArr = (json["colors"] as? [String])
                ?? (firstFace?["colors"] as? [String])
                ?? (json["color_identity"] as? [String])
                ?? []
            var colors = colorArr.compactMap { ManaColor(rawValue: $0.uppercased()) }
            if colors.isEmpty {
                colors = existing?.colors ?? []
            }

            let card = CardInfo(
                grpId: grpId,
                name: Self.nonEmpty(existing?.name) ?? scryfallName,
                manaCost: manaCost,
                cmc: cmc,
                colors: colors,
                typeLine: typeLine,
                setCode: setCode,
                rulesText: oracleText,
                imageURL: imageURL,
                source: existing?.source == "mtga_raw" ? "mtga_raw+scryfall" : "scryfall",
                updatedAt: Date()
            )
            memoryCache[grpId] = card
            try? await database.upsertCards([card])
            return card
        } catch {
            return nil
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }
}
