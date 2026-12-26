import XCTest
@testable import ArenaPalCore

final class DatabaseManagerTests: XCTestCase {
    func testMatchAndOpponentCRUDAndStats() async throws {
        let db = try DatabaseManager(databaseURL: nil)

        let opp = OpponentRecord(
            id: "opp-1",
            displayName: "JaceBeleren#1234",
            notes: "Plays Esper Control",
            tags: ["Control"]
        )
        try await db.upsertOpponent(opp)

        let m1 = MatchRecord(
            id: "m-1",
            eventId: "Ladder",
            format: "Standard",
            deckId: "d-1",
            deckName: "Mono-Red",
            opponentId: "opp-1",
            opponentName: "JaceBeleren#1234",
            playerSeatId: 1,
            onPlay: true,
            result: .win,
            winningTeamId: 1,
            gamesWon: 1,
            gamesLost: 0,
            turnCount: 6,
            durationSeconds: 210,
            startedAt: Date().addingTimeInterval(-300),
            endedAt: Date().addingTimeInterval(-90),
            opponentColors: [.white, .blue, .black],
            opponentSeenCardIds: [91704]
        )
        let m2 = MatchRecord(
            id: "m-2",
            eventId: "Ladder",
            format: "Standard",
            deckId: "d-1",
            deckName: "Mono-Red",
            opponentId: "opp-1",
            opponentName: "JaceBeleren#1234",
            playerSeatId: 2,
            onPlay: false,
            result: .loss,
            winningTeamId: 1,
            gamesWon: 0,
            gamesLost: 1,
            turnCount: 8,
            durationSeconds: 320,
            startedAt: Date().addingTimeInterval(-600),
            endedAt: Date().addingTimeInterval(-280),
            opponentColors: [.blue, .black],
            opponentSeenCardIds: [91612]
        )

        try await db.upsertMatch(m1)
        try await db.upsertMatch(m2)

        let stats = try await db.computeDashboardStats()
        XCTAssertEqual(stats.totalMatches, 2)
        XCTAssertEqual(stats.wins, 1)
        XCTAssertEqual(stats.losses, 1)
        XCTAssertEqual(stats.winRate, 0.5, accuracy: 0.001)
        XCTAssertEqual(stats.playWins, 1)
        XCTAssertEqual(stats.drawLosses, 1)
        XCTAssertEqual(stats.currentStreak, 1)
        XCTAssertEqual(stats.uniqueOpponents, 1)

        let oppSummary = try await db.fetchOpponentSummary(id: "opp-1")
        XCTAssertNotNil(oppSummary)
        XCTAssertEqual(oppSummary?.wins, 1)
        XCTAssertEqual(oppSummary?.losses, 1)
        XCTAssertEqual(oppSummary?.opponent.notes, "Plays Esper Control")

        try await db.updateOpponentNotes(id: "opp-1", notes: "Updated note", tags: ["Control", "Rival"])
        let updated = try await db.fetchOpponent(id: "opp-1")
        XCTAssertEqual(updated?.notes, "Updated note")
        XCTAssertEqual(updated?.tags, ["Control", "Rival"])
    }

    func testSampleDataSeeding() async throws {
        let db = try DatabaseManager(databaseURL: nil)
        try await db.seedSampleData()

        let stats = try await db.computeDashboardStats()
        XCTAssertEqual(stats.totalMatches, 4)
        XCTAssertEqual(stats.wins, 3)
        XCTAssertEqual(stats.losses, 1)
        XCTAssertEqual(stats.uniqueOpponents, 3)

        let decks = try await db.computeDeckSummaries()
        XCTAssertEqual(decks.count, 3)
        let card = try await db.fetchCard(grpId: 91601)
        XCTAssertEqual(card?.name, "Sheoldred, the Apocalypse")
    }

