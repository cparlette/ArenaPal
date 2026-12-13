import Foundation

public enum ManaColor: String, Codable, CaseIterable, Sendable, Hashable {
    case white = "W"
    case blue = "U"
    case black = "B"
    case red = "R"
    case green = "G"
    case colorless = "C"

    public var displayName: String {
        switch self {
        case .white: return "White"
        case .blue: return "Blue"
        case .black: return "Black"
        case .red: return "Red"
        case .green: return "Green"
        case .colorless: return "Colorless"
        }
    }
}

public struct CardInfo: Codable, Identifiable, Equatable, Sendable, Hashable {
    public var id: Int { grpId }
    public let grpId: Int
    public let name: String
    public let manaCost: String
    public let cmc: Double
    public let colors: [ManaColor]
    public let typeLine: String
    public let setCode: String
    public let rulesText: String
    public let imageURL: String
    public let source: String
    public let updatedAt: Date

    public init(
        grpId: Int,
        name: String,
        manaCost: String = "",
        cmc: Double = 0,
        colors: [ManaColor] = [],
        typeLine: String = "",
        setCode: String = "",
        rulesText: String = "",
        imageURL: String = "",
        source: String = "unknown",
        updatedAt: Date = Date()
    ) {
        self.grpId = grpId
        self.name = name
        self.manaCost = manaCost
        self.cmc = cmc
        self.colors = colors
        self.typeLine = typeLine
        self.setCode = setCode
        self.rulesText = rulesText
        self.imageURL = imageURL
        self.source = source
        self.updatedAt = updatedAt
    }
}

public struct CardCount: Codable, Identifiable, Equatable, Sendable, Hashable {
    public var id: Int { grpId }
    public let grpId: Int
    public let quantity: Int

    public init(grpId: Int, quantity: Int) {
        self.grpId = grpId
        self.quantity = quantity
    }
}
