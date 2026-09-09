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
            let postings = try PostingStore.unapplied(at: KnowledgeStore.defaultURL()).map {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Not applied yet")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if let error = entry.error {
                Text(error).font(.caption2).foregroundStyle(.orange)
            } else if entry.postings.isEmpty {
                Text("Nothing waiting. Analyse a posting to add one.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                ForEach(entry.postings) { posting in
                    row(posting)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func row(_ posting: UnappliedEntry.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(posting.company).font(.caption.weight(.medium)).lineLimit(1)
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
            .font(.caption2)
        }
    }

    @ViewBuilder
    private func deadlineText(_ deadline: Date?) -> some View {
        if let deadline {
            Text(deadline, style: .relative)
                .font(.caption2)
                .foregroundStyle(deadline < Date().addingTimeInterval(86400 * 2) ? .orange : .secondary)
        } else {
            // Brief 13: a posting with no deadline says so. Inventing a date to make the
            // layout tidy would be inventing a fact.
            Text("no deadline").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct JobFitWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JobFitUnapplied", provider: UnappliedProvider()) { entry in
            UnappliedWidgetView(entry: entry)
        }
        .configurationDisplayName("Not applied yet")
        .description("Jobs you have analysed but not applied to, soonest deadline first.")
        .supportedFamilies([.systemMedium, .systemLarge])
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