    func testPlaceholderDeckNameBackfillAndProtection() async throws {
        let db = try DatabaseManager(databaseURL: nil)

        try await db.upsertDeck(DeckRecord(id: "d-real", name: "Course Deck", format: "Standard"))
        try await db.upsertMatch(MatchRecord(
            id: "m-backfill",
            format: "Standard",
            deckId: "d-real",
            deckName: "Course Deck",
            opponentId: "opp-1",
            opponentName: "Opp#1",
            result: .win
        ))

        // Upserting the real deck name should backfill the match and deck
        try await db.upsertDeck(DeckRecord(id: "d-real", name: "Dimir Midrange", format: "Standard"))
        // Attempting to overwrite with a placeholder should be ignored
        try await db.upsertDeck(DeckRecord(id: "d-real", name: "Course Deck", format: "Standard"))

        let decks = try await db.computeDeckSummaries()
        XCTAssertEqual(decks.first?.name, "Dimir Midrange")
        let matches = try await db.fetchMatches()
        XCTAssertEqual(matches.first?.deckName, "Dimir Midrange")
    }

    func testOpponentMultipleDecksTrackingAndPerDeckStats() async throws {
        let db = try DatabaseManager(databaseURL: nil)

        // Match 1: Opponent plays Azorius Control (cards 91704, 91711)
        try await db.upsertMatch(MatchRecord(
            id: "od-1",
            format: "Standard",
            deckId: "my-deck",
            deckName: "Mono-Red",
            opponentId: "opp-multi",
            opponentName: "MultiDeck#100",
            onPlay: true,
            result: .win,
            opponentColors: [.white, .blue],
            opponentSeenCardIds: [91704, 91711]
        ))

        // Match 2: Same opponent plays Azorius again (shares 91704, 91711 + sees 91720) -> should merge
        try await db.upsertMatch(MatchRecord(
            id: "od-2",
            format: "Standard",
            deckId: "my-deck",
            deckName: "Mono-Red",
            opponentId: "opp-multi",
            opponentName: "MultiDeck#100",
            onPlay: false,
            result: .loss,
            opponentColors: [.white, .blue],
            opponentSeenCardIds: [91704, 91711, 91720]
        ))

        // Match 3: Same opponent switches to Mono-Red (cards 91522, 91528) -> should create 2nd deck
        try await db.upsertMatch(MatchRecord(
            id: "od-3",
            format: "Standard",
            deckId: "my-deck",
            deckName: "Mono-Red",
            opponentId: "opp-multi",
            opponentName: "MultiDeck#100",
            onPlay: true,
            result: .win,
            opponentColors: [.red],
            opponentSeenCardIds: [91522, 91528]
        ))

        let summary = try await db.fetchOpponentSummary(id: "opp-multi")
        XCTAssertNotNil(summary)
        XCTAssertEqual(summary?.deckCount, 2)
        XCTAssertEqual(summary?.wins, 2)
        XCTAssertEqual(summary?.losses, 1)
        XCTAssertEqual(summary?.playWins, 2)
        XCTAssertEqual(summary?.drawLosses, 1)

        let azoriusDeck = summary?.decks.first { $0.deck.colors == [.white, .blue] }
        let redDeck = summary?.decks.first { $0.deck.colors == [.red] }
        XCTAssertEqual(azoriusDeck?.deck.name, "Azorius (Standard)")
        XCTAssertEqual(azoriusDeck?.wins, 1)
        XCTAssertEqual(azoriusDeck?.losses, 1)
        XCTAssertEqual(azoriusDeck?.deck.seenCardIds, [91704, 91711, 91720])

        XCTAssertEqual(redDeck?.deck.name, "Mono-Red (Standard)")
        XCTAssertEqual(redDeck?.wins, 1)
        XCTAssertEqual(redDeck?.losses, 0)

        // Rename deck & add notes
        try await db.updateOpponentDeck(id: azoriusDeck!.id, name: "Kaito Control", notes: "4x Sunfall")
        let updatedSummary = try await db.fetchOpponentSummary(id: "opp-multi")
        XCTAssertEqual(updatedSummary?.decks.first(where: { $0.id == azoriusDeck?.id })?.deck.name, "Kaito Control")
        XCTAssertEqual(updatedSummary?.decks.first(where: { $0.id == azoriusDeck?.id })?.deck.notes, "4x Sunfall")
    }

