import XCTest
@testable import ArenaPalCore

final class MTGALogParserTests: XCTestCase {
    func testJSONExtractorHandlesStreamedChunksAndEscapedStrings() {
        let extractor = LogJSONExtractor()
        let part1 = "[UnityCrossThreadLogger] <== Event {\"text\":\"hello {world} \\\"quoted\\\"\",\"nested\":{\"a\":"
        let part2 = "42}}\n[UnityCrossThreadLogger] plain line\n{\"second\":true}"

        let first = extractor.feed(part1)
        XCTAssertTrue(first.isEmpty)

        let second = extractor.feed(part2)
        XCTAssertEqual(second.count, 2)
        XCTAssertEqual((second[0]["nested"] as? [String: Any])?["a"] as? Int, 42)
        XCTAssertEqual(second[1]["second"] as? Bool, true)
    }

    func testFullMatchLifecycleParsing() {
        let parser = MTGALogParser()
        let logChunk = """
        [UnityCrossThreadLogger]{"authenticateResponse":{"clientId":"user-me","screenName":"Hero#1111"}}
        [UnityCrossThreadLogger]{"Courses":[{"InternalEventName":"Premier_Draft_FDN","CourseDeck":{"id":"deck-99","name":"Boros Aggro","mainDeck":[{"cardId":91522,"quantity":3}]}}]}
        [UnityCrossThreadLogger]{"matchGameRoomStateChangedEvent":{"gameRoomInfo":{"stateType":"MatchGameRoomStateType_Playing","gameRoomConfig":{"matchId":"match-xyz","eventId":"Premier_Draft_FDN","reservedPlayers":[{"userId":"user-me","playerName":"Hero#1111","systemSeatId":1,"teamId":1,"eventId":"Premier_Draft_FDN"},{"userId":"user-opp","playerName":"Villain#9999","systemSeatId":2,"teamId":2,"eventId":"Premier_Draft_FDN"}]}}}}
        [UnityCrossThreadLogger]{"greToClientEvent":{"greToClientMessages":[{"type":"GREMessageType_DieRollResultsResp","systemSeatIds":[1],"dieRollResultsResp":{"playerDieRolls":[{"systemSeatId":1,"rollValue":19},{"systemSeatId":2,"rollValue":5}]}},{"type":"GREMessageType_GameStateMessage","gameStateMessage":{"turnInfo":{"turnNumber":3,"activePlayer":1},"players":[{"systemSeatNumber":1,"lifeTotal":18},{"systemSeatNumber":2,"lifeTotal":12}],"gameObjects":[{"instanceId":50,"grpId":91601,"ownerSeatId":2,"visibility":"Public"},{"instanceId":50,"grpId":91601,"ownerSeatId":2,"visibility":"Public"},{"instanceId":51,"grpId":91612,"ownerSeatId":2,"visibility":"Public"},{"instanceId":52,"grpId":91522,"ownerSeatId":1,"visibility":"Public"}]}}]}}
        [UnityCrossThreadLogger]{"matchGameRoomStateChangedEvent":{"gameRoomInfo":{"stateType":"MatchGameRoomStateType_MatchCompleted","gameRoomConfig":{"matchId":"match-xyz"},"finalMatchResult":{"matchId":"match-xyz","winningTeamId":1,"resultList":[{"scope":"MatchScope_Game","winningTeamId":1},{"scope":"MatchScope_Match","winningTeamId":1}]}}}}
        """

        let events = parser.feed(text: logChunk)

        let activeUpdates = events.compactMap { event -> ActiveMatchState? in
            if case .activeMatchUpdated(let state) = event { return state }
            return nil
        }
        XCTAssertFalse(activeUpdates.isEmpty)
        let latestActive = activeUpdates.last!
        XCTAssertEqual(latestActive.deckName, "Boros Aggro")
        XCTAssertEqual(latestActive.format, "Premier Draft")
        XCTAssertEqual(latestActive.opponentName, "Villain#9999")
        XCTAssertEqual(latestActive.onPlay, true)
        XCTAssertEqual(latestActive.turnNumber, 3)
        XCTAssertEqual(latestActive.localLife, 18)
        XCTAssertEqual(latestActive.opponentLife, 12)
        // Instance 50 seen twice should still count once; instance 52 belongs to local player
        XCTAssertEqual(latestActive.opponentSeenCardCounts, [91601: 1, 91612: 1])

        let completed = events.compactMap { event -> MatchRecord? in
            if case .matchCompleted(let match) = event { return match }
            return nil
        }
        XCTAssertEqual(completed.count, 1)
        let finalMatch = completed[0]
        XCTAssertEqual(finalMatch.id, "match-xyz")
        XCTAssertEqual(finalMatch.result, .win)
        XCTAssertEqual(finalMatch.gamesWon, 1)
        XCTAssertEqual(finalMatch.gamesLost, 0)
        XCTAssertEqual(finalMatch.opponentSeenCardIds, [91601, 91612])
    }

