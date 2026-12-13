import XCTest
import SQLite3
@testable import ArenaPalCore

final class MTGARawCardReaderTests: XCTestCase {
    func testReadsMTGARawSQLiteDatabase() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("Raw_CardDatabase_test.mtga")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let setupSQL = """
        CREATE TABLE Localizations_enUS (LocId INTEGER PRIMARY KEY, Formatted TEXT);
        CREATE TABLE Cards (GrpId INTEGER PRIMARY KEY, TitleId INTEGER, OldSchoolManaText TEXT, Colors TEXT, ExpansionCode TEXT, Types TEXT);
        INSERT INTO Localizations_enUS (LocId, Formatted) VALUES (101, '<i>Atraxa, Grand Unifier</i>'), (102, 'Lightning Bolt');
        INSERT INTO Cards (GrpId, TitleId, OldSchoolManaText, Colors, ExpansionCode, Types) VALUES
            (84001, 101, 'o3oGoWoUoB', '1,2,3,5', 'ONE', 'Creature'),
            (84002, 102, 'oR', '4', 'STA', 'Instant');
        """
        XCTAssertEqual(sqlite3_exec(db, setupSQL, nil, nil, nil), SQLITE_OK)

        let reader = MTGARawCardReader()
        let cards = try reader.loadCards(from: dbURL)
        XCTAssertEqual(cards.count, 2)

        let atraxa = cards.first { $0.grpId == 84001 }
        XCTAssertEqual(atraxa?.name, "Atraxa, Grand Unifier")
        XCTAssertEqual(atraxa?.manaCost, "{3}{G}{W}{U}{B}")
        XCTAssertEqual(atraxa?.colors, [.white, .blue, .black, .green])
        XCTAssertEqual(atraxa?.cmc, 7)
        XCTAssertEqual(atraxa?.setCode, "ONE")

        let bolt = cards.first { $0.grpId == 84002 }
        XCTAssertEqual(bolt?.name, "Lightning Bolt")
        XCTAssertEqual(bolt?.manaCost, "{R}")
        XCTAssertEqual(bolt?.colors, [.red])
        XCTAssertEqual(bolt?.cmc, 1)
    }

    func testReadsModernMTGALocalizationsWithFormattedFlagAndLocColumn() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("Raw_CardDatabase_modern.mtga")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let setupSQL = """
        CREATE TABLE Localizations_enUS (LocId INTEGER, Formatted INTEGER, Loc TEXT);
        CREATE TABLE Abilities (Id INTEGER PRIMARY KEY, TextId INTEGER);
        CREATE TABLE Cards (GrpId INTEGER PRIMARY KEY, TitleId INTEGER, OldSchoolManaText TEXT, Colors TEXT, ExpansionCode TEXT, TypeTextId INTEGER, SubtypeTextId INTEGER, AbilityIds TEXT);
        INSERT INTO Localizations_enUS (LocId, Formatted, Loc) VALUES
            (201, 0, 'Sheoldred, the Apocalypse'),
            (201, 1, '<i>Sheoldred, the Apocalypse</i>'),
            (301, 0, 'Legendary Creature'),
            (401, 0, 'Phyrexian Praetor'),
            (501, 0, 'Deathtouch'),
            (502, 0, 'Whenever you draw a card, you gain 2 life.');
        INSERT INTO Abilities (Id, TextId) VALUES (1, 501), (2, 502);
        INSERT INTO Cards (GrpId, TitleId, OldSchoolManaText, Colors, ExpansionCode, TypeTextId, SubtypeTextId, AbilityIds) VALUES
            (91601, 201, 'o2oBoB', '3', 'DMU', 301, 401, '1,2');
        """
        XCTAssertEqual(sqlite3_exec(db, setupSQL, nil, nil, nil), SQLITE_OK)

        let reader = MTGARawCardReader()
        let cards = try reader.loadCards(from: dbURL)
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards[0].name, "Sheoldred, the Apocalypse")
        XCTAssertEqual(cards[0].manaCost, "{2}{B}{B}")
        XCTAssertEqual(cards[0].typeLine, "Legendary Creature — Phyrexian Praetor")
        XCTAssertEqual(cards[0].rulesText, "Deathtouch\nWhenever you draw a card, you gain 2 life.")
        XCTAssertEqual(cards[0].colors, [.black])
        XCTAssertEqual(cards[0].cmc, 4)
    }
}