    func testOpponentDeckNamedAfterCommanderAndSplitByCommander() async throws {
        let db = try DatabaseManager(databaseURL: nil)
        try await db.upsertCards([
            CardInfo(grpId: 84001, name: "Atraxa, Grand Unifier", colors: [.white, .blue, .black, .green]),
            CardInfo(grpId: 91601, name: "Sheoldred, the Apocalypse", colors: [.black])
        ])

        try await db.upsertMatch(MatchRecord(
            id: "cmd-m1",
            format: "Brawl",
            deckId: "my-brawl",
            deckName: "My Brawl",
            opponentId: "opp-brawl",
            opponentName: "BrawlPlayer#1",
            result: .win,
            opponentColors: [.white, .blue, .black, .green],
            opponentCommanderCardIds: [84001],
            opponentSeenCardIds: [84001, 91704]
        ))

        try await db.upsertMatch(MatchRecord(
            id: "cmd-m2",
            format: "Brawl",
            deckId: "my-brawl",
            deckName: "My Brawl",
            opponentId: "opp-brawl",
            opponentName: "BrawlPlayer#1",
            result: .loss,
            opponentColors: [.black],
            opponentCommanderCardIds: [91601],
            opponentSeenCardIds: [91601, 91612]
        ))

        let summary = try await db.fetchOpponentSummary(id: "opp-brawl")
        XCTAssertEqual(summary?.deckCount, 2)
        let names = Set(summary?.decks.map(\.deck.name) ?? [])
        XCTAssertTrue(names.contains("Atraxa, Grand Unifier"))
        XCTAssertTrue(names.contains("Sheoldred, the Apocalypse"))
    }

    func testDeckVersioningTracksAddedAndRemovedCards() async throws {
        let db = try DatabaseManager(databaseURL: nil)

        let v1 = DeckRecord(
            id: "deck-ver-1",
            name: "Izzet Spells",
            format: "Standard",
            commandZone: [],
            mainDeck: [CardCount(grpId: 1001, quantity: 4), CardCount(grpId: 1002, quantity: 2)],
            sideboard: [CardCount(grpId: 2001, quantity: 2)]
        )
        try await db.upsertDeck(v1)
        // Re-upserting identical list should not create a new version
        try await db.upsertDeck(v1)

        var versions = try await db.fetchDeckVersions(deckId: "deck-ver-1")
        XCTAssertEqual(versions.count, 1)
        XCTAssertEqual(versions[0].versionNumber, 1)
        XCTAssertTrue(versions[0].addedCards.isEmpty)
        XCTAssertTrue(versions[0].removedCards.isEmpty)

        // Modify mainDeck and sideboard:
        // 1001: 4 -> 2 (-2), 1002: 2 -> 0 (-2), 1003: 0 -> 4 (+4), sideboard 2001: 2 -> 1 (-1), 2002: 0 -> 1 (+1)
        let v2 = DeckRecord(
            id: "deck-ver-1",
            name: "Izzet Spells",
            format: "Standard",
            commandZone: [],
            mainDeck: [CardCount(grpId: 1001, quantity: 2), CardCount(grpId: 1003, quantity: 4)],
            sideboard: [CardCount(grpId: 2001, quantity: 1), CardCount(grpId: 2002, quantity: 1)]
        )
        try await db.upsertDeck(v2)

        versions = try await db.fetchDeckVersions(deckId: "deck-ver-1")
        XCTAssertEqual(versions.count, 2)
        let latest = versions[0]
        XCTAssertEqual(latest.versionNumber, 2)
        XCTAssertEqual(latest.addedCards, [
            CardDiffEntry(section: .main, grpId: 1003, quantity: 4),
            CardDiffEntry(section: .sideboard, grpId: 2002, quantity: 1)
        ])
        XCTAssertEqual(latest.removedCards, [
            CardDiffEntry(section: .main, grpId: 1001, quantity: 2),
            CardDiffEntry(section: .main, grpId: 1002, quantity: 2),
            CardDiffEntry(section: .sideboard, grpId: 2001, quantity: 1)
        ])
    }