    func testParsesCourseDeckSummarySiblingAndStringifiedPayloadEnvelopes() {
        let parser = MTGALogParser()
        let logChunk = """
        [UnityCrossThreadLogger]{"Payload":"{\\"deckLists\\":[{\\"id\\":\\"deck-rakdos-1\\",\\"name\\":\\"Rakdos Midrange\\",\\"format\\":\\"Standard\\",\\"mainDeck\\":[{\\"id\\":91601,\\"quantity\\":4}]}]}"}
        [UnityCrossThreadLogger]{"Courses":[{"CourseId":"course-1","InternalEventName":"Ladder","CourseDeckSummary":{"DeckId":"deck-rakdos-1","Name":"Rakdos Midrange","Attributes":[{"name":"Format","value":"Standard"}]},"CourseDeck":{"MainDeck":[{"cardId":91601,"quantity":4}],"Sideboard":[]}},{"CourseId":"course-empty","InternalEventName":"Premier_Draft_FDN","CourseDeckSummary":{"DeckId":"draft-1","Name":"?"},"CourseDeck":{"MainDeck":[{"cardId":91522,"quantity":2}]}}]}
        [UnityCrossThreadLogger]{"matchGameRoomStateChangedEvent":{"gameRoomInfo":{"stateType":"MatchGameRoomStateType_Playing","gameRoomConfig":{"matchId":"match-course-1","eventId":"Ladder","reservedPlayers":[{"userId":"me","playerName":"Me#1","systemSeatId":1,"teamId":1,"eventId":"Ladder"},{"userId":"opp","playerName":"Opp#2","systemSeatId":2,"teamId":2,"eventId":"Ladder"}]}}}}
        """

        let events = parser.feed(text: logChunk)
        let activeUpdates = events.compactMap { event -> ActiveMatchState? in
            if case .activeMatchUpdated(let state) = event { return state }
            return nil
        }
        XCTAssertEqual(activeUpdates.last?.deckId, "deck-rakdos-1")
        XCTAssertEqual(activeUpdates.last?.deckName, "Rakdos Midrange")
        XCTAssertEqual(parser.knownDecks["deck-rakdos-1"]?.name, "Rakdos Midrange")
        XCTAssertEqual(parser.knownDecks["draft-1"]?.name, "Premier Draft Deck")
    }

    func testParsesBrawlCommanderFromCommandZone() {
        let parser = MTGALogParser()
        let logChunk = """
        [UnityCrossThreadLogger]{"Courses":[{"CourseId":"brawl-1","InternalEventName":"Historic_Brawl","CourseDeckSummary":{"DeckId":"brawl-deck-1","Name":"Atraxa Superfriends"},"CourseDeck":{"CommandZone":[{"cardId":84001,"quantity":1}],"MainDeck":[{"cardId":91601,"quantity":1}],"Sideboard":[]}}]}
        [UnityCrossThreadLogger]{"deckLists":[{"id":"brawl-deck-2","name":"Sheoldred Brawl","format":"Brawl","commandZoneGRPIds":[91601],"mainDeck":[{"id":91612,"quantity":1}]}]}
        """

        _ = parser.feed(text: logChunk)
        XCTAssertEqual(parser.knownDecks["brawl-deck-1"]?.commandZone, [CardCount(grpId: 84001, quantity: 1)])
        XCTAssertEqual(parser.knownDecks["brawl-deck-2"]?.commandZone, [CardCount(grpId: 91601, quantity: 1)])
    }

