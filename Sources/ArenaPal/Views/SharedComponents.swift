import SwiftUI
import ArenaPalCore

struct ManaPipsView: View {
    let colors: [ManaColor]

    var body: some View {
        HStack(spacing: 3) {
            if colors.isEmpty {
                Text("—")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(colors, id: \.self) { color in
                    ManaSymbolView(token: color.rawValue, size: 16)
                }
            }
        }
    }
}

struct ManaCostView: View {
    let manaCost: String
    var size: CGFloat = 15

    var body: some View {
        let tokens = Self.parseTokens(manaCost)
        HStack(spacing: 2) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                ManaSymbolView(token: token, size: size)
            }
        }
        .accessibilityLabel(manaCost)
    }

    static func parseTokens(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var tokens: [String] = []
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            if ch == "{" {
                if let end = trimmed[idx...].firstIndex(of: "}") {
                    let inner = trimmed[trimmed.index(after: idx)..<end].uppercased()
                    if !inner.isEmpty {
                        tokens.append(String(inner))
                    }
                    idx = trimmed.index(after: end)
                    continue
                }
            } else if ch == "o" || ch == "O" {
                let next = trimmed.index(after: idx)
                if next < trimmed.endIndex {
                    tokens.append(String(trimmed[next]).uppercased())
                    idx = trimmed.index(after: next)
                    continue
                }
            } else if ch.isNumber {
                var num = String(ch)
                var next = trimmed.index(after: idx)
                while next < trimmed.endIndex, trimmed[next].isNumber {
                    num.append(trimmed[next])
                    next = trimmed.index(after: next)
                }
                tokens.append(num)
                idx = next
                continue
            } else if "WUBRGCSXYZ".contains(ch.uppercased()) {
                tokens.append(ch.uppercased())
            }
            idx = trimmed.index(after: idx)
        }
        return tokens
    }
}

private struct ManaSymbolView: View {
    let token: String
    let size: CGFloat

    var body: some View {
        let parts = token.split(separator: "/").map(String.init)
        if parts.count == 2 {
            if parts[1] == "P" {
                // Phyrexian mana: colored circle with icon
                coloredPip(for: parts[0], phyrexian: true)
            } else {
                // Hybrid mana: diagonal split color circle
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Self.backgroundColor(for: parts[0]), location: 0.5),
                                    .init(color: Self.backgroundColor(for: parts[1]), location: 0.5)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(Circle().strokeBorder(.black.opacity(0.22), lineWidth: 0.5))
                }
                .frame(width: size, height: size)
                .help("{\(token)}")
            }
        } else if Self.isIconToken(token) {
            coloredPip(for: token, phyrexian: false)
        } else {
            // Generic numeric / X mana
            Text(token)
                .font(.system(size: token.count > 1 ? size * 0.52 : size * 0.62, weight: .bold, design: .rounded))
                .foregroundStyle(Color.primary.opacity(0.85))
                .frame(width: size, height: size)
                .background(Color.gray.opacity(0.32), in: Circle())
                .overlay(Circle().strokeBorder(.black.opacity(0.18), lineWidth: 0.5))
                .help("{\(token)}")
        }
    }

    private func coloredPip(for symbol: String, phyrexian: Bool) -> some View {
        ZStack {
            Circle()
                .fill(Self.backgroundColor(for: symbol))
                .overlay(
                    Circle().strokeBorder(
                        phyrexian ? Color.white.opacity(0.7) : Color.black.opacity(0.2),
                        lineWidth: phyrexian ? 1.0 : 0.5
                    )
                )

            if symbol == "B" {
                SkullIcon()
                    .fill(Self.foregroundColor(for: symbol), style: FillStyle(eoFill: true))
                    .frame(width: size * 0.62, height: size * 0.62)
            } else if let icon = Self.iconName(for: symbol) {
                Image(systemName: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size * 0.56, height: size * 0.56)
                    .foregroundStyle(Self.foregroundColor(for: symbol))
            }
        }
        .frame(width: size, height: size)
        .help("{\(token)}")
    }

    private static func isIconToken(_ symbol: String) -> Bool {
        switch symbol {
        case "W", "U", "B", "R", "G", "C", "S": return true
        default: return false
        }
    }

    private static func iconName(for symbol: String) -> String? {
        switch symbol {
        case "W": return "sun.max.fill"
        case "U": return "drop.fill"
        case "R": return "flame.fill"
        case "G": return "leaf.fill"
        case "C": return "diamond.fill"
        case "S": return "snowflake"
        default: return nil
        }
    }

    private static func backgroundColor(for symbol: String) -> Color {
        switch symbol {
        case "W": return Color(red: 0.96, green: 0.92, blue: 0.74)
        case "U": return Color(red: 0.16, green: 0.48, blue: 0.88)
        case "B": return Color(red: 0.22, green: 0.20, blue: 0.26)
        case "R": return Color(red: 0.86, green: 0.25, blue: 0.20)
        case "G": return Color(red: 0.16, green: 0.62, blue: 0.34)
        case "C": return Color.gray.opacity(0.55)
        case "S": return Color(red: 0.68, green: 0.85, blue: 0.96)
        default: return Color.gray.opacity(0.35)
        }
    }

    private static func foregroundColor(for symbol: String) -> Color {
        switch symbol {
        case "W": return Color(red: 0.25, green: 0.20, blue: 0.10)
        case "S": return Color(red: 0.15, green: 0.30, blue: 0.45)
        default: return .white
        }
    }
}

