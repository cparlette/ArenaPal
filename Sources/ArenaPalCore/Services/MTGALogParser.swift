import Foundation

public enum LogEventOutput: Sendable {
    case localPlayerIdentified(userId: String, screenName: String)
    case deckUpdated(DeckRecord)
    case activeMatchUpdated(ActiveMatchState)
    case matchCompleted(MatchRecord)
}

/// Extracts complete JSON object payloads from mixed Unity/MTGA log text streams.
public final class LogJSONExtractor {
    private var buffer = ""
    private var braceDepth = 0
    private var inString = false
    private var isEscaped = false

    public init() {}

    public func reset() {
        buffer.removeAll(keepingCapacity: false)
        braceDepth = 0
        inString = false
        isEscaped = false
    }

    public func feed(_ chunk: String) -> [[String: Any]] {
        var objects: [[String: Any]] = []

        for ch in chunk {
            if braceDepth == 0 {
                if ch == "{" {
                    buffer = "{"
                    braceDepth = 1
                    inString = false
                    isEscaped = false
                }
                continue
            }

            buffer.append(ch)

            if inString {
                if isEscaped {
                    isEscaped = false
                } else if ch == "\\" {
                    isEscaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }

            if ch == "\"" {
                inString = true
            } else if ch == "{" {
                braceDepth += 1
            } else if ch == "}" {
                braceDepth -= 1
                if braceDepth == 0 {
                    if let data = buffer.data(using: .utf8),
                       let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        objects.append(parsed)
                    }
                    buffer.removeAll(keepingCapacity: true)
                    inString = false
                    isEscaped = false
                }
            }
        }

        // Guard against runaway non-JSON braces in malformed log lines
        if buffer.count > 4_000_000 {
            reset()
        }

        return objects
    }
}

/// Stateful parser that translates decoded MTGA JSON payloads into match, deck, and opponent events.
public final class MTGALogParser {
    private let extractor = LogJSONExtractor()

    public private(set) var localUserId: String = ""
    public private(set) var localScreenName: String = ""
    public private(set) var knownDecks: [String: DeckRecord] = [:]
    public private(set) var activeEventDeckByEventId: [String: DeckRecord] = [:]
    public private(set) var currentDeck: DeckRecord?
    public private(set) var activeMatch: ActiveMatchState?

    private var seenInstanceIds: Set<Int> = []
    private var opponentInstanceGrpIds: [Int: Int] = [:]
    private var commandZoneIds: Set<Int> = []
    private var opponentCommandInstanceIds: Set<Int> = []
    private var zoneTypeById: [Int: String] = [:]
    private var lastZoneByInstanceId: [Int: Int] = [:]
    private var recordedTurnEventKeys: Set<String> = []
    private var currentActivePlayerSeatId: Int = 0
    private var recordedCompletedMatchIds: Set<String> = []

    public init() {}

    public func reset() {
        extractor.reset()
        activeMatch = nil
        seenInstanceIds.removeAll()
        opponentInstanceGrpIds.removeAll()
        commandZoneIds.removeAll()
        opponentCommandInstanceIds.removeAll()
        zoneTypeById.removeAll()
        lastZoneByInstanceId.removeAll()
        recordedTurnEventKeys.removeAll()
        currentActivePlayerSeatId = 0
    }

    public func feed(text: String) -> [LogEventOutput] {
        let payloads = extractor.feed(text)
        var outputs: [LogEventOutput] = []
        for payload in payloads {
            for unwrapped in unwrapEnvelopes(payload) {
                outputs.append(contentsOf: processJSON(unwrapped))
            }
        }
        return outputs
    }

    /// Unwraps MTGA envelope wrappers such as `{"Payload": "{...}"}` or `{"payload": {...}}` or `{"request": "{...}"}`.
    private func unwrapEnvelopes(_ root: [String: Any], depth: Int = 0) -> [[String: Any]] {
        var results = [root]
        guard depth < 3 else { return results }

        let envelopeKeys = ["Payload", "payload", "request", "Request", "response", "Response", "data", "Data"]
        for key in envelopeKeys {
            if let nestedDict = root[key] as? [String: Any] {
                results.append(contentsOf: unwrapEnvelopes(nestedDict, depth: depth + 1))
            } else if let nestedArray = root[key] as? [[String: Any]] {
                for item in nestedArray {
                    results.append(contentsOf: unwrapEnvelopes(item, depth: depth + 1))
                }
            } else if let jsonString = root[key] as? String,
                      jsonString.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{"),
                      let data = jsonString.data(using: .utf8),
                      let decoded = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                results.append(contentsOf: unwrapEnvelopes(decoded, depth: depth + 1))
            } else if let jsonString = root[key] as? String,
                      jsonString.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("["),
                      let data = jsonString.data(using: .utf8),
                      let decodedArr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                for item in decodedArr {
                    results.append(contentsOf: unwrapEnvelopes(item, depth: depth + 1))
                }
            }
        }