    func testDetectsOpponentCommanderFromZoneTypeCommand() {
        let parser = MTGALogParser()
        let logChunk = """
        [UnityCrossThreadLogger]{"authenticateResponse":{"clientId":"user-me","screenName":"Hero#1111"}}
        [UnityCrossThreadLogger]{"matchGameRoomStateChangedEvent":{"gameRoomInfo":{"stateType":"MatchGameRoomStateType_Playing","gameRoomConfig":{"matchId":"brawl-match-1","eventId":"Historic_Brawl","reservedPlayers":[{"userId":"user-me","playerName":"Hero#1111","systemSeatId":1,"teamId":1,"eventId":"Historic_Brawl"},{"userId":"user-opp","playerName":"BrawlFoe#2222","systemSeatId":2,"teamId":2,"eventId":"Historic_Brawl"}]}}}}
        [UnityCrossThreadLogger]{"greToClientEvent":{"greToClientMessages":[{"type":"GREMessageType_GameStateMessage","systemSeatIds":[1],"gameStateMessage":{"turnInfo":{"turnNumber":1,"activePlayer":1},"zones":[{"zoneId":31,"type":"ZoneType_Command","ownerSeatId":2,"objectInstanceIds":[901]}],"gameObjects":[{"instanceId":901,"grpId":84001,"ownerSeatId":2,"zoneId":31,"visibility":"Public"},{"instanceId":902,"grpId":91612,"ownerSeatId":2,"zoneId":20,"visibility":"Public"}]}}]}}
        [UnityCrossThreadLogger]{"matchGameRoomStateChangedEvent":{"gameRoomInfo":{"stateType":"MatchGameRoomStateType_MatchCompleted","gameRoomConfig":{"matchId":"brawl-match-1"},"finalMatchResult":{"matchId":"brawl-match-1","winningTeamId":1,"resultList":[{"scope":"MatchScope_Match","winningTeamId":1}]}}}}
        """

        let events = parser.feed(text: logChunk)
        let completed = events.compactMap { event -> MatchRecord? in
            if case .matchCompleted(let match) = event { return match }
            return nil
        }
        XCTAssertEqual(completed.count, 1)
        XCTAssertEqual(completed[0].opponentCommanderCardIds, [84001])
        XCTAssertEqual(completed[0].opponentSeenCardIds, [84001, 91612])
    }

    func testDistinguishesBrawlStandardBrawlAndCompetitiveBrawl() {
        XCTAssertEqual(MTGALogParser.humanFormatName(fromEventId: "Historic_Brawl"), "Brawl")
        XCTAssertEqual(MTGALogParser.humanFormatName(fromEventId: "Play_Brawl_Historic"), "Brawl")
        XCTAssertEqual(MTGALogParser.humanFormatName(fromEventId: "Standard_Brawl"), "Standard Brawl")
        XCTAssertEqual(MTGALogParser.humanFormatName(fromEventId: "Brawl_Ladder"), "Competitive Brawl")
        XCTAssertEqual(MTGALogParser.humanFormatName(fromEventId: "Competitive_Brawl"), "Competitive Brawl")
        XCTAssertEqual(MTGALogParser.humanFormatName(fromEventId: "Brawl_Metagame_Challenge"), "Competitive Brawl")
        XCTAssertEqual(MTGALogParser.humanFormatName(fromEventId: "Brawl_Ranked"), "Competitive Brawl")
    }

