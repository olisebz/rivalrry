import WidgetKit
import SwiftUI

/// Home screen widget (Phase 5): the current score against your biggest rival. Reads the snapshot the
/// app writes into the App Group; the app reloads the timeline whenever it changes.
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> RivalEntry {
        RivalEntry(date: Date(), snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (RivalEntry) -> Void) {
        completion(RivalEntry(date: Date(), snapshot: context.isPreview ? .sample : RivalSnapshotStore.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RivalEntry>) -> Void) {
        // Only the app knows when something changed, so no scheduled updates.
        completion(Timeline(entries: [RivalEntry(date: Date(), snapshot: RivalSnapshotStore.read())], policy: .never))
    }
}

struct RivalEntry: TimelineEntry {
    let date: Date
    /// `nil` before your first match.
    let snapshot: RivalSnapshot?
}

struct RivalWidgetEntryView: View {
    var entry: RivalEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snapshot = entry.snapshot {
            switch family {
            case .systemMedium:
                HStack(spacing: 16) {
                    RivalScore(snapshot: snapshot)
                    Divider()
                    RivalDetails(snapshot: snapshot)
                }
            default:
                RivalScore(snapshot: snapshot)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "person.2")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("Play a match to see your biggest rival.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

/// Avatar with initials, name, record (small widget, left half of the medium one).
private struct RivalScore: View {
    let snapshot: RivalSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                WidgetAvatar(initials: snapshot.initials, colorHex: snapshot.colorHex)
                Text(snapshot.name)
                    .font(.headline)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Text("You vs \(snapshot.name)")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            WidgetRecord(snapshot: snapshot)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// Medium widget, right half: last match and the sport you played most against them.
private struct RivalDetails: View {
    let snapshot: RivalSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let last = snapshot.lastMatch {
                let day = last.date.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US")))
                detail(title: "Last match", symbol: last.symbolName, text: last.sportName,
                       footnote: "\(last.scoreText) · \(day)", highlighted: last.outcome == "win")
            }
            if let top = snapshot.topSport {
                detail(title: "Most played", symbol: top.symbolName, text: top.name,
                       footnote: "\(top.wins) – \(top.losses)", highlighted: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func detail(title: String, symbol: String, text: String, footnote: String,
                        highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2.weight(.medium))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            Label(text, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            // A win in green, like the score in match lists.
            Text(footnote)
                .font(.caption.weight(highlighted ? .semibold : .regular))
                .foregroundStyle(highlighted ? WidgetColors.accent : .secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

/// "12 – 8": your number green when you lead, everything grey when tied (design.md §2.3).
private struct WidgetRecord: View {
    let snapshot: RivalSnapshot

    var body: some View {
        let base: Color = snapshot.leader == 0 ? .secondary : .primary
        let rest = String(snapshot.recordText.drop(while: { $0.isNumber }))
        HStack(spacing: 0) {
            Text("\(snapshot.wins)")
                .foregroundStyle(snapshot.leader == 1 ? WidgetColors.accent : base)
            Text(rest)
                .foregroundStyle(base)
        }
        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(snapshot.wins) wins, \(snapshot.losses) losses")
    }
}

/// Initials on a 15 % tint of the friend's color (design.md §2.4), no emojis.
private struct WidgetAvatar: View {
    let initials: String
    let colorHex: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let color = WidgetColors.color(hex: colorHex, whiteMix: colorScheme == .dark ? 0.35 : 0)
        Text(initials)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .frame(width: 32, height: 32)
            .background(color.opacity(0.15), in: Circle())
            .accessibilityHidden(true)
    }
}

/// The app's colors aren't in this bundle: the same values as design.md §2.
enum WidgetColors {
    /// #15803D light / #22C55E dark.
    static let accent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x5E / 255, alpha: 1)
            : UIColor(red: 0x15 / 255, green: 0x80 / 255, blue: 0x3D / 255, alpha: 1)
    })

    static func color(hex: String, whiteMix: Double) -> Color {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x6E6E73
        let channel = { (shift: UInt64) in
            let base = Double((value >> shift) & 0xFF) / 255
            return base + (1 - base) * whiteMix
        }
        return Color(.sRGB, red: channel(16), green: channel(8), blue: channel(0))
    }
}

struct RivalWidget: Widget {
    let kind: String = "RivalWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            RivalWidgetEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                // Tap: S2 of that friend.
                .widgetURL(entry.snapshot.map { FriendLink.url(for: $0.friendID) })
        }
        .configurationDisplayName("Biggest Rival")
        .description("Your score against the friend you play most.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

extension RivalSnapshot {
    /// Placeholder and widget gallery: sample data (design.md §9.4).
    static let sample = RivalSnapshot(
        friendID: UUID(), name: "Max", initials: "MK", colorHex: "4F6BED", wins: 12, losses: 9, draws: 0,
        lastMatch: .init(sportName: "Badminton", symbolName: "figure.badminton", scoreText: "2 – 1",
                         outcome: "win", date: Date()),
        topSport: .init(name: "Badminton", symbolName: "figure.badminton", wins: 8, losses: 5))
}

#Preview(as: .systemSmall) {
    RivalWidget()
} timeline: {
    RivalEntry(date: .now, snapshot: .sample)
    RivalEntry(date: .now, snapshot: nil)
}

#Preview(as: .systemMedium) {
    RivalWidget()
} timeline: {
    RivalEntry(date: .now, snapshot: .sample)
}
