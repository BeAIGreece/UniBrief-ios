import Foundation
import SwiftData
import WidgetKit

private struct WidgetSnapshotPayload: Codable {
    let followedFeedCount: Int
    let articles: [WidgetArticlePayload]
}

private struct WidgetArticlePayload: Codable {
    let id: String
    let title: String
    let link: String
    let publishedAt: Date
    let feedName: String
    let universityName: String
    let thumbnailURL: String?
}

enum WidgetSnapshotStore {
    static func write(from context: ModelContext) {
        guard let defaults = UserDefaults(suiteName: "group.eu.unibrief"),
              let feeds = try? context.fetch(FetchDescriptor<FollowedFeed>()),
              let cached = try? context.fetch(FetchDescriptor<CachedArticle>()) else { return }
        let followedURLs = Set(feeds.map(\.rssURL))
        let articles = cached
            .filter { !$0.read && followedURLs.contains($0.feedURL) }
            .sorted { $0.publishedAt > $1.publishedAt }
            .prefix(5)
            .map {
                WidgetArticlePayload(
                    id: $0.id,
                    title: $0.title,
                    link: $0.link,
                    publishedAt: $0.publishedAt,
                    feedName: $0.feedNameEN ?? $0.feedName,
                    universityName: $0.universityName,
                    thumbnailURL: $0.thumbnailURL
                )
            }
        let payload = WidgetSnapshotPayload(followedFeedCount: feeds.count, articles: Array(articles))
        guard let data = try? JSONEncoder().encode(payload) else { return }
        defaults.set(data, forKey: "widgetSnapshot")
        WidgetCenter.shared.reloadAllTimelines()
    }
}
