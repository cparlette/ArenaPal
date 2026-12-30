import Foundation
import Combine

public struct OverlaySettings: Codable, Equatable, Sendable {
    public var isVisible: Bool = true
    public var isClickThrough: Bool = false
    public var isCompact: Bool = false
    public var onlyShowWhenMTGAActive: Bool = false
    public var opacity: Double = 0.92
    public var allowScryfallFallback: Bool = true
    public var customLogPath: String = ""
    public var customCardDBPath: String = ""

    public init() {}
}

public struct ResolvedSeenCard: Identifiable, Equatable, Sendable {
    public var id: Int { grpId }
    public let grpId: Int
    public let quantity: Int
    public let cardInfo: CardInfo?

    public init(grpId: Int, quantity: Int, cardInfo: CardInfo?) {
        self.grpId = grpId
        self.quantity = quantity
        self.cardInfo = cardInfo
    }

    public var displayName: String {
        cardInfo?.name ?? "Card #\(grpId)"
    }
}

public struct ResolvedDiffCard: Identifiable, Equatable, Sendable {
    public var id: String { "\(section.rawValue)-\(grpId)" }
    public let section: DeckSection
    public let grpId: Int
    public let quantity: Int
    public let cardInfo: CardInfo?

    public var displayName: String {
        cardInfo?.name ?? "Card #\(grpId)"
    }
}

@MainActor
public final class TrackerStore: ObservableObject {
    public let database: DatabaseManager
    public let cardService: CardDatabaseService
    private let logWatcher: LogWatcher

    @Published public private(set) var activeMatch: ActiveMatchState?
    @Published public private(set) var activeOpponentSummary: OpponentSummary?
    @Published public private(set) var activeOpponentSeenCards: [ResolvedSeenCard] = []
    @Published public private(set) var watcherStatus: LogWatcherStatus = .idle
    @Published public private(set) var cardDBStatus: String = "Checking local MTGA card database..."
    @Published public private(set) var dashboardStats: DashboardStats = .empty
    @Published public private(set) var matches: [MatchRecord] = []
    @Published public private(set) var decksById: [String: DeckRecord] = [:]
    @Published public private(set) var deckVersionsByDeckId: [String: [DeckVersionRecord]] = [:]
    @Published public private(set) var deckSummaries: [DeckSummary] = []
    @Published public private(set) var opponents: [OpponentSummary] = []
    @Published public private(set) var commanderCardCache: [Int: CardInfo] = [:]
    @Published public private(set) var isLoadingCommanders: Bool = false
    @Published public private(set) var localPlayerName: String = ""
    @Published public private(set) var databaseSizeText: String = "—"
    @Published public private(set) var backupSummaryText: String = "No backups yet"
    @Published public private(set) var logArchiveSummaryText: String = "No archived logs yet"
    @Published public private(set) var isMTGAFrontmostOrRunning: Bool = false

    private var dailyBackupTask: Task<Void, Never>?

    @Published public var overlaySettings: OverlaySettings {
        didSet {
            saveSettings()
            Task {
                await cardService.setScryfallFallback(overlaySettings.allowScryfallFallback)
            }
        }
    }

    private let settingsKey = "ArenaPal.OverlaySettings.v1"

    public init(database: DatabaseManager? = nil) throws {
        let db = try database ?? DatabaseManager()
        self.database = db
        self.cardService = CardDatabaseService(database: db)

        let initialSettings: OverlaySettings
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(OverlaySettings.self, from: data) {
            initialSettings = decoded
        } else {
            initialSettings = OverlaySettings()
        }
        self.overlaySettings = initialSettings

        let logURL: URL
        if !initialSettings.customLogPath.isEmpty {
            logURL = URL(fileURLWithPath: initialSettings.customLogPath)
        } else {
            logURL = ArenaPaths.defaultPlayerLogURL
        }
        self.logWatcher = LogWatcher(logURL: logURL)

        setupCallbacks()
    }

    private func setupCallbacks() {
        logWatcher.onStatusChanged = { [weak self] status in
            Task { @MainActor in
                self?.watcherStatus = status
            }
        }
        logWatcher.onEvents = { [weak self] events in
            Task { @MainActor in
                await self?.handleLogEvents(events)
            }
        }
    }

