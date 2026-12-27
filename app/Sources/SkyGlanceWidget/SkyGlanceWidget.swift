import OverheadKit
import SwiftUI
import WidgetKit

/// The best aircraft in view, on the desktop or in Notification Centre.
///
/// The widget never talks to a flight feed. SkyGlance writes a small snapshot
/// after each poll and asks for a reload when the answer changes; this reads it.
/// A widget is redrawn on the system's schedule, minutes apart at best, so it is
/// the at-rest surface. "Look up now" stays with the alert card.
struct SkyEntry: TimelineEntry {
    let date: Date
    /// Nil when SkyGlance has written nothing, or is not running.
    let snapshot: SharedSnapshot?
    /// False once the snapshot is too old to point at the sky with.
    let isCurrent: Bool

    static let sample = SkyEntry(
        date: Date(),
        snapshot: SharedSnapshot(capturedAt: Date(), aircraftInRange: 12,
                                 best: .init(label: "UAE201", typeCode: "A388", typeName: "Airbus A380-800",
                                             lookDirection: "WSW", elevationDegrees: 59, obstruction: nil)),
        isCurrent: true)
}

struct SkyProvider: TimelineProvider {
    func placeholder(in context: Context) -> SkyEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (SkyEntry) -> Void) {
        completion(context.isPreview ? .sample : entries(now: Date())[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SkyEntry>) -> Void) {
        // Reloaded by the app when the best aircraft changes. The policy below is
        // only the fallback for when the app has quit and can no longer ask.
        completion(Timeline(entries: entries(now: Date()), policy: .after(Date().addingTimeInterval(15 * 60))))
    }

    /// What to show now, and a second entry for the moment the snapshot goes
    /// stale, so the widget stops pointing at an aircraft that has left even if
    /// nothing reloads it.
    private func entries(now: Date) -> [SkyEntry] {
        guard let folder = SharedSnapshot.sharedFolder(),
              let snapshot = SharedSnapshot.read(from: folder) else {
            return [SkyEntry(date: now, snapshot: nil, isCurrent: false)]
        }
        guard snapshot.isCurrent(at: now) else {
            return [SkyEntry(date: now, snapshot: snapshot, isCurrent: false)]
        }
        return [SkyEntry(date: now, snapshot: snapshot, isCurrent: true),
                SkyEntry(date: snapshot.capturedAt.addingTimeInterval(SharedSnapshot.lifetime),
                         snapshot: snapshot, isCurrent: false)]
    }
}

struct SkyWidgetView: View {
    let entry: SkyEntry
    @Environment(\.widgetFamily) private var family
    private let theme = SkyTheme.night

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(eyebrow)
                .font(SkyFont.caption)
                .foregroundStyle(isBest ? SkyTheme.amber : theme.mute)
            Text(headline)
                .font(SkyFont.headline(family == .systemSmall ? 24 : 30))
                .foregroundStyle(theme.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Text(detail)
                .font(SkyFont.label)
                .foregroundStyle(theme.mute)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            LinearGradient(stops: theme.sky, startPoint: .top, endPoint: .bottom)
        }
    }

    private var best: SharedSnapshot.Best? { entry.isCurrent ? entry.snapshot?.best : nil }
    private var isBest: Bool { best != nil && best?.obstruction == nil }

    private var eyebrow: String {
        guard entry.snapshot != nil else { return "SkyGlance" }
        guard entry.isCurrent else { return "Not updating" }
        return isBest ? "Best in view" : "Your sky"
    }

    private var headline: String {
        guard entry.snapshot != nil else { return "Open SkyGlance" }
        guard entry.isCurrent else { return "SkyGlance isn't running" }
        guard let best else { return "Nothing worth a look" }
        return best.typeName ?? best.typeCode ?? best.label
    }

    private var detail: String {
        guard let snapshot = entry.snapshot else { return "to see what is overhead." }
        guard entry.isCurrent else { return "Open it to see your sky again." }
        let count = "\(snapshot.aircraftInRange) in range"
        guard let best else { return count }
        if let obstruction = best.obstruction { return "\(best.label), \(obstruction)" }
        return "\(best.label). Look \(best.lookDirection), \(Int(best.elevationDegrees.rounded()))° up. \(count)."
    }
}

@main
struct SkyGlanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BestInView", provider: SkyProvider()) { entry in
            SkyWidgetView(entry: entry)
        }
        .configurationDisplayName("Best in view")
        .description("The aircraft most worth looking up for, and where to look.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
