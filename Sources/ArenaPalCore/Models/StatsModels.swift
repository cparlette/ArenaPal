import Foundation

public struct OpponentDeckSummary: Identifiable, Equatable, Sendable {
    public var id: String { deck.id }
    public let deck: OpponentDeckRecord
    public let wins: Int
    public let losses: Int
    public let draws: Int
    public let playWins: Int
    public let playLosses: Int
    public let drawWins: Int
    public let drawLosses: Int
    public let totalMatches: Int

    public var winRate: Double {
        let decided = wins + losses
        guard decided > 0 else { return 0 }
        return Double(wins) / Double(decided)
    }

    public var playWinRate: Double? {
        let total = playWins + playLosses
        guard total > 0 else { return nil }
        return Double(playWins) / Double(total)
    }

    public var drawWinRate: Double? {
        let total = drawWins + drawLosses
        guard total > 0 else { return nil }
        return Double(drawWins) / Double(total)
    }

    public init(
        deck: OpponentDeckRecord,
        wins: Int,
        losses: Int,
        draws: Int,
        playWins: Int = 0,
        playLosses: Int = 0,
        drawWins: Int = 0,
        drawLosses: Int = 0,
        totalMatches: Int
    ) {
        self.deck = deck
        self.wins = wins
        self.losses = losses
        self.draws = draws
        self.playWins = playWins
        self.playLosses = playLosses
        self.drawWins = drawWins
        self.drawLosses = drawLosses
        self.totalMatches = totalMatches
    }
}

public struct OpponentSummary: Identifiable, Equatable, Sendable {
    public var id: String { opponent.id }
    public let opponent: OpponentRecord
    public let wins: Int
    public let losses: Int
    public let draws: Int
    public let playWins: Int
    public let playLosses: Int
    public let drawWins: Int
    public let drawLosses: Int
    public let totalMatches: Int
    public let recentColors: [ManaColor]
    public let lastFormat: String?
    public let decks: [OpponentDeckSummary]

    public var deckCount: Int { decks.count }

    public var winRate: Double {
        let decided = wins + losses
        guard decided > 0 else { return 0 }
        return Double(wins) / Double(decided)
    }

    public var playWinRate: Double? {
        let total = playWins + playLosses
        guard total > 0 else { return nil }
        return Double(playWins) / Double(total)
    }

    public var drawWinRate: Double? {
        let total = drawWins + drawLosses
        guard total > 0 else { return nil }
        return Double(drawWins) / Double(total)
    }

    public init(
        opponent: OpponentRecord,
        wins: Int,
        losses: Int,
        draws: Int,
        playWins: Int = 0,
        playLosses: Int = 0,
        drawWins: Int = 0,
        drawLosses: Int = 0,
        totalMatches: Int,
        recentColors: [ManaColor] = [],
        lastFormat: String? = nil,
        decks: [OpponentDeckSummary] = []
    ) {
        self.opponent = opponent
        self.wins = wins
        self.losses = losses
        self.draws = draws
        self.playWins = playWins
        self.playLosses = playLosses
        self.drawWins = drawWins
        self.drawLosses = drawLosses
        self.totalMatches = totalMatches
        self.recentColors = recentColors
        self.lastFormat = lastFormat
        self.decks = decks
    }
}

public struct DeckSummary: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let format: String
    public let colors: [ManaColor]
    public let wins: Int
    public let losses: Int
    public let playWins: Int
    public let playLosses: Int
    public let drawWins: Int
    public let drawLosses: Int
    public let longestWinStreakInfo: StreakInfo
    public let longestLossStreakInfo: StreakInfo
    public let lastPlayedAt: Date?

    public var totalDecided: Int { wins + losses }

    public var winRate: Double {
        guard totalDecided > 0 else { return 0 }
        return Double(wins) / Double(totalDecided)
    }

    public var playWinRate: Double? {
        let total = playWins + playLosses
        guard total > 0 else { return nil }
        return Double(playWins) / Double(total)
    }

    public var drawWinRate: Double? {
        let total = drawWins + drawLosses
        guard total > 0 else { return nil }
        return Double(drawWins) / Double(total)
    }

    public init(
        id: String,
        name: String,
        format: String,
        colors: [ManaColor],
        wins: Int,
        losses: Int,
        playWins: Int,
        playLosses: Int,
        drawWins: Int,
        drawLosses: Int,
        longestWinStreakInfo: StreakInfo = .empty,
        longestLossStreakInfo: StreakInfo = .empty,
        lastPlayedAt: Date?
    ) {
        self.id = id
        self.name = name
        self.format = format
        self.colors = colors
        self.wins = wins
        self.losses = losses
        self.playWins = playWins
        self.playLosses = playLosses
        self.drawWins = drawWins
        self.drawLosses = drawLosses
        self.longestWinStreakInfo = longestWinStreakInfo
        self.longestLossStreakInfo = longestLossStreakInfo
        self.lastPlayedAt = lastPlayedAt
    }
}

public struct FormatBreakdown: Identifiable, Equatable, Sendable {
    public var id: String { format }
    public let format: String
    public let wins: Int
    public let losses: Int

