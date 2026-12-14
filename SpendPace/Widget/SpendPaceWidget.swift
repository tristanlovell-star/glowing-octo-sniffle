import AppIntents
import SwiftUI
import WidgetKit

/// Shows how the month's spending is tracking, in percentages only.
/// No dollar amount is ever drawn here, so it is safe on the Home and Lock Screens.
struct SpendPaceWidget: Widget {
    let kind = "SpendPaceWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SpendProvider()) { entry in
            SpendWidgetView(entry: entry)
        }
        .configurationDisplayName("Spend Pace")
        .description("What's left to spend this pay month, as a percentage of your target.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct SpendWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SpendEntry

    var body: some View {
        content.containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private var content: some View {
        if let status = entry.status {
            switch family {
            case .systemMedium: MediumView(status: status, entry: entry)
            case .accessoryCircular: CircularView(status: status)
            case .accessoryRectangular: RectangularView(status: status)
            case .accessoryInline: Text("\(status.availableText) left · \(status.daysText)")
            default: SmallView(status: status, entry: entry)
            }
        } else {
            switch family {
            case .accessoryCircular: Image(systemName: "dollarsign.circle")
            case .accessoryInline: Text("Spend Pace: open the app")
            default:
                VStack(spacing: 6) {
                    Image(systemName: "chart.bar.fill").font(.title3).foregroundStyle(.secondary)
                    Text(entry.message ?? "Open Spend Pace")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Home Screen

/// The headline block shared by the small and medium widgets.
private struct Headline: View {
    let status: SpendStatus
    let entry: SpendEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(status.caption)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if entry.isStale {
                    Image(systemName: "wifi.slash").font(.caption2).foregroundStyle(.secondary)
                }
                Image(systemName: status.pace.symbol)
                    .font(.caption)
                    .foregroundStyle(status.pace.color)
            }
            Text(status.availableText)
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(status.pace == .over ? Color.red : Color.primary)
                .contentTransition(.numericText())
            Text(status.pace == .over ? "\(status.daysText) to go" : "\(status.daysText) · \(status.perDayText)")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

private struct SmallView: View {
    let status: SpendStatus
    let entry: SpendEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Headline(status: status, entry: entry)
            Spacer(minLength: 6)
            SpendBar(status: status).frame(height: 10)
            Text(status.paceText)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(status.pace.color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 6)
        }
    }
}

private struct MediumView: View {
    let status: SpendStatus
    let entry: SpendEntry

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Headline(status: status, entry: entry)
                Spacer(minLength: 6)
                SpendBar(status: status).frame(height: 10)
                Text(status.paceText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(status.pace.color)
                    .lineLimit(1)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 5) {
                LegendRow(color: Color.primary.opacity(0.55), label: "Spent", value: Percent.whole(status.spentFraction))
                LegendRow(color: Color.primary.opacity(0.25), label: status.snapshot.plannedRemaining > 0 ? "Bills & planned" : "Bills to come", value: Percent.whole(status.committedFraction))
                LegendRow(color: status.pace.color, label: "Left", value: status.availableText)
                if status.snapshot.pendingCount > 0 {
                    Text("Includes \(status.snapshot.pendingCount) pending")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Text("Updated \(status.snapshot.fetchedAt, style: .time)")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button(intent: RefreshSpendIntent()) {
                        Image(systemName: "arrow.clockwise").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            .font(.caption2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Lock Screen

private struct CircularView: View {
    let status: SpendStatus

    var body: some View {
        Gauge(value: min(1, max(0, status.availableFraction))) {
            Text("Left")
        } currentValueLabel: {
            Text(status.availableText).minimumScaleFactor(0.6)
        }
        .gaugeStyle(.accessoryCircularCapacity)
    }
}

private struct RectangularView: View {
    let status: SpendStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(status.pace == .over ? "Over by \(Percent.whole(-status.availableFraction))" : "\(status.availableText) left to spend")
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(status.pace == .over ? "\(status.daysText) to go" : "\(status.daysText) · \(status.perDayText)")
                .font(.caption)
                .lineLimit(1)
            Gauge(value: min(1, max(0, 1 - status.availableFraction))) { EmptyView() }
                .gaugeStyle(.accessoryLinearCapacity)
        }
    }
}
