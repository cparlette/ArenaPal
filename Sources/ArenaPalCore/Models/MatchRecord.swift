import Foundation

public enum MatchResult: String, Codable, CaseIterable, Sendable {
    case win
    case loss
    case draw
    case incomplete

    public var label: String {
        switch self {
        case .win: return "Win"
        case .loss: return "Loss"
        case .draw: return "Draw"
        case .incomplete: return "Incomplete"
        }
    }
}

public enum TurnEventKind: String, Codable, Sendable {
    case cast
    case played
    case attacked
    case graveyard
    case exiled
    case lifeChange

    public var verb: String {
        switch self {
        case .cast: return "cast"
        case .played: return "played"
        case .attacked: return "attacked with"
        case .graveyard: return "sent to graveyard"
        case .exiled: return "exiled"
        case .lifeChange: return "life"
        }
    }
}

public struct TurnEvent: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let turnNumber: Int
    public let activePlayerSeatId: Int
    public let actorSeatId: Int
    public let kind: TurnEventKind
    public let grpId: Int?
    public let detail: String

    public init(
        id: String = UUID().uuidString,
        turnNumber: Int,
        activePlayerSeatId: Int,
        actorSeatId: Int,
        kind: TurnEventKind,
        grpId: Int? = nil,
        detail: String = ""
    ) {
        self.id = id
        self.turnNumber = turnNumber
        self.activePlayerSeatId = activePlayerSeatId
        self.actorSeatId = actorSeatId
        self.kind = kind
        self.grpId = grpId
        self.detail = detail
    }
}

public struct MatchRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var eventId: String
    public var format: String
    public var deckId: String
    public var deckName: String
    public var opponentId: String
    public var opponentName: String
    public var opponentDeckId: String
    public var playerSeatId: Int
    public var onPlay: Bool?
    public var result: MatchResult
    public var winningTeamId: Int?
    public var gamesWon: Int
    public var gamesLost: Int
    public var turnCount: Int
    public var durationSeconds: Double
    public var startedAt: Date
    public var endedAt: Date?
    public var opponentColors: [ManaColor]
    public var opponentCommanderCardIds: [Int]
    public var opponentSeenCardIds: [Int]
    public var turnEvents: [TurnEvent]
    public var notes: String

    public init(
        id: String,
        eventId: String = "",
        format: String = "Constructed",
        deckId: String = "",
        deckName: String = "Unknown Deck",
        opponentId: String = "",
        opponentName: String = "Opponent",
        opponentDeckId: String = "",
        playerSeatId: Int = 1,
        onPlay: Bool? = nil,
        result: MatchResult = .incomplete,
        winningTeamId: Int? = nil,
        gamesWon: Int = 0,
        gamesLost: Int = 0,
        turnCount: Int = 0,
        durationSeconds: Double = 0,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        opponentColors: [ManaColor] = [],
        opponentCommanderCardIds: [Int] = [],
        opponentSeenCardIds: [Int] = [],
        turnEvents: [TurnEvent] = [],
        notes: String = ""
    ) {
        self.id = id
        self.eventId = eventId
        self.format = format
        self.deckId = deckId
        self.deckName = deckName
        self.opponentId = opponentId
        self.opponentName = opponentName
        self.opponentDeckId = opponentDeckId
        self.playerSeatId = playerSeatId
        self.onPlay = onPlay
        self.result = result
        self.winningTeamId = winningTeamId
        self.gamesWon = gamesWon
        self.gamesLost = gamesLost
        self.turnCount = turnCount
        self.durationSeconds = durationSeconds
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.opponentColors = opponentColors
        self.opponentCommanderCardIds = opponentCommanderCardIds
        self.opponentSeenCardIds = opponentSeenCardIds
        self.turnEvents = turnEvents
        self.notes = notes
    }
}

public struct OpponentRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var displayName: String
    public var notes: String
    public var tags: [String]
    public var firstSeenAt: Date
    public var lastSeenAt: Date

    public init(
        id: String,
        displayName: String,
        notes: String = "",
        tags: [String] = [],
        firstSeenAt: Date = Date(),
        lastSeenAt: Date = Date()
    ) {
        self.id = id
        self.displayName = displayName
        self.notes = notes
        self.tags = tags
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
    }
}

public struct OpponentDeckRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let opponentId: String
    public var name: String
    public var format: String
    public var colors: [ManaColor]
    public var commanderCardIds: [Int]
    public var seenCardIds: [Int]
    public var notes: String
    public var firstSeenAt: Date
    public var lastSeenAt: Date

    public init(
        id: String,
        opponentId: String,
        name: String,
        format: String = "",
        colors: [ManaColor] = [],
        commanderCardIds: [Int] = [],
        seenCardIds: [Int] = [],
        notes: String = "",
        firstSeenAt: Date = Date(),
        lastSeenAt: Date = Date()
    ) {
        self.id = id
        self.opponentId = opponentId
        self.name = name
        self.format = format
        self.colors = colors
        self.commanderCardIds = commanderCardIds
        self.seenCardIds = seenCardIds
        self.notes = notes
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
    }
}

