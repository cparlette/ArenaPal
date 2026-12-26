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

    /// Full MTG color identity: card colors plus any colored mana symbols in its mana cost
    /// and oracle/rules text (excluding reminder text inside parentheses).
    public var colorIdentity: [ManaColor] {
        var found = Set<ManaColor>()
        for color in colors where color != .colorless {
            found.insert(color)
        }
        Self.extractManaColors(from: manaCost, into: &found)
        let strippedRules = Self.stripParentheticalText(rulesText)
        Self.extractManaColors(from: strippedRules, into: &found)

        let order: [ManaColor] = [.white, .blue, .black, .red, .green]
        return order.filter { found.contains($0) }
    }

    private static func stripParentheticalText(_ text: String) -> String {
        guard text.contains("(") else { return text }
        var result = ""
        result.reserveCapacity(text.count)
        var depth = 0
        for ch in text {
            if ch == "(" {
                depth += 1
            } else if ch == ")" {
                if depth > 0 { depth -= 1 }
            } else if depth == 0 {
                result.append(ch)
            }
        }
        return result
    }

    private static func extractManaColors(from text: String, into found: inout Set<ManaColor>) {
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "{",
               let end = text[idx...].firstIndex(of: "}") {
                let rawToken = text[text.index(after: idx)..<end].uppercased()
                // Ignore "O" prefix used in MTGA OldSchoolManaText (e.g. "{oW}") and split hybrid/Phyrexian tokens.
                let normalized = rawToken.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
                let parts = normalized.split(separator: "/")
                for part in parts {
                    let cleaned = part.hasPrefix("O") && part.count == 2 ? String(part.dropFirst()) : String(part)
                    if cleaned.count == 1, let ch = cleaned.first {
                        switch ch {
                        case "W": found.insert(.white)
                        case "U": found.insert(.blue)
                        case "B": found.insert(.black)
                        case "R": found.insert(.red)
                        case "G": found.insert(.green)
                        default: break
                        }
                    }
                }
                idx = text.index(after: end)
            } else {
                idx = text.index(after: idx)
            }
        }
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