    func testTracksPerTurnEventsAndLifeChanges() {
        let parser = MTGALogParser()
        let logChunk = """
        [UnityCrossThreadLogger]{"authenticateResponse":{"clientId":"user-me","screenName":"Hero#1111"}}
        [UnityCrossThreadLogger]{"matchGameRoomStateChangedEvent":{"gameRoomInfo":{"stateType":"MatchGameRoomStateType_Playing","gameRoomConfig":{"matchId":"turn-match-1","eventId":"Ladder","reservedPlayers":[{"userId":"user-me","playerName":"Hero#1111","systemSeatId":1,"teamId":1,"eventId":"Ladder"},{"userId":"user-opp","playerName":"Villain#2222","systemSeatId":2,"teamId":2,"eventId":"Ladder"}]}}}}
        [UnityCrossThreadLogger]{"greToClientEvent":{"greToClientMessages":[{"type":"GREMessageType_GameStateMessage","systemSeatIds":[1],"gameStateMessage":{"turnInfo":{"turnNumber":1,"activePlayer":1},"zones":[{"zoneId":10,"type":"ZoneType_Hand","ownerSeatId":1},{"zoneId":11,"type":"ZoneType_Battlefield","ownerSeatId":1},{"zoneId":12,"type":"ZoneType_Stack","ownerSeatId":1},{"zoneId":20,"type":"ZoneType_Hand","ownerSeatId":2},{"zoneId":21,"type":"ZoneType_Battlefield","ownerSeatId":2}],"gameObjects":[{"instanceId":101,"grpId":91522,"ownerSeatId":1,"zoneId":10,"visibility":"Public"},{"instanceId":102,"grpId":91522,"ownerSeatId":1,"zoneId":12,"visibility":"Public"}]}},{"type":"GREMessageType_GameStateMessage","systemSeatIds":[1],"gameStateMessage":{"turnInfo":{"turnNumber":1,"activePlayer":1},"players":[{"systemSeatNumber":1,"lifeTotal":20},{"systemSeatNumber":2,"lifeTotal":19}],"gameObjects":[{"instanceId":101,"grpId":91522,"ownerSeatId":1,"zoneId":11,"visibility":"Public","attackState":"AttackState_Attacking"}]}},{"type":"GREMessageType_GameStateMessage","systemSeatIds":[1],"gameStateMessage":{"turnInfo":{"turnNumber":2,"activePlayer":2},"gameObjects":[{"instanceId":201,"grpId":91612,"ownerSeatId":2,"zoneId":21,"visibility":"Public"}]}}]}}
        [UnityCrossThreadLogger]{"matchGameRoomStateChangedEvent":{"gameRoomInfo":{"stateType":"MatchGameRoomStateType_MatchCompleted","gameRoomConfig":{"matchId":"turn-match-1"},"finalMatchResult":{"matchId":"turn-match-1","winningTeamId":1,"resultList":[{"scope":"MatchScope_Match","winningTeamId":1}]}}}}
        """

        let events = parser.feed(text: logChunk)
        let completed = events.compactMap { event -> MatchRecord? in
            if case .matchCompleted(let match) = event { return match }
            return nil
        }
        XCTAssertEqual(completed.count, 1)
        let turnEvents = completed[0].turnEvents
        XCTAssertTrue(turnEvents.contains(where: { $0.turnNumber == 1 && $0.kind == .cast && $0.grpId == 91522 && $0.actorSeatId == 1 }))
        XCTAssertTrue(turnEvents.contains(where: { $0.turnNumber == 1 && $0.kind == .played && $0.grpId == 91522 && $0.actorSeatId == 1 }))
        XCTAssertTrue(turnEvents.contains(where: { $0.turnNumber == 1 && $0.kind == .attacked && $0.grpId == 91522 && $0.actorSeatId == 1 }))
        XCTAssertTrue(turnEvents.contains(where: { $0.turnNumber == 1 && $0.kind == .lifeChange && $0.detail == "20 → 19" && $0.actorSeatId == 2 }))
        XCTAssertTrue(turnEvents.contains(where: { $0.turnNumber == 2 && $0.kind == .played && $0.grpId == 91612 && $0.actorSeatId == 2 && $0.activePlayerSeatId == 2 }))
    }