    public var total: Int { wins + losses }
    public var winRate: Double {
        guard total > 0 else { return 0 }
        return Double(wins) / Double(total)
    }

    public init(format: String, wins: Int, losses: Int) {
        self.format = format
        self.wins = wins
        self.losses = losses
    }
}

public struct DailyMatchStats: Identifiable, Equatable, Sendable {
    public var id: Date { day }
    public let day: Date
    public let wins: Int
    public let losses: Int
    public let draws: Int
    public let playWins: Int
    public let playLosses: Int
    public let drawWins: Int
    public let drawLosses: Int
    public let totalDurationSeconds: Double

    public var decidedMatches: Int { wins + losses }
    public var totalMatches: Int { wins + losses + draws }

    public var winRate: Double {
        guard decidedMatches > 0 else { return 0 }
        return Double(wins) / Double(decidedMatches)
    }

    public var playWinRate: Double? {
        let total = playWins + playLosses
        guard total > 0 else { return nil }
        return Double(playWins) / Double(total)
    }

    public var drawWinRate: Double? {
        let total = drawWins + drawLosses
        guard total > 0 else { return nil }
        return Double(drawWins) / Double(total)
    }

    public init(
        day: Date,
        wins: Int,
        losses: Int,
        draws: Int = 0,
        playWins: Int = 0,
        playLosses: Int = 0,
        drawWins: Int = 0,
        drawLosses: Int = 0,
        totalDurationSeconds: Double = 0
    ) {
        self.day = day
        self.wins = wins
        self.losses = losses
        self.draws = draws
        self.playWins = playWins
        self.playLosses = playLosses
        self.drawWins = drawWins
        self.drawLosses = drawLosses
        self.totalDurationSeconds = totalDurationSeconds
    }
}

public struct StreakInfo: Equatable, Sendable {
    public let length: Int
    public let startDate: Date?
    public let endDate: Date?

    public static let empty = StreakInfo(length: 0, startDate: nil, endDate: nil)

    public init(length: Int, startDate: Date? = nil, endDate: Date? = nil) {
        self.length = length
        self.startDate = startDate
        self.endDate = endDate
    }
}

public struct DashboardStats: Equatable, Sendable {
    public let totalMatches: Int
    public let wins: Int
    public let losses: Int
    public let draws: Int
    public let playWins: Int
    public let playLosses: Int
    public let drawWins: Int
    public let drawLosses: Int
    public let todayWins: Int
    public let todayLosses: Int
    public let currentStreak: Int // positive for win streak, negative for loss streak
    public let longestWinStreakInfo: StreakInfo
    public let longestLossStreakInfo: StreakInfo
    public var longestWinStreak: Int { longestWinStreakInfo.length }
    public var longestLossStreak: Int { longestLossStreakInfo.length }
    public let uniqueOpponents: Int
    public let formatBreakdowns: [FormatBreakdown]
    public let dailyStats: [DailyMatchStats]

    public var winRate: Double {
        let total = wins + losses
        guard total > 0 else { return 0 }
        return Double(wins) / Double(total)
    }

    public var playWinRate: Double? {
        let total = playWins + playLosses
        guard total > 0 else { return nil }
        return Double(playWins) / Double(total)
    }

    public var drawWinRate: Double? {
        let total = drawWins + drawLosses
        guard total > 0 else { return nil }
        return Double(drawWins) / Double(total)
    }

    public static let empty = DashboardStats(
        totalMatches: 0,
        wins: 0,
        losses: 0,
        draws: 0,
        playWins: 0,
        playLosses: 0,
        drawWins: 0,
        drawLosses: 0,
        todayWins: 0,
        todayLosses: 0,
        currentStreak: 0,
        longestWinStreakInfo: .empty,
        longestLossStreakInfo: .empty,
        uniqueOpponents: 0,
        formatBreakdowns: [],
        dailyStats: []
    )

    public init(
        totalMatches: Int,
        wins: Int,
        losses: Int,
        draws: Int,
        playWins: Int,
        playLosses: Int,
        drawWins: Int,
        drawLosses: Int,
        todayWins: Int,
        todayLosses: Int,
        currentStreak: Int,
        longestWinStreakInfo: StreakInfo = .empty,
        longestLossStreakInfo: StreakInfo = .empty,
        uniqueOpponents: Int,
        formatBreakdowns: [FormatBreakdown],
        dailyStats: [DailyMatchStats] = []
    ) {
        self.totalMatches = totalMatches
        self.wins = wins
        self.losses = losses
        self.draws = draws
        self.playWins = playWins
        self.playLosses = playLosses
        self.drawWins = drawWins
        self.drawLosses = drawLosses
        self.todayWins = todayWins
        self.todayLosses = todayLosses
        self.currentStreak = currentStreak
        self.longestWinStreakInfo = longestWinStreakInfo
        self.longestLossStreakInfo = longestLossStreakInfo
        self.uniqueOpponents = uniqueOpponents
        self.formatBreakdowns = formatBreakdowns
        self.dailyStats = dailyStats
    }
}
