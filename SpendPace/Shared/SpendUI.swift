import SwiftUI

extension SpendStatus.Pace {
    var color: Color {
        switch self {
        case .onTrack: return .green
        case .watch: return .orange
        case .behind, .over: return .red
        case .noTarget: return .gray
        }
    }

    var symbol: String {
        switch self {
        case .onTrack: return "checkmark.circle.fill"
        case .watch: return "exclamationmark.circle.fill"
        case .behind, .over: return "exclamationmark.triangle.fill"
        case .noTarget: return "questionmark.circle.fill"
        }
    }
}

extension SpendStatus {
    /// "23%", or "−15%" when over budget.
    var availableText: String { Percent.whole(availableFraction) }
    /// "1.4%/day"
    var perDayText: String { "\(Percent.fine(perDayFraction))/day" }
    var caption: String { pace == .over ? "OVER BUDGET" : "LEFT TO SPEND" }
}

/// The whole month as one bar: what's gone, what's held for bills, what's left.
/// The tick shows where the filled part "should" be by today at an even pace:
/// fill short of the tick is good, fill past it means spending is running ahead.
struct SpendBar: View {
    let status: SpendStatus
    var showsPaceMarker = true

    var body: some View {
        GeometryReader { proxy in
            let spent = max(0, status.spentFraction)
            let bills = max(0, status.committedFraction)
            // If spending plus bills is over 100%, squeeze the bar so everything still fits.
            let scale = 1 / max(1, spent + bills)
            let width = proxy.size.width
            let spentWidth = width * spent * scale
            let billsWidth = width * bills * scale

            ZStack(alignment: .leading) {
                Capsule().fill(status.pace.color.opacity(status.pace == .over ? 0.9 : 0.75))
                HStack(spacing: 0) {
                    Rectangle().fill(Color.primary.opacity(0.55)).frame(width: spentWidth)
                    Rectangle().fill(Color.primary.opacity(0.25)).frame(width: billsWidth)
                    Spacer(minLength: 0)
                }
                .background(alignment: .leading) {
                    // Opaque backing so the tint doesn't show through the grey segments.
                    Rectangle().fill(.background).frame(width: spentWidth + billsWidth)
                }
            }
            .clipShape(Capsule())
            .overlay(alignment: .leading) {
                if showsPaceMarker, status.pace != .noTarget {
                    Capsule()
                        .fill(Color.primary)
                        .frame(width: 2, height: proxy.size.height + 6)
                        .offset(x: min(width - 2, max(0, width * status.paceMarker * scale - 1)))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Spent \(Percent.whole(status.spentFraction)), set aside \(Percent.whole(status.committedFraction)), left \(status.availableText)")
    }
}

/// A coloured dot + label + value row used in the widget and the app.
struct LegendRow: View {
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .lineLimit(1)
    }
}

enum SpendFormat {
    static func period(_ period: PayPeriod) -> String {
        let style = Date.FormatStyle().day().month(.abbreviated)
        let from = period.start.start().formatted(style)
        let to = period.end.adding(days: -1).start().formatted(style)
        return "\(from) – \(to)"
    }

    static func day(_ day: Day) -> String {
        day.start().formatted(Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated))
    }

    static func money(_ amount: Double, code: String, cents: Bool = false) -> String {
        amount.formatted(.currency(code: code).precision(.fractionLength(cents ? 2 : 0)))
    }
}
