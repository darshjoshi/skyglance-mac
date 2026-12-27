import OverheadKit
import SwiftUI
import UniformTypeIdentifiers

/// Everything that has passed where you could have seen it, and every type among them.
struct LogbookView: View {
    @ObservedObject var model: SkyModel

    private enum Page: String, CaseIterable {
        case passes = "Passes"
        case types = "Types"
    }

    @State private var page = Page.passes
    @State private var search = ""
    @State private var passes: [LoggedPass] = []
    @State private var types: [LoggedType] = []
    @State private var totals = LogbookTotals()
    @State private var confirmingClear = false
    @State private var problem: String?

    private static let maximumPasses = 500

    /// Everything the lists depend on, so one change of any of them reloads once.
    private struct Request: Equatable {
        let page: Page, search: String, revision: Int
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let problem = problem ?? model.logbookError {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            if totals.passes == 0 {
                empty
            } else {
                switch page {
                case .passes: passTable
                case .types: typeTable
                }
            }
            Divider()
            footer
        }
        .frame(minWidth: 640, minHeight: 320)
        .task(id: Request(page: page, search: search, revision: model.logbookRevision)) { load() }
        .confirmationDialog("Delete everything in the logbook?", isPresented: $confirmingClear) {
            Button("Delete \(totals.passes) Passes", role: .destructive) { model.clearLogbook() }
        } message: {
            Text("This can't be undone. Export it first if you want a copy.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Picker("Show", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Text(summary).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            TextField("Search", text: $search, prompt: Text("Registration, type or callsign"))
                .textFieldStyle(.roundedBorder).frame(width: 210)
        }
        .padding(10)
    }

    private var summary: String {
        guard let since = totals.since else { return "" }
        return "\(totals.types) types · \(totals.aircraft) aircraft · \(totals.passes) passes since "
            + since.formatted(date: .abbreviated, time: .omitted)
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.secondary)
            Text(model.keepsLogbook ? "Nothing logged yet" : "The logbook is off").font(.headline)
            Text(model.keepsLogbook
                 ? "Aircraft are added when they pass close enough to see, in daylight and clear of cloud."
                 : "Turn on Keep a Logbook in the panel's ⋯ menu.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var passTable: some View {
        Table(passes) {
            TableColumn("When") { p in
                Text(p.startedAt.formatted(date: .abbreviated, time: .shortened)).monospacedDigit()
            }
            .width(min: 175, ideal: 180)
            TableColumn("Aircraft") { p in
                HStack(spacing: 5) {
                    Text(p.label)
                    if p.isFirstOfAircraft && !p.isFirstOfType { NewBadge(text: "New") }
                }
            }
            .width(min: 90, ideal: 115)
            TableColumn("Type") { p in
                HStack(spacing: 5) {
                    Text(p.typeCode ?? "—").help(p.typeName ?? "")
                    if p.isFirstOfType { NewBadge(text: "New type") }
                }
            }
            .width(min: 100, ideal: 130)
            TableColumn("Callsign") { p in Text(p.callsign ?? "—") }
                .width(min: 60, ideal: 80)
            TableColumn("Closest") { p in
                Text(Distance.format(kilometres: p.closestKm)).monospacedDigit()
            }
            .width(min: 55, ideal: 65)
            TableColumn("Altitude") { p in
                Text("\((Int(p.altitudeFeet) / 100 * 100).formatted()) ft").monospacedDigit()
            }
            .width(min: 65, ideal: 75)
            TableColumn("Looking") { p in
                Text("\(Geometry.compassPoint(p.bearingDegrees)), \(Int(p.elevationDegrees))° up")
            }
            .width(min: 80, ideal: 105)
        }
    }

    private var typeTable: some View {
        Table(types) {
            TableColumn("Type") { t in Text(t.typeCode) }.width(min: 50, ideal: 60)
            TableColumn("Name") { t in Text(t.typeName ?? "—") }.width(min: 160, ideal: 260)
            TableColumn("First seen") { t in
                Text(t.firstSeen.formatted(date: .abbreviated, time: .omitted))
            }
            TableColumn("Last seen") { t in
                Text(t.lastSeen.formatted(date: .abbreviated, time: .omitted))
            }
            TableColumn("Aircraft") { t in Text(t.aircraft.formatted()).monospacedDigit() }
            TableColumn("Passes") { t in Text(t.passes.formatted()).monospacedDigit() }
        }
    }

    private var footer: some View {
        HStack {
            Text(page == .passes && passes.count == Self.maximumPasses
                 ? "Showing the latest \(Self.maximumPasses). Export has them all."
                 : "Kept only on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Clear…") { confirmingClear = true }
            Button("Export CSV…") { export() }
        }
        .disabled(totals.passes == 0)
        .padding(10)
    }

    private func load() {
        guard let logbook = model.logbook else { return }
        do {
            totals = try logbook.totals()
            switch page {
            case .passes: passes = try logbook.passes(matching: search, limit: Self.maximumPasses)
            case .types: types = try logbook.types(matching: search)
            }
            problem = nil
        } catch {
            problem = "The logbook could not be read: \(error)"
        }
    }

    private func export() {
        guard let logbook = model.logbook else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SkyGlance logbook.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        // Both feeds attach conditions to their data, and an export is where it leaves the app.
        panel.message = "Flight data from adsb.fi (personal, non-commercial use) and adsb.lol (ODbL). Credit them if you share it."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try logbook.csv().write(to: url, atomically: true, encoding: .utf8)
            problem = nil
        } catch {
            problem = "The export failed: \(error.localizedDescription)"
        }
    }
}

struct NewBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Color.accentColor.opacity(0.18), in: Capsule())
            .foregroundStyle(Color.accentColor)
            .fixedSize()
    }
}