public enum DeckSection: String, Codable, CaseIterable, Sendable {
    case commander
    case main
    case sideboard

    public var label: String {
        switch self {
        case .commander: return "Commander"
        case .main: return "Main Deck"
        case .sideboard: return "Sideboard"
        }
    }
}

public struct CardDiffEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: String { "\(section.rawValue)-\(grpId)" }
    public let section: DeckSection
    public let grpId: Int
    public let quantity: Int

    public init(section: DeckSection, grpId: Int, quantity: Int) {
        self.section = section
        self.grpId = grpId
        self.quantity = quantity
    }
}

public struct DeckVersionRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let deckId: String
    public let versionNumber: Int
    public let name: String
    public let format: String
    public let commandZone: [CardCount]
    public let mainDeck: [CardCount]
    public let sideboard: [CardCount]
    public let addedCards: [CardDiffEntry]
    public let removedCards: [CardDiffEntry]
    public let createdAt: Date

    public init(
        id: String,
        deckId: String,
        versionNumber: Int,
        name: String,
        format: String = "",
        commandZone: [CardCount] = [],
        mainDeck: [CardCount] = [],
        sideboard: [CardCount] = [],
        addedCards: [CardDiffEntry] = [],
        removedCards: [CardDiffEntry] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.deckId = deckId
        self.versionNumber = versionNumber
        self.name = name
        self.format = format
        self.commandZone = commandZone
        self.mainDeck = mainDeck
        self.sideboard = sideboard
        self.addedCards = addedCards
        self.removedCards = removedCards
        self.createdAt = createdAt
    }

    public func asDeckRecord(colors: [ManaColor] = []) -> DeckRecord {
        DeckRecord(
            id: deckId,
            name: name,
            format: format,
            colors: colors,
            commandZone: commandZone,
            mainDeck: mainDeck,
            sideboard: sideboard,
            updatedAt: createdAt
        )
    }
}

public struct DeckRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var format: String
    public var colors: [ManaColor]
    public var commandZone: [CardCount]
    public var mainDeck: [CardCount]
    public var sideboard: [CardCount]
    public var updatedAt: Date

    public init(
        id: String,
        name: String,
        format: String = "",
        colors: [ManaColor] = [],
        commandZone: [CardCount] = [],
        mainDeck: [CardCount] = [],
        sideboard: [CardCount] = [],
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.format = format
        self.colors = colors
        self.commandZone = commandZone
        self.mainDeck = mainDeck
        self.sideboard = sideboard
        self.updatedAt = updatedAt
    }
}

public struct ActiveMatchState: Equatable, Sendable {
    public var matchId: String
    public var eventId: String
    public var format: String
    public var deckId: String
    public var deckName: String
    public var localPlayerName: String
    public var localSeatId: Int
    public var localTeamId: Int
    public var opponentId: String
    public var opponentName: String
    public var opponentSeatId: Int
    public var opponentTeamId: Int
    public var onPlay: Bool?
    public var turnNumber: Int
    public var localLife: Int
    public var opponentLife: Int
    public var opponentSeenCardCounts: [Int: Int]
    public var opponentCommanderCardIds: [Int]
    public var opponentColors: [ManaColor]
    public var turnEvents: [TurnEvent]
    public var startedAt: Date
    public var isFinished: Bool
    public var result: MatchResult

    public init(
        matchId: String,
        eventId: String = "",
        format: String = "Constructed",
        deckId: String = "",
        deckName: String = "Unknown Deck",
        localPlayerName: String = "You",
        localSeatId: Int = 1,
        localTeamId: Int = 1,
        opponentId: String = "",
        opponentName: String = "Opponent",
        opponentSeatId: Int = 2,
        opponentTeamId: Int = 2,
        onPlay: Bool? = nil,
        turnNumber: Int = 1,
        localLife: Int = 20,
        opponentLife: Int = 20,
        opponentSeenCardCounts: [Int: Int] = [:],
        opponentCommanderCardIds: [Int] = [],
        opponentColors: [ManaColor] = [],
        turnEvents: [TurnEvent] = [],
        startedAt: Date = Date(),
        isFinished: Bool = false,
        result: MatchResult = .incomplete
    ) {
        self.matchId = matchId
        self.eventId = eventId
        self.format = format
        self.deckId = deckId
        self.deckName = deckName
        self.localPlayerName = localPlayerName
        self.localSeatId = localSeatId
        self.localTeamId = localTeamId
        self.opponentId = opponentId
        self.opponentName = opponentName
        self.opponentSeatId = opponentSeatId
        self.opponentTeamId = opponentTeamId
        self.onPlay = onPlay
        self.turnNumber = turnNumber
        self.localLife = localLife
        self.opponentLife = opponentLife
        self.opponentSeenCardCounts = opponentSeenCardCounts
        self.opponentCommanderCardIds = opponentCommanderCardIds
        self.opponentColors = opponentColors
        self.turnEvents = turnEvents
        self.startedAt = startedAt
        self.isFinished = isFinished
        self.result = result
    }
}