private struct SkullIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()

        // Cranium + jaw silhouette
        path.move(to: CGPoint(x: w * 0.50, y: h * 0.04))
        path.addCurve(
            to: CGPoint(x: w * 0.94, y: h * 0.46),
            control1: CGPoint(x: w * 0.80, y: h * 0.04),
            control2: CGPoint(x: w * 0.96, y: h * 0.22)
        )
        path.addCurve(
            to: CGPoint(x: w * 0.72, y: h * 0.76),
            control1: CGPoint(x: w * 0.93, y: h * 0.62),
            control2: CGPoint(x: w * 0.84, y: h * 0.72)
        )
        path.addLine(to: CGPoint(x: w * 0.72, y: h * 0.93))
        path.addQuadCurve(to: CGPoint(x: w * 0.65, y: h * 0.96), control: CGPoint(x: w * 0.72, y: h * 0.96))
        path.addLine(to: CGPoint(x: w * 0.60, y: h * 0.96))
        path.addLine(to: CGPoint(x: w * 0.58, y: h * 0.85))
        path.addLine(to: CGPoint(x: w * 0.53, y: h * 0.85))
        path.addLine(to: CGPoint(x: w * 0.53, y: h * 0.96))
        path.addLine(to: CGPoint(x: w * 0.47, y: h * 0.96))
        path.addLine(to: CGPoint(x: w * 0.47, y: h * 0.85))
        path.addLine(to: CGPoint(x: w * 0.42, y: h * 0.85))
        path.addLine(to: CGPoint(x: w * 0.40, y: h * 0.96))
        path.addLine(to: CGPoint(x: w * 0.35, y: h * 0.96))
        path.addQuadCurve(to: CGPoint(x: w * 0.28, y: h * 0.93), control: CGPoint(x: w * 0.28, y: h * 0.96))
        path.addLine(to: CGPoint(x: w * 0.28, y: h * 0.76))
        path.addCurve(
            to: CGPoint(x: w * 0.06, y: h * 0.46),
            control1: CGPoint(x: w * 0.16, y: h * 0.72),
            control2: CGPoint(x: w * 0.07, y: h * 0.62)
        )
        path.addCurve(
            to: CGPoint(x: w * 0.50, y: h * 0.04),
            control1: CGPoint(x: w * 0.04, y: h * 0.22),
            control2: CGPoint(x: w * 0.20, y: h * 0.04)
        )
        path.closeSubpath()

        // Left eye socket
        path.addEllipse(in: CGRect(x: w * 0.19, y: h * 0.36, width: w * 0.24, height: h * 0.25))
        // Right eye socket
        path.addEllipse(in: CGRect(x: w * 0.57, y: h * 0.36, width: w * 0.24, height: h * 0.25))

        // Nose cavity
        path.move(to: CGPoint(x: w * 0.50, y: h * 0.56))
        path.addLine(to: CGPoint(x: w * 0.57, y: h * 0.71))
        path.addLine(to: CGPoint(x: w * 0.43, y: h * 0.71))
        path.closeSubpath()

        return path
    }
}

struct ResultBadge: View {
    let result: MatchResult

    var body: some View {
        Text(result.label.uppercased())
            .font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(foreground)
            .background(background, in: Capsule())
    }

    private var foreground: Color {
        switch result {
        case .win: return .green
        case .loss: return .red
        case .draw: return .orange
        case .incomplete: return .secondary
        }
    }

    private var background: Color {
        foreground.opacity(0.18)
    }
}

enum FormatHelpers {
    static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value * 100)
    }

    static func optionalPercent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return percent(value)
    }

    static func duration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    static func streakDateSubtitle(_ info: StreakInfo, fallback: String) -> String {
        guard info.length > 0, let start = info.startDate else { return fallback }
        let end = info.endDate ?? start
        let startStr = start.formatted(date: .abbreviated, time: .omitted)
        if Calendar.current.isDate(start, inSameDayAs: end) {
            return startStr
        }
        let endStr = end.formatted(date: .abbreviated, time: .omitted)
        return "\(startStr) – \(endStr)"
    }
}
