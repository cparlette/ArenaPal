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
                    Text(color.rawValue)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(textColor(for: color))
                        .frame(width: 16, height: 16)
                        .background(fillColor(for: color), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                }
            }
        }
    }

    private func fillColor(for color: ManaColor) -> Color {
        switch color {
        case .white: return Color(red: 0.96, green: 0.93, blue: 0.80)
        case .blue: return Color(red: 0.16, green: 0.48, blue: 0.88)
        case .black: return Color(red: 0.22, green: 0.20, blue: 0.26)
        case .red: return Color(red: 0.85, green: 0.25, blue: 0.20)
        case .green: return Color(red: 0.18, green: 0.62, blue: 0.34)
        case .colorless: return Color.gray.opacity(0.6)
        }
    }

    private func textColor(for color: ManaColor) -> Color {
        color == .white ? .black : .white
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