        return results
    }

    public func processJSON(_ json: [String: Any]) -> [LogEventOutput] {
        var outputs: [LogEventOutput] = []

        // 1. Authentication / local user info
        if let auth = json["authenticateResponse"] as? [String: Any] {
            let clientId = (auth["clientId"] as? String) ?? ""
            let screenName = (auth["screenName"] as? String) ?? ""
            if !clientId.isEmpty { localUserId = clientId }
            if !screenName.isEmpty { localScreenName = screenName }
            if !localUserId.isEmpty || !localScreenName.isEmpty {
                outputs.append(.localPlayerIdentified(userId: localUserId, screenName: localScreenName))
            }
        }

        // 2. Deck Summaries / Deck Lists (DeckGetDeckListsV3, DeckGetDeckSummariesV2, DeckUpsertDeckV2)
        for deck in parseDeckCollections(json) {
            let merged = registerDeck(deck, eventName: nil, makeCurrent: false)
            outputs.append(.deckUpdated(merged))
        }

        // 3. Courses / active event decks (EventGetCoursesV2)
        if let courses = json["Courses"] as? [[String: Any]] {
            for course in courses {
                if let deck = parseCourseDeck(course) {
                    let eventName = (course["InternalEventName"] as? String) ?? ""
                    let isPlaceholder = Self.isPlaceholderDeckName(deck.name)
                    let merged = registerDeck(deck, eventName: eventName, makeCurrent: !isPlaceholder)
                    outputs.append(.deckUpdated(merged))
                }
            }
        }

        // 4. Direct DeckSubmit / EventSetDeck / Event.SetDeck payloads
        if let (deck, eventName) = parseDeckSubmission(json) {
            let merged = registerDeck(deck, eventName: eventName, makeCurrent: true)
            outputs.append(.deckUpdated(merged))
        } else if let eventName = (json["eventName"] as? String) ?? (json["EventName"] as? String) ?? (json["internalEventId"] as? String),
                  let deckId = (json["deckId"] as? String) ?? (json["DeckId"] as? String),
                  let known = knownDecks[deckId] {
            activeEventDeckByEventId[eventName] = known
            currentDeck = known
            updateActiveMatchDeckIfPlaceholder(with: known)
        }

        // 5. Match Room State Changed (match start, players, match completion)
        if let roomEvent = json["matchGameRoomStateChangedEvent"] as? [String: Any] {
            outputs.append(contentsOf: handleMatchRoomChanged(roomEvent))
        }

        // 6. GRE To Client Events (connectResp, die roll, game state, life, turns, seen cards)
        if let greEnvelope = json["greToClientEvent"] as? [String: Any],
           let messages = greEnvelope["greToClientMessages"] as? [[String: Any]] {
            outputs.append(contentsOf: handleGREMessages(messages))
        } else if let messages = json["greToClientMessages"] as? [[String: Any]] {
            outputs.append(contentsOf: handleGREMessages(messages))
        }

        return outputs
    }

    private func registerDeck(_ incoming: DeckRecord, eventName: String?, makeCurrent: Bool) -> DeckRecord {
        var deck = incoming
        if let existing = knownDecks[deck.id] {
            if Self.isPlaceholderDeckName(deck.name) && !Self.isPlaceholderDeckName(existing.name) {
                deck.name = existing.name
            }
            if deck.format.isEmpty { deck.format = existing.format }
            if deck.colors.isEmpty { deck.colors = existing.colors }
            if deck.commandZone.isEmpty { deck.commandZone = existing.commandZone }
            if deck.mainDeck.isEmpty { deck.mainDeck = existing.mainDeck }
            if deck.sideboard.isEmpty { deck.sideboard = existing.sideboard }
        }
        knownDecks[deck.id] = deck

        if let eventName, !eventName.isEmpty {
            if let existingForEvent = activeEventDeckByEventId[eventName],
               Self.isPlaceholderDeckName(deck.name),
               !Self.isPlaceholderDeckName(existingForEvent.name) {
                // Keep better-named deck unless incoming is the same deck
            } else {
                activeEventDeckByEventId[eventName] = deck
            }
        }

        if makeCurrent || currentDeck == nil {
            if !Self.isPlaceholderDeckName(deck.name) || currentDeck == nil {
                currentDeck = deck
            }
        }

        updateActiveMatchDeckIfPlaceholder(with: deck)
        return deck
    }

    private func updateActiveMatchDeckIfPlaceholder(with deck: DeckRecord) {
        guard var current = activeMatch else { return }
        let matchesDeckId = !current.deckId.isEmpty && current.deckId == deck.id
        if (matchesDeckId || current.deckId.isEmpty) && Self.isPlaceholderDeckName(current.deckName) && !Self.isPlaceholderDeckName(deck.name) {
            current.deckId = deck.id
            current.deckName = deck.name
            activeMatch = current
        }
    }

    // MARK: - Match Room Handling

    private func handleMatchRoomChanged(_ event: [String: Any]) -> [LogEventOutput] {
        guard let roomInfo = event["gameRoomInfo"] as? [String: Any] else { return [] }
        var outputs: [LogEventOutput] = []

        let config = roomInfo["gameRoomConfig"] as? [String: Any] ?? [:]
        let matchId = (config["matchId"] as? String)
            ?? (roomInfo["matchId"] as? String)
            ?? activeMatch?.matchId
            ?? ""
        guard !matchId.isEmpty else { return [] }

        let reservedPlayers = (config["reservedPlayers"] as? [[String: Any]])
            ?? (roomInfo["players"] as? [[String: Any]])
            ?? []

        if !reservedPlayers.isEmpty {
            let eventId = (reservedPlayers.first?["eventId"] as? String)
                ?? (config["eventId"] as? String)
                ?? activeMatch?.eventId
                ?? ""

            let localPlayer = findLocalPlayer(in: reservedPlayers)
            let oppPlayer = reservedPlayers.first { p in
                if let localPlayer {
                    return (p["systemSeatId"] as? Int) != (localPlayer["systemSeatId"] as? Int)
                }
                return false
            } ?? reservedPlayers.last

            let localSeat = (localPlayer?["systemSeatId"] as? Int) ?? activeMatch?.localSeatId ?? 1
            let localTeam = (localPlayer?["teamId"] as? Int) ?? localSeat
            let localName = (localPlayer?["playerName"] as? String) ?? (localScreenName.isEmpty ? "You" : localScreenName)

            let oppSeat = (oppPlayer?["systemSeatId"] as? Int) ?? (localSeat == 1 ? 2 : 1)
            let oppTeam = (oppPlayer?["teamId"] as? Int) ?? oppSeat
            let oppName = (oppPlayer?["playerName"] as? String) ?? "Opponent"
            let oppUserId = (oppPlayer?["userId"] as? String) ?? oppName

            let matchedDeck = activeEventDeckByEventId[eventId] ?? currentDeck
            let formatName = Self.humanFormatName(fromEventId: eventId)

            if activeMatch == nil || activeMatch?.matchId != matchId {
                seenInstanceIds.removeAll()
                opponentInstanceGrpIds.removeAll()
                commandZoneIds.removeAll()
                opponentCommandInstanceIds.removeAll()
                zoneTypeById.removeAll()
                lastZoneByInstanceId.removeAll()
                recordedTurnEventKeys.removeAll()
                currentActivePlayerSeatId = 0

                activeMatch = ActiveMatchState(
                    matchId: matchId,
                    eventId: eventId,
                    format: formatName,
                    deckId: matchedDeck?.id ?? "",
                    deckName: matchedDeck?.name ?? "\(formatName) Deck",
                    localPlayerName: localName,
                    localSeatId: localSeat,
                    localTeamId: localTeam,
                    opponentId: oppUserId,
                    opponentName: oppName,
                    opponentSeatId: oppSeat,
                    opponentTeamId: oppTeam,
                    onPlay: nil,
                    turnNumber: 1,
                    localLife: 20,
                    opponentLife: 20,
                    opponentSeenCardCounts: [:],
                    opponentColors: [],
                    startedAt: Date(),
                    isFinished: false,
                    result: .incomplete
                )
            } else if var current = activeMatch {
                if !eventId.isEmpty {
                    current.eventId = eventId
                    current.format = formatName
                }
                if !oppName.isEmpty { current.opponentName = oppName }
                if !oppUserId.isEmpty { current.opponentId = oppUserId }
                current.localSeatId = localSeat
                current.localTeamId = localTeam
                current.opponentSeatId = oppSeat
                current.opponentTeamId = oppTeam
                if let matchedDeck,
                   (current.deckId.isEmpty || (Self.isPlaceholderDeckName(current.deckName) && !Self.isPlaceholderDeckName(matchedDeck.name))) {
                    current.deckId = matchedDeck.id
                    current.deckName = matchedDeck.name
                }
                activeMatch = current
            }

            if let activeMatch {
                outputs.append(.activeMatchUpdated(activeMatch))
            }
        }

        // Check final match result
        if let finalResult = roomInfo["finalMatchResult"] as? [String: Any],
           let match = finalizeMatch(with: finalResult, matchId: matchId) {
            outputs.append(.matchCompleted(match))
        }

        return outputs
    }

    private func findLocalPlayer(in players: [[String: Any]]) -> [String: Any]? {
        if !localUserId.isEmpty,
           let byId = players.first(where: { ($0["userId"] as? String) == localUserId }) {
            return byId
        }
        if !localScreenName.isEmpty,
           let byName = players.first(where: { ($0["playerName"] as? String) == localScreenName }) {
            return byName
        }
        if let seat = activeMatch?.localSeatId,
           let bySeat = players.first(where: { ($0["systemSeatId"] as? Int) == seat }) {
            return bySeat
        }
        return players.first
    }

    private func finalizeMatch(with finalResult: [String: Any], matchId: String) -> MatchRecord? {
        guard !recordedCompletedMatchIds.contains(matchId) else { return nil }

        var matchState = activeMatch ?? ActiveMatchState(matchId: matchId)
        let resultList = (finalResult["resultList"] as? [[String: Any]]) ?? []

        // Tally individual game results in Best-of-3 if present
        var localGamesWon = 0
        var oppGamesWon = 0
        for item in resultList {
            let scope = (item["scope"] as? String) ?? ""
            if scope.contains("Game"), let winTeam = item["winningTeamId"] as? Int {
                if winTeam == matchState.localTeamId {
                    localGamesWon += 1
                } else {
                    oppGamesWon += 1
                }
            }
        }

        let matchEntry = resultList.last(where: { (($0["scope"] as? String) ?? "").contains("Match") })
        let winningTeamId = (finalResult["winningTeamId"] as? Int)
            ?? (matchEntry?["winningTeamId"] as? Int)
            ?? (resultList.last?["winningTeamId"] as? Int)

        let outcome: MatchResult
        if let winningTeamId {
            outcome = (winningTeamId == matchState.localTeamId) ? .win : .loss
        } else {
            let reason = ((finalResult["winningReason"] as? String) ?? "").lowercased()
            outcome = reason.contains("draw") ? .draw : .incomplete
        }

        if localGamesWon == 0 && oppGamesWon == 0 {
            if outcome == .win { localGamesWon = 1 }
            else if outcome == .loss { oppGamesWon = 1 }
        }

        let now = Date()
        let duration = max(0, now.timeIntervalSince(matchState.startedAt))

        matchState.isFinished = true
        matchState.result = outcome
        activeMatch = matchState
        recordedCompletedMatchIds.insert(matchId)

        let seenIds = Array(matchState.opponentSeenCardCounts.keys).sorted()
        return MatchRecord(
            id: matchId,
            eventId: matchState.eventId,
            format: matchState.format,
            deckId: matchState.deckId,
            deckName: matchState.deckName,
            opponentId: matchState.opponentId,
            opponentName: matchState.opponentName,
            playerSeatId: matchState.localSeatId,
            onPlay: matchState.onPlay,
            result: outcome,
            winningTeamId: winningTeamId,
            gamesWon: localGamesWon,
            gamesLost: oppGamesWon,
            turnCount: matchState.turnNumber,
            durationSeconds: duration,
            startedAt: matchState.startedAt,
            endedAt: now,
            opponentColors: matchState.opponentColors,
            opponentCommanderCardIds: matchState.opponentCommanderCardIds,
            opponentSeenCardIds: seenIds,
            turnEvents: matchState.turnEvents,
            notes: ""
        )
    }

    // MARK: - GRE Message Handling

    private func handleGREMessages(_ messages: [[String: Any]]) -> [LogEventOutput] {
        var outputs: [LogEventOutput] = []
        var updatedMatch = false

        for msg in messages {
            if let seatIds = msg["systemSeatIds"] as? [Int], let mySeat = seatIds.first {
                if var current = activeMatch, current.localSeatId != mySeat {
                    current.localSeatId = mySeat
                    current.localTeamId = mySeat
                    current.opponentSeatId = (mySeat == 1) ? 2 : 1
                    current.opponentTeamId = current.opponentSeatId
                    activeMatch = current
                    updatedMatch = true
                }
            }

            let type = (msg["type"] as? String) ?? ""

            if type == "GREMessageType_ConnectResp",
               let connectResp = msg["connectResp"] as? [String: Any],
               let deckMsg = connectResp["deckMessage"] as? [String: Any],
               let deckCards = deckMsg["deckCards"] as? [Int],
               !deckCards.isEmpty {
                let grouped = Dictionary(grouping: deckCards, by: { $0 })
                    .map { CardCount(grpId: $0.key, quantity: $0.value.count) }
                    .sorted { $0.grpId < $1.grpId }

                // Try matching these deck cards against knownDecks if activeMatch lacks a named deck
                if let matched = matchDeckByCards(Set(deckCards)) {
                    if var current = activeMatch,
                       (current.deckId.isEmpty || Self.isPlaceholderDeckName(current.deckName)) {
                        current.deckId = matched.id
                        current.deckName = matched.name
                        activeMatch = current
                        updatedMatch = true
                    }
                    if currentDeck == nil || Self.isPlaceholderDeckName(currentDeck?.name ?? "") {
                        currentDeck = matched
                    }
                } else if currentDeck == nil {
                    let fallbackDeck = DeckRecord(
                        id: "gre-deck-\(activeMatch?.eventId ?? "live")",
                        name: activeMatch?.deckName ?? "Live Deck",
                        format: activeMatch?.format ?? "Constructed",
                        mainDeck: grouped
                    )
                    currentDeck = fallbackDeck
                    outputs.append(.deckUpdated(fallbackDeck))
                }
            }

            if type == "GREMessageType_DieRollResultsResp",
               let dieResp = msg["dieRollResultsResp"] as? [String: Any],
               let rolls = dieResp["playerDieRolls"] as? [[String: Any]],
               var current = activeMatch {
                let sorted = rolls.sorted { ($0["rollValue"] as? Int ?? 0) > ($1["rollValue"] as? Int ?? 0) }
                if let winnerSeat = sorted.first?["systemSeatId"] as? Int {
                    current.onPlay = (winnerSeat == current.localSeatId)
                    activeMatch = current
                    updatedMatch = true
                }
            }

            if type == "GREMessageType_GameStateMessage",
               let gsm = msg["gameStateMessage"] as? [String: Any] {
                if applyGameStateMessage(gsm) {
                    updatedMatch = true
                }
            }
        }

        if updatedMatch, let activeMatch {
            outputs.append(.activeMatchUpdated(activeMatch))
        }
        return outputs
    }

    private func matchDeckByCards(_ cardIds: Set<Int>) -> DeckRecord? {
        guard !cardIds.isEmpty else { return nil }
        var bestDeck: DeckRecord?
        var bestOverlap = 0
        for deck in knownDecks.values where !Self.isPlaceholderDeckName(deck.name) && !deck.mainDeck.isEmpty {
            let deckSet = Set(deck.mainDeck.map(\.grpId))
            let overlap = deckSet.intersection(cardIds).count
            if overlap > bestOverlap && Double(overlap) / Double(max(1, deckSet.count)) >= 0.7 {
                bestOverlap = overlap
                bestDeck = deck
            }
        }
        return bestDeck
    }

    private func applyGameStateMessage(_ gsm: [String: Any]) -> Bool {
        guard var current = activeMatch else { return false }
        var changed = false

        if let turnInfo = gsm["turnInfo"] as? [String: Any] {
            if let activePlayer = turnInfo["activePlayer"] as? Int, activePlayer > 0 {
                currentActivePlayerSeatId = activePlayer
            }
            if let turnNumber = turnInfo["turnNumber"] as? Int, turnNumber > 0 {
                if current.turnNumber != turnNumber {
                    current.turnNumber = turnNumber
                    changed = true
                }
                if turnNumber == 1, current.onPlay == nil, let activePlayer = turnInfo["activePlayer"] as? Int {
                    current.onPlay = (activePlayer == current.localSeatId)
                    changed = true
                }
            }
        }

        let activeSeat = currentActivePlayerSeatId > 0 ? currentActivePlayerSeatId : current.localSeatId

        if let players = gsm["players"] as? [[String: Any]] {
            for p in players {
                guard let seat = (p["systemSeatNumber"] as? Int) ?? (p["controllerSeatId"] as? Int),
                      let life = p["lifeTotal"] as? Int else { continue }
                if seat == current.localSeatId && current.localLife != life {
                    let prev = current.localLife
                    current.localLife = life
                    current.turnEvents.append(TurnEvent(
                        turnNumber: current.turnNumber,
                        activePlayerSeatId: activeSeat,
                        actorSeatId: seat,
                        kind: .lifeChange,
                        detail: "\(prev) → \(life)"
                    ))
                    changed = true
                } else if seat == current.opponentSeatId && current.opponentLife != life {
                    let prev = current.opponentLife
                    current.opponentLife = life
                    current.turnEvents.append(TurnEvent(
                        turnNumber: current.turnNumber,
                        activePlayerSeatId: activeSeat,
                        actorSeatId: seat,
                        kind: .lifeChange,
                        detail: "\(prev) → \(life)"
                    ))
                    changed = true
                }
            }
        }

        if let zones = gsm["zones"] as? [[String: Any]] {
            for zone in zones {
                let zoneType = (zone["type"] as? String) ?? ""
                if let zoneId = zone["zoneId"] as? Int, !zoneType.isEmpty {
                    zoneTypeById[zoneId] = zoneType
                }
                if zoneType == "ZoneType_Command" || zoneType.localizedCaseInsensitiveContains("Command") {
                    if let zoneId = zone["zoneId"] as? Int {
                        commandZoneIds.insert(zoneId)
                    }
                    let owner = zone["ownerSeatId"] as? Int
                    if owner == nil || owner == current.opponentSeatId,
                       let objIds = zone["objectInstanceIds"] as? [Int] {
                        opponentCommandInstanceIds.formUnion(objIds)
                    }
                }
            }
        }

        if let gameObjects = gsm["gameObjects"] as? [[String: Any]] {
            for obj in gameObjects {
                guard let instanceId = obj["instanceId"] as? Int,
                      let grpId = obj["grpId"] as? Int,
                      grpId > 0 else { continue }
                let ownerSeat = (obj["ownerSeatId"] as? Int) ?? (obj["controllerSeatId"] as? Int) ?? 0
                let zoneId = obj["zoneId"] as? Int
                let prevZoneId = lastZoneByInstanceId[instanceId]
                if let zoneId {
                    lastZoneByInstanceId[instanceId] = zoneId
                }

                let visibility = (obj["visibility"] as? String) ?? ""
                let isHidden = visibility.localizedCaseInsensitiveContains("private") || visibility.localizedCaseInsensitiveContains("hidden")

                // Record turn events for visible cards/permanents (skip triggered/activated ability objects)
                let objType = (obj["type"] as? String) ?? ""
                let isAbilityObject = objType == "GameObjectType_Ability"
                if !isHidden && !isAbilityObject && ownerSeat > 0 {
                    let prevZoneType = prevZoneId.flatMap { zoneTypeById[$0] } ?? ""
                    let newZoneType = zoneId.flatMap { zoneTypeById[$0] } ?? ""

                    func appendCardEvent(_ kind: TurnEventKind) {
                        let key = "\(current.turnNumber):\(instanceId):\(kind.rawValue)"
                        guard !recordedTurnEventKeys.contains(key) else { return }
                        recordedTurnEventKeys.insert(key)
                        current.turnEvents.append(TurnEvent(
                            turnNumber: current.turnNumber,
                            activePlayerSeatId: activeSeat,
                            actorSeatId: ownerSeat,
                            kind: kind,
                            grpId: grpId
                        ))
                        changed = true
                    }

                    if newZoneType == "ZoneType_Stack" && prevZoneType != "ZoneType_Stack" {
                        appendCardEvent(.cast)
                    } else if newZoneType == "ZoneType_Battlefield" && prevZoneType != "ZoneType_Battlefield" && prevZoneType != "ZoneType_Stack" {
                        appendCardEvent(.played)
                    } else if newZoneType == "ZoneType_Graveyard" && (prevZoneType == "ZoneType_Battlefield" || prevZoneType == "ZoneType_Hand") {
                        appendCardEvent(.graveyard)
                    } else if newZoneType == "ZoneType_Exile" && (prevZoneType == "ZoneType_Battlefield" || prevZoneType == "ZoneType_Graveyard" || prevZoneType == "ZoneType_Stack") {
                        appendCardEvent(.exiled)
                    }

                    if (obj["attackState"] as? String) == "AttackState_Attacking" {
                        appendCardEvent(.attacked)
                    }
                }

                guard ownerSeat == current.opponentSeatId, !isHidden, !isAbilityObject else { continue }

                let isInCommandZone = zoneId.map { commandZoneIds.contains($0) } ?? false
                let isCommanderFlag = (obj["isCommander"] as? Bool) == true
                if isInCommandZone || opponentCommandInstanceIds.contains(instanceId) || isCommanderFlag {
                    opponentCommandInstanceIds.insert(instanceId)
                    if !current.opponentCommanderCardIds.contains(grpId) {
                        current.opponentCommanderCardIds.append(grpId)
                        changed = true
                    }
                }

                if !seenInstanceIds.contains(instanceId) {
                    seenInstanceIds.insert(instanceId)
                    opponentInstanceGrpIds[instanceId] = grpId
                    current.opponentSeenCardCounts[grpId, default: 0] += 1
                    changed = true
                }
            }
        }

        activeMatch = current
        return changed
    }

    // MARK: - Deck Parsing Helpers

    private func parseDeckCollections(_ json: [String: Any]) -> [DeckRecord] {
        var results: [DeckRecord] = []

        // DeckSummariesV2 / DeckGetDeckSummariesV2
        let summaryListKeys = ["DeckSummaries", "Summaries", "deckSummaries", "summaries"]
        for key in summaryListKeys {
            if let arr = json[key] as? [[String: Any]] {
                for item in arr {
                    if let deck = parseDeckSummaryDict(item) {
                        results.append(deck)
                    }
                }
            }
        }

        // DeckGetDeckListsV3
        let deckListKeys = ["deckLists", "DeckLists", "Decks", "decks"]
        for key in deckListKeys {
            if let arr = json[key] as? [[String: Any]] {
                for item in arr {
                    if let deck = parseStandaloneDeckObject(item) {
                        results.append(deck)
                    }
                }
            }
        }

        // Direct DeckUpsertDeckV2 response/request
        if let requestStr = json["request"] as? String,
           requestStr.localizedCaseInsensitiveContains("UpsertDeck"),
           let deck = parseStandaloneDeckObject(json) {
            results.append(deck)
        } else if json["mainDeck"] != nil || json["MainDeck"] != nil,
                  (json["name"] as? String) != nil || (json["Name"] as? String) != nil,
                  json["Courses"] == nil,
                  let deck = parseStandaloneDeckObject(json) {
            results.append(deck)
        }

        return results
    }

    private func parseDeckSummaryDict(_ dict: [String: Any]) -> DeckRecord? {
        let id = (dict["DeckId"] as? String) ?? (dict["deckId"] as? String) ?? (dict["id"] as? String) ?? ""
        let name = cleanDeckName((dict["Name"] as? String) ?? (dict["name"] as? String) ?? "")
        guard !id.isEmpty, !name.isEmpty else { return nil }
        let format = extractFormat(fromSummary: dict)
        return DeckRecord(id: id, name: name, format: format, updatedAt: Date())
    }

    private func parseStandaloneDeckObject(_ dict: [String: Any]) -> DeckRecord? {
        let summary = (dict["Summary"] as? [String: Any]) ?? (dict["summary"] as? [String: Any])
        let id = (summary?["DeckId"] as? String)
            ?? (summary?["id"] as? String)
            ?? (dict["DeckId"] as? String)
            ?? (dict["deckId"] as? String)
            ?? (dict["id"] as? String)
            ?? ""
        let rawName = (summary?["Name"] as? String)
            ?? (summary?["name"] as? String)
            ?? (dict["Name"] as? String)
            ?? (dict["name"] as? String)
            ?? ""
        let name = cleanDeckName(rawName)
        guard !id.isEmpty, !name.isEmpty else { return nil }

        let format = extractFormat(fromSummary: summary ?? dict)
        let cmdRaw = dict["CommandZone"] ?? dict["commandZone"] ?? dict["CommandZoneGRPIds"] ?? dict["commandZoneGRPIds"]
        let mainRaw = dict["MainDeck"] ?? dict["mainDeck"]
        let sideRaw = dict["Sideboard"] ?? dict["sideboard"]
        return DeckRecord(
            id: id,
            name: name,
            format: format,
            commandZone: parseCommandZone(cmdRaw),
            mainDeck: parseCardCounts(mainRaw),
            sideboard: parseCardCounts(sideRaw),
            updatedAt: Date()
        )
    }

    private func parseCourseDeck(_ course: [String: Any]) -> DeckRecord? {
        let courseDeck = course["CourseDeck"] as? [String: Any]
        let summary = (course["CourseDeckSummary"] as? [String: Any])
            ?? (course["DeckSummary"] as? [String: Any])
            ?? (course["Summary"] as? [String: Any])
            ?? (courseDeck?["Summary"] as? [String: Any])
            ?? (courseDeck?["summary"] as? [String: Any])

        guard courseDeck != nil || summary != nil else { return nil }

        let id = (summary?["DeckId"] as? String)
            ?? (summary?["deckId"] as? String)
            ?? (summary?["id"] as? String)
            ?? (courseDeck?["id"] as? String)
            ?? (courseDeck?["DeckId"] as? String)
            ?? (course["CourseId"] as? String)
            ?? UUID().uuidString

        let eventName = (course["InternalEventName"] as? String) ?? ""
        let format = Self.humanFormatName(fromEventId: eventName)

        let rawName = (summary?["Name"] as? String)
            ?? (summary?["name"] as? String)
            ?? (courseDeck?["name"] as? String)
            ?? (courseDeck?["Name"] as? String)
            ?? ""
        let cleaned = cleanDeckName(rawName)
        let resolvedName: String
        if !cleaned.isEmpty {
            resolvedName = cleaned
        } else if let known = knownDecks[id], !Self.isPlaceholderDeckName(known.name) {
            resolvedName = known.name
        } else {
            resolvedName = "\(format) Deck"
        }

        let cmdRaw = courseDeck?["commandZone"]
            ?? courseDeck?["CommandZone"]
            ?? courseDeck?["commandZoneGRPIds"]
            ?? courseDeck?["CommandZoneGRPIds"]
        let mainRaw = courseDeck?["mainDeck"] ?? courseDeck?["MainDeck"]
        let sideRaw = courseDeck?["sideboard"] ?? courseDeck?["Sideboard"]
        return DeckRecord(
            id: id,
            name: resolvedName,
            format: format,
            commandZone: parseCommandZone(cmdRaw),
            mainDeck: parseCardCounts(mainRaw),
            sideboard: parseCardCounts(sideRaw),
            updatedAt: Date()
        )
    }

    private func parseDeckSubmission(_ json: [String: Any]) -> (DeckRecord, String?)? {
        let candidate = (json["Deck"] as? [String: Any])
            ?? (json["deck"] as? [String: Any])
            ?? (json["deckMessage"] as? [String: Any])
        let summary = (json["Summary"] as? [String: Any])
            ?? (json["CourseDeckSummary"] as? [String: Any])
            ?? (candidate?["Summary"] as? [String: Any])

        guard candidate != nil || summary != nil else { return nil }

        let id = (summary?["DeckId"] as? String)
            ?? (summary?["id"] as? String)
            ?? (candidate?["id"] as? String)
            ?? (json["DeckId"] as? String)
            ?? (json["deckId"] as? String)
            ?? ""

        let rawName = (summary?["Name"] as? String)
            ?? (summary?["name"] as? String)
            ?? (candidate?["name"] as? String)
            ?? (candidate?["Name"] as? String)
            ?? ""
        var name = cleanDeckName(rawName)
        if name.isEmpty, !id.isEmpty, let known = knownDecks[id] {
            name = known.name
        }
        guard !name.isEmpty else { return nil }

        let finalId = id.isEmpty ? "deck-\(name)" : id
        let eventName = (json["EventName"] as? String)
            ?? (json["eventName"] as? String)
            ?? (json["InternalEventName"] as? String)
            ?? ""
        let formatSource = eventName.isEmpty ? extractFormat(fromSummary: summary ?? json) : Self.humanFormatName(fromEventId: eventName)

        let cmdRaw = candidate?["CommandZone"]
            ?? candidate?["commandZone"]
            ?? candidate?["CommandZoneGRPIds"]
            ?? candidate?["commandZoneGRPIds"]
        let mainRaw = candidate?["MainDeck"] ?? candidate?["mainDeck"]
        let sideRaw = candidate?["Sideboard"] ?? candidate?["sideboard"]
        let record = DeckRecord(
            id: finalId,
            name: name,
            format: formatSource,
            commandZone: parseCommandZone(cmdRaw),
            mainDeck: parseCardCounts(mainRaw),
            sideboard: parseCardCounts(sideRaw),
            updatedAt: Date()
        )
        return (record, eventName.isEmpty ? nil : eventName)
    }

    private func extractFormat(fromSummary dict: [String: Any]) -> String {
        if let rawFmt = (dict["Format"] as? String) ?? (dict["format"] as? String), !rawFmt.isEmpty {
            return Self.humanFormatName(fromEventId: rawFmt)
        }
        if let attrs = dict["Attributes"] as? [[String: Any]] {
            for attr in attrs {
                if (attr["name"] as? String)?.caseInsensitiveCompare("Format") == .orderedSame,
                   let val = attr["value"] as? String, !val.isEmpty {
                    return Self.humanFormatName(fromEventId: val)
                }
            }
        }
        return ""
    }

    private func cleanDeckName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "?" || Self.isPlaceholderDeckName(trimmed) {
            return ""
        }
        return trimmed
    }

    private func parseCommandZone(_ raw: Any?) -> [CardCount] {
        if let grpIds = raw as? [Int] {
            var counts: [Int: Int] = [:]
            for id in grpIds where id > 0 {
                counts[id, default: 0] += 1
            }
            return counts.map { CardCount(grpId: $0.key, quantity: $0.value) }.sorted { $0.grpId < $1.grpId }
        }
        return parseCardCounts(raw)
    }

    private func parseCardCounts(_ raw: Any?) -> [CardCount] {
        var counts: [Int: Int] = [:]
        if let items = raw as? [[String: Any]] {
            for item in items {
                let grpId = (item["cardId"] as? Int)
                    ?? (item["CardId"] as? Int)
                    ?? (item["grpId"] as? Int)
                    ?? (item["id"] as? Int)
                    ?? 0
                let qty = (item["quantity"] as? Int) ?? (item["Quantity"] as? Int) ?? 1
                if grpId > 0 && qty > 0 {
                    counts[grpId, default: 0] += qty
                }
            }
        } else if let flatInts = raw as? [Int] {
            var idx = 0
            while idx + 1 < flatInts.count {
                let grpId = flatInts[idx]
                let qty = flatInts[idx + 1]
                if grpId > 0 && qty > 0 {
                    counts[grpId, default: 0] += qty
                }
                idx += 2
            }
        }
        return counts.map { CardCount(grpId: $0.key, quantity: $0.value) }.sorted { $0.grpId < $1.grpId }
    }

    public static func isPlaceholderDeckName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty
            || trimmed == "?"
            || trimmed == "Course Deck"
            || trimmed == "Active Deck"
            || trimmed == "Unknown Deck"
            || trimmed == "Live Deck"
    }

    public static func humanFormatName(fromEventId eventId: String) -> String {
        let lower = eventId.lowercased()
        if lower.isEmpty { return "Constructed" }
        if lower.contains("premier") && lower.contains("draft") { return "Premier Draft" }
        if lower.contains("quick") && lower.contains("draft") { return "Quick Draft" }
        if lower.contains("trad") && lower.contains("draft") { return "Trad Draft" }
        if lower.contains("draft") { return "Draft" }
        if lower.contains("sealed") { return "Sealed" }
        if lower.contains("brawl") {
            if lower.contains("ladder") || lower.contains("competitive") || lower.contains("comp") || lower.contains("ranked") || lower.contains("metagame") || lower.contains("challenge") || lower.contains("bo3") || lower.contains("trad") {
                return "Competitive Brawl"
            }
            return lower.contains("standard") ? "Standard Brawl" : "Brawl"
        }
        if lower.contains("timeless") { return "Timeless" }
        if lower.contains("historic") { return "Historic" }
        if lower.contains("explorer") { return "Explorer" }
        if lower.contains("pioneer") { return "Pioneer" }
        if lower.contains("alchemy") { return "Alchemy" }
        if lower.contains("standard") || lower.contains("ladder") || lower.contains("play") {
            return "Standard"
        }
        return eventId.replacingOccurrences(of: "_", with: " ")
    }
}
