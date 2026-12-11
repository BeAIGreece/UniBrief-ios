import WidgetKit
import SwiftUI

private struct WidgetArticle: Codable, Identifiable {
    var id: String
    var title: String
    var link: String
    var publishedAt: Date
    var feedName: String
    var universityName: String
    var thumbnailURL: String?
}

private struct WidgetSnapshot: Codable {
    var followedFeedCount: Int
    var articles: [WidgetArticle]
}

private struct UniBriefEntry: TimelineEntry {
    let date: Date
    let followedFeedCount: Int
    let articles: [WidgetArticle]
}

private struct UniBriefProvider: TimelineProvider {
    func placeholder(in context: Context) -> UniBriefEntry {
        UniBriefEntry(date: .now, followedFeedCount: 1, articles: [
            WidgetArticle(id: "sample", title: "University news", link: "", publishedAt: .now, feedName: "Department", universityName: "University", thumbnailURL: nil)
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (UniBriefEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UniBriefEntry>) -> Void) {
        let entry = loadEntry()
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(60 * 60 * 2))))
    }

    private func loadEntry() -> UniBriefEntry {
        let decoder = JSONDecoder()
        let snapshot: WidgetSnapshot?
        if let data = UserDefaults(suiteName: "group.eu.unibrief")?.data(forKey: "widgetSnapshot") {
            snapshot = try? decoder.decode(WidgetSnapshot.self, from: data)
        } else {
            snapshot = nil
        }
        return UniBriefEntry(date: .now, followedFeedCount: snapshot?.followedFeedCount ?? 0, articles: snapshot?.articles ?? [])
    }
}

private struct UniBriefWidgetView: View {
    var entry: UniBriefProvider.Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("UniBrief", systemImage: "newspaper")
                    .font(.headline)
                Spacer()
                Text("Unread").font(.caption).foregroundStyle(.secondary)
            }
            if entry.followedFeedCount == 0 {
                ContentUnavailableView("Follow a department", systemImage: "dot.radiowaves.left.and.right", description: Text("Follow a feed in UniBrief to see its latest news here."))
                    .font(.caption)
            } else if entry.articles.isEmpty {
                ContentUnavailableView("Nothing new", systemImage: "checkmark.circle", description: Text("Refresh your feeds in UniBrief."))
                    .font(.caption)
            } else {
                ForEach(Array(entry.articles.prefix(family == .systemLarge ? 5 : 3))) { article in
                    HStack(spacing: 8) {
                        if let urlString = article.thumbnailURL, let url = URL(string: urlString) {
                            AsyncImage(url: url) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                RoundedRectangle(cornerRadius: 5).fill(.quaternary)
                            }
                            .frame(width: 42, height: 38).clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(article.title).font(.caption).fontWeight(.semibold).lineLimit(2)
                            Text("\(article.universityName) · \(article.feedName)")
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text(article.publishedAt, style: .relative)
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .widgetURL(URL(string: "unibrief://home"))
    }
}

struct UniBriefWidget: Widget {
    let kind = "UniBriefWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: UniBriefProvider()) { entry in
            UniBriefWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("UniBrief News")
        .description("Recent unread articles from your followed university feeds.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}