    func testDailyStatsAggregation() async throws {
        let db = try DatabaseManager(databaseURL: nil)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!

        try await db.upsertMatch(MatchRecord(
            id: "day-m1",
            format: "Standard",
            deckId: "d1",
            deckName: "Deck 1",
            opponentId: "o1",
            opponentName: "Opp 1",
            onPlay: true,
            result: .win,
            durationSeconds: 300,
            startedAt: yesterday.addingTimeInterval(3600)
        ))
        try await db.upsertMatch(MatchRecord(
            id: "day-m2",
            format: "Standard",
            deckId: "d1",
            deckName: "Deck 1",
            opponentId: "o1",
            opponentName: "Opp 1",
            onPlay: false,
            result: .loss,
            durationSeconds: 420,
            startedAt: today.addingTimeInterval(3600)
        ))
        try await db.upsertMatch(MatchRecord(
            id: "day-m3",
            format: "Standard",
            deckId: "d1",
            deckName: "Deck 1",
            opponentId: "o2",
            opponentName: "Opp 2",
            onPlay: true,
            result: .win,
            durationSeconds: 180,
            startedAt: today.addingTimeInterval(7200)
        ))

        let stats = try await db.computeDashboardStats()
        XCTAssertEqual(stats.dailyStats.count, 2)
        XCTAssertEqual(stats.dailyStats[0].day, yesterday)
        XCTAssertEqual(stats.dailyStats[0].wins, 1)
        XCTAssertEqual(stats.dailyStats[0].losses, 0)
        XCTAssertEqual(stats.dailyStats[0].totalDurationSeconds, 300, accuracy: 0.1)

        XCTAssertEqual(stats.dailyStats[1].day, today)
        XCTAssertEqual(stats.dailyStats[1].wins, 1)
        XCTAssertEqual(stats.dailyStats[1].losses, 1)
        XCTAssertEqual(stats.dailyStats[1].winRate, 0.5, accuracy: 0.001)
        XCTAssertEqual(stats.dailyStats[1].playWinRate ?? -1, 1.0, accuracy: 0.001)
        XCTAssertEqual(stats.dailyStats[1].drawWinRate ?? -1, 0.0, accuracy: 0.001)
        XCTAssertEqual(stats.dailyStats[1].totalDurationSeconds, 600, accuracy: 0.1)
    }

    func testLongestWinAndLossStreaks() async throws {
        let db = try DatabaseManager(databaseURL: nil)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        // Sequence in chronological order: W, W, W, L, L, W, L, L, L, L
        let outcomes: [MatchResult] = [.win, .win, .win, .loss, .loss, .win, .loss, .loss, .loss, .loss]
        for (idx, result) in outcomes.enumerated() {
            try await db.upsertMatch(MatchRecord(
                id: "streak-\(idx)",
                format: "Standard",
                deckId: "d1",
                deckName: "Deck 1",
                opponentId: "o1",
                opponentName: "Opp 1",
                result: result,
                startedAt: base.addingTimeInterval(Double(idx * 60))
            ))
        }

        let stats = try await db.computeDashboardStats()
        XCTAssertEqual(stats.longestWinStreak, 3)
        XCTAssertEqual(stats.longestWinStreakInfo.startDate, base)
        XCTAssertEqual(stats.longestWinStreakInfo.endDate, base.addingTimeInterval(120))
        XCTAssertEqual(stats.longestLossStreak, 4)
        XCTAssertEqual(stats.longestLossStreakInfo.startDate, base.addingTimeInterval(360))
        XCTAssertEqual(stats.longestLossStreakInfo.endDate, base.addingTimeInterval(540))
        XCTAssertEqual(stats.currentStreak, -4)
    }

    func testPerDeckLongestWinAndLossStreaks() async throws {
        let db = try DatabaseManager(databaseURL: nil)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        // Deck A: W, W, L, L, L -> best win 2, worst loss 3
        let deckAOutcomes: [MatchResult] = [.win, .win, .loss, .loss, .loss]
        for (idx, result) in deckAOutcomes.enumerated() {
            try await db.upsertMatch(MatchRecord(
                id: "da-\(idx)",
                format: "Standard",
                deckId: "deck-a",
                deckName: "Deck A",
                opponentId: "o1",
                opponentName: "Opp",
                result: result,
                startedAt: base.addingTimeInterval(Double(idx * 60))
            ))
        }
        // Deck B: L, W, W, W, W -> best win 4, worst loss 1
        let deckBOutcomes: [MatchResult] = [.loss, .win, .win, .win, .win]
        for (idx, result) in deckBOutcomes.enumerated() {
            try await db.upsertMatch(MatchRecord(
                id: "db-\(idx)",
                format: "Standard",
                deckId: "deck-b",
                deckName: "Deck B",
                opponentId: "o1",
                opponentName: "Opp",
                result: result,
                startedAt: base.addingTimeInterval(Double((idx + 10) * 60))
            ))
        }

        let decks = try await db.computeDeckSummaries()
        let deckA = decks.first { $0.id == "deck-a" }
        let deckB = decks.first { $0.id == "deck-b" }
        XCTAssertEqual(deckA?.longestWinStreakInfo.length, 2)
        XCTAssertEqual(deckA?.longestWinStreakInfo.startDate, base)
        XCTAssertEqual(deckA?.longestLossStreakInfo.length, 3)
        XCTAssertEqual(deckA?.longestLossStreakInfo.startDate, base.addingTimeInterval(120))
        XCTAssertEqual(deckB?.longestWinStreakInfo.length, 4)
        XCTAssertEqual(deckB?.longestLossStreakInfo.length, 1)
    }

