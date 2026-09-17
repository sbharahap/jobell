import AppIntents
import JobFitKit
import SwiftUI
import WidgetKit

/// What the widget shows: jobs not applied to yet, soonest deadline first (brief 17).
struct UnappliedEntry: TimelineEntry {
    let date: Date
    let postings: [Item]
    let error: String?

    /// A plain value rather than the SwiftData object, because a timeline entry outlives the
    /// context that fetched it.
    struct Item: Identifiable {
        let id: String
        let title: String
        let company: String
        let deadline: Date?
    }
}

struct UnappliedProvider: TimelineProvider {
    func placeholder(in context: Context) -> UnappliedEntry {
        UnappliedEntry(date: Date(), postings: [
            .init(id: "1", title: "AI Engineer", company: "Gojek", deadline: Date().addingTimeInterval(86400)),
        ], error: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (UnappliedEntry) -> Void) {
        completion(load())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UnappliedEntry>) -> Void) {
        // Refreshed on the hour: a deadline moving from "in 2 days" to "tomorrow" matters, and
        // nothing here changes faster than that.
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        completion(Timeline(entries: [load()], policy: .after(next)))
    }

    private func load() -> UnappliedEntry {
        do {
            let postings = try PostingStore.unapplied(at: KnowledgeStore.defaultURL(), limit: 20).map {
                UnappliedEntry.Item(
                    id: $0.id, title: $0.title, company: $0.company, deadline: $0.deadline)
            }
            return UnappliedEntry(date: Date(), postings: postings, error: nil)
        } catch {
            // Brief 10 applies here too: a widget that silently shows nothing looks the same as
            // one with nothing to show.
            return UnappliedEntry(date: Date(), postings: [], error: error.localizedDescription)
        }
    }
}

struct UnappliedWidgetView: View {
    var entry: UnappliedEntry
    @Environment(\.widgetFamily) private var family

    /// Two rows fit a medium widget under the header; a large one takes more.
    private var shown: [UnappliedEntry.Item] {
        Array(entry.postings.prefix(family == .systemLarge ? 6 : 2))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 0) {
                if let error = entry.error {
                    Text(error).font(.caption2).foregroundStyle(.orange)
                } else if entry.postings.isEmpty {
                    Text("Nothing waiting. Analyse a posting and tap Track to add one.")
                        .font(.caption).foregroundStyle(Theme.inkSecondary)
                } else {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, posting in
                        if index > 0 { Rectangle().fill(Theme.ink.opacity(0.08)).frame(height: 1).padding(.vertical, 6) }
                        row(posting)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // White, with the header carrying the colour: seen at a glance among other widgets.
        .containerBackground(for: .widget) { Theme.surface }
    }

    /// Full-width JobFit blue, so the widget is recognised before it is read.
    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "briefcase.fill")
                .font(.caption.weight(.bold))
            Text("JOBFIT")
                .font(.subheadline.weight(.heavy))
                .tracking(1.2)
            Spacer()
            if entry.error == nil {
                Text(entry.postings.isEmpty ? "All done" : "\(entry.postings.count) to apply")
                    .font(.caption.weight(.semibold))
                    .opacity(0.9)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(Theme.brand)
    }

    private func row(_ posting: UnappliedEntry.Item) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(posting.company.isEmpty ? posting.title : posting.company)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if !posting.company.isEmpty {
                    Text(posting.title).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
                deadlineText(posting.deadline)
            }
            Spacer(minLength: 4)
            // The button is the App Intent. Tapping it records the application and refreshes
            // the widget, without the app being opened (brief 17).
            // Text, not Image(systemName: "checkmark"). The symbol renders as an orange
            // prohibition badge that will not take a press, while the same button with a text
            // label works. Measured twice, in both directions, with the intent unchanged.
            Button(intent: MarkAsAppliedIntent(postingID: posting.id)) {
                Text("Done")
            }
            .font(.caption.weight(.semibold))
            .tint(Theme.brand)
        }
    }

    @ViewBuilder
    private func deadlineText(_ deadline: Date?) -> some View {
        if let deadline {
            Text(deadline, style: .relative)
                .font(.caption2.weight(.medium))
                .foregroundStyle(deadline < Date().addingTimeInterval(86400 * 2) ? Color.orange : Theme.inkSecondary)
        } else {
            // Brief 13: a posting with no deadline says so. Inventing a date to make the
            // layout tidy would be inventing a fact.
            Text("No deadline").font(.caption2).foregroundStyle(Theme.inkSecondary)
        }
    }
}

struct JobFitWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JobFitUnapplied", provider: UnappliedProvider()) { entry in
            UnappliedWidgetView(entry: entry)
                // The background is white whatever the system appearance, so the text has to be
                // dark whatever it is too. In dark mode the rows were white on white.
                .environment(\.colorScheme, .light)
        }
        .configurationDisplayName("JobFit")
        .description("Jobs you are tracking but have not applied to, soonest deadline first.")
        .supportedFamilies([.systemMedium, .systemLarge])
        // The header runs edge to edge; the rows set their own padding.
        .contentMarginsDisabled()
    }
}

@main
struct JobFitWidgetBundle: WidgetBundle {
    var body: some Widget {
        JobFitWidget()
    }
}

nonisolated extension JobFitWidgetBundle: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [JobFitAppIntents.self] }
}