    func testIgnoresAbilityObjectsForOpponentSeenCards() {
        let parser = MTGALogParser()
        let logChunk = """
        [UnityCrossThreadLogger]{"authenticateResponse":{"clientId":"user-me","screenName":"Hero#1111"}}
        [UnityCrossThreadLogger]{"matchGameRoomStateChangedEvent":{"gameRoomInfo":{"stateType":"MatchGameRoomStateType_Playing","gameRoomConfig":{"matchId":"ability-match-1","eventId":"Play_Brawl_Historic","reservedPlayers":[{"userId":"user-me","playerName":"Hero#1111","systemSeatId":1,"teamId":1,"eventId":"Play_Brawl_Historic"},{"userId":"user-opp","playerName":"XxTiredDefeatedxX","systemSeatId":2,"teamId":2,"eventId":"Play_Brawl_Historic"}]}}}}
        [UnityCrossThreadLogger]{"greToClientEvent":{"greToClientMessages":[{"type":"GREMessageType_GameStateMessage","systemSeatIds":[1],"gameStateMessage":{"zones":[{"zoneId":21,"type":"ZoneType_Battlefield","ownerSeatId":2},{"zoneId":22,"type":"ZoneType_Stack","ownerSeatId":2}],"gameObjects":[{"instanceId":301,"grpId":75865,"type":"GameObjectType_Card","ownerSeatId":2,"zoneId":21,"visibility":"Public"},{"instanceId":302,"grpId":76575,"type":"GameObjectType_Ability","ownerSeatId":2,"zoneId":22,"visibility":"Public"}]}}]}}
        [UnityCrossThreadLogger]{"matchGameRoomStateChangedEvent":{"gameRoomInfo":{"stateType":"MatchGameRoomStateType_MatchCompleted","gameRoomConfig":{"matchId":"ability-match-1"},"finalMatchResult":{"matchId":"ability-match-1","winningTeamId":1,"resultList":[{"scope":"MatchScope_Match","winningTeamId":1}]}}}}
        """

        let events = parser.feed(text: logChunk)
        let completed = events.compactMap { event -> MatchRecord? in
            if case .matchCompleted(let match) = event { return match }
            return nil
        }
        XCTAssertEqual(completed.count, 1)
        XCTAssertEqual(completed[0].opponentSeenCardIds, [75865])
        XCTAssertFalse(completed[0].opponentSeenCardIds.contains(76575))
    }

    func testLogArchiverAppendsDeduplicatesAndMarksRotation() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("arenapal-logarchive-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("Player.log")
        let archiveDir = tempDir.appendingPathComponent("logs", isDirectory: true)
        let cal = Calendar(identifier: .gregorian)
        let testDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 12))!

        let firstChunk = Data("line1\nline2\n".utf8)
        try firstChunk.write(to: sourceURL)

        let archiver = LogArchiver(archiveDirectoryURL: archiveDir)
        archiver.archiveBytes(firstChunk, from: sourceURL, chunkStartOffset: 0, date: testDate)

        // Re-feeding overlapping bytes from the same session should deduplicate
        let combined = Data("line1\nline2\nline3\n".utf8)
        try combined.write(to: sourceURL)
        archiver.archiveBytes(combined, from: sourceURL, chunkStartOffset: 0, date: testDate)

        // Rotation writes a boundary marker and clears dedup state
        archiver.recordRotation(reason: "Player.log rotated", date: testDate)
        let nextSession = Data("newsession1\n".utf8)
        try nextSession.write(to: sourceURL)
        archiver.archiveBytes(nextSession, from: sourceURL, chunkStartOffset: 0, date: testDate)

        let archiveFile = archiveDir.appendingPathComponent("Player-2026-12-27.log")
        let archivedText = try String(contentsOf: archiveFile, encoding: .utf8)
        XCTAssertTrue(archivedText.hasPrefix("line1\nline2\nline3\n"))
        XCTAssertTrue(archivedText.contains("ArenaPal: Player.log rotated"))
        XCTAssertTrue(archivedText.hasSuffix("newsession1\n"))
        XCTAssertEqual(archivedText.components(separatedBy: "line1").count - 1, 1)

        let summary = archiver.fetchSummary()
        XCTAssertEqual(summary.fileCount, 1)
        XCTAssertGreaterThan(summary.totalSizeBytes, 0)
    }
}