    func testDailyBackupCreatesValidSnapshotAndPrunesOldBackups() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("arenapal-backup-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("arenapal.sqlite")
        let db = try DatabaseManager(databaseURL: dbURL)

        try await db.upsertMatch(MatchRecord(
            id: "backup-m1",
            format: "Brawl",
            deckId: "d1",
            deckName: "Test Deck",
            opponentId: "o1",
            opponentName: "Opp",
            result: .win,
            startedAt: Date(timeIntervalSince1970: 1_700_000_000)
        ))

        let cal = Calendar(identifier: .gregorian)
        let day1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 20))!
        let day2 = cal.date(from: DateComponents(year: 2026, month: 12, day: 21))!
        let day3 = cal.date(from: DateComponents(year: 2026, month: 12, day: 22))!

        // Creates backup for day1
        let b1 = try await db.createBackup(force: false, keepCount: 2, date: day1)
        XCTAssertNotNil(b1)

        // Skips duplicate for day1 when force is false
        let b1Again = try await db.createBackup(force: false, keepCount: 2, date: day1)
        XCTAssertNil(b1Again)

        // Verify backup is a valid readable SQLite database containing our match
        if let b1 {
            let restored = try DatabaseManager(databaseURL: b1)
            let matches = try await restored.fetchMatches()
            XCTAssertEqual(matches.count, 1)
            XCTAssertEqual(matches[0].id, "backup-m1")
        }

        // Creating day2 and day3 with keepCount: 2 prunes day1
        let b2 = try await db.createBackup(force: false, keepCount: 2, date: day2)
        let b3 = try await db.createBackup(force: false, keepCount: 2, date: day3)
        XCTAssertNotNil(b2)
        XCTAssertNotNil(b3)

        let summary = await db.fetchBackupSummary()
        XCTAssertEqual(summary.backupCount, 2)
        XCTAssertFalse(fm.fileExists(atPath: b1!.path))
        XCTAssertTrue(fm.fileExists(atPath: b2!.path))
        XCTAssertTrue(fm.fileExists(atPath: b3!.path))
    }

    func testCardColorIdentityIncludesRulesTextAndExcludesReminderText() {
        let heiBai = CardInfo(
            grpId: 98284,
            name: "Hei Bai, Forest Guardian",
            manaCost: "{3}{G}",
            cmc: 4,
            colors: [.green],
            typeLine: "Legendary Creature — Spirit Bear",
            rulesText: "{W}{U}{B}{R}{G}, {T}: Create a 1/1 Spirit token."
        )
        XCTAssertEqual(heiBai.colorIdentity, [.white, .blue, .black, .red, .green])

        let extortCard = CardInfo(
            grpId: 10001,
            name: "Tithe Drinker Test",
            manaCost: "{1}{W}",
            cmc: 2,
            colors: [.white],
            typeLine: "Creature — Cleric",
            rulesText: "Extort ({W/B} can be paid with either {W} or {B}.)"
        )
        XCTAssertEqual(extortCard.colorIdentity, [.white])

        let mtgaSyntaxCard = CardInfo(
            grpId: 10002,
            name: "Kenrith Style",
            manaCost: "{4}{W}",
            cmc: 5,
            colors: [.white],
            typeLine: "Legendary Creature",
            rulesText: "{oU}: Draw a card. {oR}: Gain haste."
        )
        XCTAssertEqual(mtgaSyntaxCard.colorIdentity, [.white, .blue, .red])
    }
}