    public func start() async {
        await cardService.setScryfallFallback(overlaySettings.allowScryfallFallback)
        await reloadCardDatabase()
        try? await database.backfillOpponentDecksIfNeeded()
        try? await database.backfillInitialDeckVersionsIfNeeded()
        _ = try? await database.createDailyBackupIfNeeded()
        await refreshAll()
        startDailyBackupScheduler()
        logWatcher.start(readExistingTail: true)
    }

    private func startDailyBackupScheduler() {
        dailyBackupTask?.cancel()
        dailyBackupTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_600_000_000_000) // check every hour
                guard !Task.isCancelled, let self else { break }
                if (try? await self.database.createDailyBackupIfNeeded()) != nil {
                    await self.refreshBackupStatus()
                }
            }
        }
    }

    @discardableResult
    public func createBackupNow() async -> String {
        do {
            if let url = try await database.createBackup(force: true) {
                await refreshBackupStatus()
                return "Backup saved: \(url.lastPathComponent)"
            }
            return "Backup skipped (in-memory database)."
        } catch {
            return "Backup failed: \(error.localizedDescription)"
        }
    }

    public func refreshBackupStatus() async {
        let summary = await database.fetchBackupSummary()
        if summary.backupCount == 0 {
            backupSummaryText = "No backups yet"
        } else {
            let sizeText = ByteCountFormatter.string(fromByteCount: summary.totalSizeBytes, countStyle: .file)
            let countLabel = summary.backupCount == 1 ? "1 backup" : "\(summary.backupCount) backups"
            if let latest = summary.latestBackupDate {
                let dateStr = latest.formatted(date: .abbreviated, time: .shortened)
                backupSummaryText = "Last: \(dateStr) (\(countLabel), \(sizeText))"
            } else {
                backupSummaryText = "\(countLabel) (\(sizeText))"
            }
        }
    }

    public func refreshLogArchiveStatus() {
        let summary = logWatcher.fetchArchiveSummary()
        if summary.fileCount == 0 {
            logArchiveSummaryText = "No archived logs yet"
        } else {
            let sizeText = ByteCountFormatter.string(fromByteCount: summary.totalSizeBytes, countStyle: .file)
            let countLabel = summary.fileCount == 1 ? "1 file" : "\(summary.fileCount) files"
            logArchiveSummaryText = "\(countLabel), \(sizeText)"
        }
    }

    public var logArchiveDirectoryURL: URL {
        ArenaPaths.defaultLogArchiveDirectoryURL
    }

    public func reloadCardDatabase() async {
        let customURL = overlaySettings.customCardDBPath.isEmpty ? nil : URL(fileURLWithPath: overlaySettings.customCardDBPath)
        _ = await cardService.preloadFromMTGAIfAvailable(customURL: customURL)
        cardDBStatus = await cardService.lastLoadStatus
        if let activeMatch {
            await refreshActiveMatchDetails(for: activeMatch)
        }
    }

    public func updateLogPath(_ path: String) {
        overlaySettings.customLogPath = path
        let url = path.isEmpty ? ArenaPaths.defaultPlayerLogURL : URL(fileURLWithPath: path)
        logWatcher.updateLogURL(url, readExistingTail: true)
    }

    public func refreshAll() async {
        do {
            dashboardStats = try await database.computeDashboardStats()
            matches = try await database.fetchMatches(limit: 500)
            let allDecks = try await database.fetchDecks()
            decksById = Dictionary(uniqueKeysWithValues: allDecks.map { ($0.id, $0) })
            deckVersionsByDeckId = (try? await database.fetchAllDeckVersions()) ?? [:]
            deckSummaries = try await database.computeDeckSummaries()
            opponents = try await database.fetchOpponentSummaries()
            let sizeBytes = await database.databaseFileSizeBytes()
            databaseSizeText = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
            await refreshBackupStatus()
            refreshLogArchiveStatus()
            await preloadCommanderCards()
        } catch {
            // Keep prior state on transient read errors
        }
    }

    public func handleLogEvents(_ events: [LogEventOutput]) async {
        var needsRefresh = false
        for event in events {
            switch event {
            case .localPlayerIdentified(_, let screenName):
                if !screenName.isEmpty {
                    localPlayerName = screenName
                }
            case .deckUpdated(var deck):
                if deck.colors.isEmpty && (!deck.mainDeck.isEmpty || !deck.commandZone.isEmpty) {
                    var counts: [Int: Int] = [:]
                    for c in deck.commandZone + deck.mainDeck {
                        counts[c.grpId, default: 0] += c.quantity
                    }
                    let inferred = await inferColors(for: counts)
                    if !inferred.isEmpty {
                        deck.colors = inferred
                    }
                }
                try? await database.upsertDeck(deck)
                needsRefresh = true
            case .activeMatchUpdated(var match):
                if !match.opponentId.isEmpty {
                    try? await database.ensureOpponentSeen(
                        id: match.opponentId,
                        displayName: match.opponentName,
                        seenAt: match.startedAt
                    )
                }
                let inferredColors = await inferColors(for: match.opponentSeenCardCounts)
                if !inferredColors.isEmpty {
                    match.opponentColors = inferredColors
                }
                activeMatch = match
                await refreshActiveMatchDetails(for: match)
            case .matchCompleted(var match):
                for cmdId in match.opponentCommanderCardIds {
                    _ = await cardService.resolveCard(cmdId)
                }
                let inferredColors = await inferColors(for: Dictionary(uniqueKeysWithValues: match.opponentSeenCardIds.map { ($0, 1) }))
                if match.opponentColors.isEmpty && !inferredColors.isEmpty {
                    match.opponentColors = inferredColors
                }
                try? await database.upsertMatch(match)
                if var current = activeMatch, current.matchId == match.id {
                    current.isFinished = true
                    current.result = match.result
                    current.opponentColors = match.opponentColors
                    activeMatch = current
                }
                needsRefresh = true
            }
        }

        if needsRefresh {
            await refreshAll()
        }
    }

    private func refreshActiveMatchDetails(for match: ActiveMatchState) async {
        if !match.opponentId.isEmpty {
            activeOpponentSummary = try? await database.fetchOpponentSummary(id: match.opponentId)
        } else {
            activeOpponentSummary = nil
        }

        var resolved: [ResolvedSeenCard] = []
        for (grpId, qty) in match.opponentSeenCardCounts.sorted(by: { $0.key < $1.key }) {
            let info = await cardService.resolveCard(grpId)
            resolved.append(ResolvedSeenCard(grpId: grpId, quantity: qty, cardInfo: info))
        }
        activeOpponentSeenCards = resolved

        // Update inferred colors if Scryfall resolved new cards
        let newColors = await inferColors(for: match.opponentSeenCardCounts)
        if !newColors.isEmpty, var current = activeMatch, current.matchId == match.matchId {
            current.opponentColors = newColors
            activeMatch = current
        }
    }

    private func inferColors(for cardCounts: [Int: Int]) async -> [ManaColor] {
        var colors: [ManaColor] = []
        for grpId in cardCounts.keys {
            if let info = await cardService.getCachedCard(grpId) {
                for c in info.colors where !colors.contains(c) {
                    colors.append(c)
                }
            }
        }
        return colors
    }

    // MARK: - User Actions

    public func updateOpponentNotes(id: String, notes: String, tags: [String]? = nil) async {
        try? await database.updateOpponentNotes(id: id, notes: notes, tags: tags)
        await refreshAll()
        if let activeMatch, activeMatch.opponentId == id {
            activeOpponentSummary = try? await database.fetchOpponentSummary(id: id)
        }
    }

    public func updateOpponentDeck(id: String, name: String, notes: String) async {
        try? await database.updateOpponentDeck(id: id, name: name, notes: notes)
        await refreshAll()
    }

    public func createOpponentDeck(
        opponentId: String,
        name: String,
        format: String,
        colors: [ManaColor],
        commanderCardIds: [Int] = [],
        seenCardIds: [Int],
        assignMatchId: String? = nil
    ) async {
        var resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if resolvedName.isEmpty && !commanderCardIds.isEmpty {
            var cmdNames: [String] = []
            for cmdId in commanderCardIds {
                if let card = await cardService.resolveCard(cmdId), !card.name.isEmpty, !card.name.hasPrefix("Card #") {
                    cmdNames.append(card.name)
                }
            }
            if !cmdNames.isEmpty {
                resolvedName = cmdNames.joined(separator: " & ")
            }
        }
        if resolvedName.isEmpty {
            resolvedName = DatabaseManager.defaultOpponentDeckName(colors: colors, format: format)
        }
        let deck = OpponentDeckRecord(
            id: "oppdeck-\(UUID().uuidString)",
            opponentId: opponentId,
            name: resolvedName,
            format: format,
            colors: colors,
            commanderCardIds: commanderCardIds,
            seenCardIds: seenCardIds
        )
        try? await database.upsertOpponentDeck(deck)
        if let assignMatchId {
            try? await database.assignMatch(assignMatchId, toOpponentDeckId: deck.id)
        }
        await refreshAll()
    }

    public func assignMatch(_ matchId: String, toOpponentDeckId deckId: String) async {
        try? await database.assignMatch(matchId, toOpponentDeckId: deckId)
        await refreshAll()
    }

    public func preloadCommanderCards() async {
        var ids = Set<Int>()
        for match in matches where !match.opponentCommanderCardIds.isEmpty {
            ids.formUnion(match.opponentCommanderCardIds)
        }
        for deck in decksById.values {
            for entry in deck.commandZone {
                ids.insert(entry.grpId)
            }
        }
        let missing = ids.filter { commanderCardCache[$0] == nil }.sorted()
        guard !missing.isEmpty else { return }

        // Pass 1: instant local memory/SQLite cache lookup so UI updates immediately
        var updated = commanderCardCache
        var stillMissing: [Int] = []
        for id in missing {
            if let cached = await cardService.getCachedCard(id) {
                updated[id] = cached
            } else {
                stillMissing.append(id)
            }
        }
        if updated.count != commanderCardCache.count {
            commanderCardCache = updated
        }

        // Pass 2: resolve remaining uncached IDs (MTGA raw DB / Scryfall fallback)
        guard !stillMissing.isEmpty else { return }
        isLoadingCommanders = true
        defer { isLoadingCommanders = false }
        for id in stillMissing {
            if let resolved = await cardService.resolveCard(id) {
                updated[id] = resolved
            }
        }
        commanderCardCache = updated
    }

    public func resolveCards(forCardIds cardIds: [Int]) async -> [ResolvedSeenCard] {
        var list: [ResolvedSeenCard] = []
        for grpId in cardIds {
            let info = await cardService.resolveCard(grpId)
            list.append(ResolvedSeenCard(grpId: grpId, quantity: 1, cardInfo: info))
        }
        return sortDeckCards(list)
    }

    public func resolveDiffCards(_ entries: [CardDiffEntry]) async -> [ResolvedDiffCard] {
        var list: [ResolvedDiffCard] = []
        for entry in entries {
            let info = await cardService.resolveCard(entry.grpId)
            list.append(ResolvedDiffCard(
                section: entry.section,
                grpId: entry.grpId,
                quantity: entry.quantity,
                cardInfo: info
            ))
        }
        return list.sorted {
            if $0.section != $1.section { return $0.section.rawValue < $1.section.rawValue }
            return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    public func updateMatchNotes(id: String, notes: String) async {
        try? await database.updateMatchNotes(id: id, notes: notes)
        await refreshAll()
    }

    public func deleteMatch(id: String) async {
        try? await database.deleteMatch(id: id)
        await refreshAll()
    }

    public func resolveCardsForMatch(_ match: MatchRecord) async -> [ResolvedSeenCard] {
        var list: [ResolvedSeenCard] = []
        for grpId in match.opponentSeenCardIds {
            let info = await cardService.resolveCard(grpId)
            list.append(ResolvedSeenCard(grpId: grpId, quantity: 1, cardInfo: info))
        }
        return list
    }

    public func enrichCard(_ grpId: Int) async -> CardInfo? {
        await cardService.enrichCardDetails(grpId)
    }

    public func resolveCardsForDeck(_ deck: DeckRecord) async -> (commandZone: [ResolvedSeenCard], main: [ResolvedSeenCard], sideboard: [ResolvedSeenCard]) {
        func resolve(_ entries: [CardCount]) async -> [ResolvedSeenCard] {
            var resolved: [ResolvedSeenCard] = []
            for entry in entries {
                let info = await cardService.resolveCard(entry.grpId)
                resolved.append(ResolvedSeenCard(grpId: entry.grpId, quantity: entry.quantity, cardInfo: info))
            }
            return sortDeckCards(resolved)
        }

        let cmd = await resolve(deck.commandZone)
        let main = await resolve(deck.mainDeck)
        let side = await resolve(deck.sideboard)
        return (cmd, main, side)
    }

    public func enrichCardsForDeck(_ deck: DeckRecord) async -> (commandZone: [ResolvedSeenCard], main: [ResolvedSeenCard], sideboard: [ResolvedSeenCard]) {
        func enrich(_ entries: [CardCount]) async -> [ResolvedSeenCard] {
            var resolved: [ResolvedSeenCard] = []
            for entry in entries {
                if Task.isCancelled { break }
                let cached = await cardService.getCachedCard(entry.grpId)
                let needsNetwork = (cached == nil || cached?.rulesText.isEmpty == true || cached?.imageURL.isEmpty == true)
                let info = await cardService.enrichCardDetails(entry.grpId)
                resolved.append(ResolvedSeenCard(grpId: entry.grpId, quantity: entry.quantity, cardInfo: info))
                if needsNetwork {
                    try? await Task.sleep(nanoseconds: 60_000_000)
                }
            }
            return sortDeckCards(resolved)
        }

        let cmd = await enrich(deck.commandZone)
        let main = await enrich(deck.mainDeck)
        let side = await enrich(deck.sideboard)
        return (cmd, main, side)
    }

    private func sortDeckCards(_ cards: [ResolvedSeenCard]) -> [ResolvedSeenCard] {
        cards.sorted { lhs, rhs in
            let lCmc = lhs.cardInfo?.cmc ?? 999
            let rCmc = rhs.cardInfo?.cmc ?? 999
            if lCmc != rCmc { return lCmc < rCmc }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    public func loadSampleHistory() async {
        try? await database.seedSampleData()
        await refreshAll()
    }

    public func simulateLiveMatch() async {
        try? await database.seedSampleData()
        await refreshAll()
        let sampleLog = """
        [UnityCrossThreadLogger]{"authenticateResponse":{"clientId":"local-user-1","screenName":"Planeswalker#10001"}}
        [UnityCrossThreadLogger]{"Courses":[{"InternalEventName":"Ladder","CourseDeck":{"id":"deck-mono-red","name":"Mono-Red Prowess","mainDeck":[{"cardId":91522,"quantity":4},{"cardId":91528,"quantity":4}]}}]}
        [UnityCrossThreadLogger]{"matchGameRoomStateChangedEvent":{"gameRoomInfo":{"stateType":"MatchGameRoomStateType_Playing","gameRoomConfig":{"matchId":"live-sim-\(Int(Date().timeIntervalSince1970))","eventId":"Ladder","reservedPlayers":[{"userId":"local-user-1","playerName":"Planeswalker#10001","systemSeatId":1,"teamId":1,"eventId":"Ladder"},{"userId":"opp-kaito","playerName":"Kaito#48210","systemSeatId":2,"teamId":2,"eventId":"Ladder"}]}}}}
        [UnityCrossThreadLogger]{"greToClientEvent":{"greToClientMessages":[{"type":"GREMessageType_DieRollResultsResp","systemSeatIds":[1],"dieRollResultsResp":{"playerDieRolls":[{"systemSeatId":1,"rollValue":18},{"systemSeatId":2,"rollValue":9}]}},{"type":"GREMessageType_GameStateMessage","gameStateMessage":{"turnInfo":{"turnNumber":4,"activePlayer":2},"players":[{"systemSeatNumber":1,"lifeTotal":19},{"systemSeatNumber":2,"lifeTotal":11}],"gameObjects":[{"instanceId":301,"grpId":91704,"ownerSeatId":2,"visibility":"Public"},{"instanceId":302,"grpId":91711,"ownerSeatId":2,"visibility":"Public"}]}}]}}
        """
        logWatcher.ingestRawText(sampleLog)
    }

    public func clearActiveMatchPreview() {
        activeMatch = nil
        activeOpponentSummary = nil
        activeOpponentSeenCards = []
    }

    public func importLogFile(at url: URL) async throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        let parser = MTGALogParser()
        let events = parser.feed(text: text)
        await handleLogEvents(events)
    }

    public func rescanCurrentLog() async throws {
        let path = overlaySettings.customLogPath
        let url = path.isEmpty ? ArenaPaths.defaultPlayerLogURL : URL(fileURLWithPath: path)
        try await importLogFile(at: url)
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(overlaySettings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }
}
