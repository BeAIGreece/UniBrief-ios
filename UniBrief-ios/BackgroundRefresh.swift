import BackgroundTasks
import SwiftData
import UserNotifications
import UIKit
import WidgetKit

private final class BackgroundRefreshCompletionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isCompleted = false

    func complete(_ task: BGTask, success: Bool) {
        lock.lock()
        defer { lock.unlock() }

        guard !isCompleted else { return }
        isCompleted = true
        task.setTaskCompleted(success: success)
    }
}

enum BackgroundRefreshController {
    static let taskIdentifier = "eu.unibrief.app.refresh"

    static func register() {
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            schedule()
            let completionGate = BackgroundRefreshCompletionGate()
            let work = Task { @MainActor in
                let succeeded = await refreshFollowedFeeds()
                completionGate.complete(refreshTask, success: succeeded)
            }
            refreshTask.expirationHandler = {
                work.cancel()
                completionGate.complete(refreshTask, success: false)
            }
        }
        if !registered { NSLog("UniBrief: background refresh registration failed.") }
    }

    static func schedule() {
        guard UserDefaults.standard.object(forKey: "backgroundRefreshEnabled") as? Bool ?? true else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 60 * 60)
        Task {
            do {
                if #available(iOS 27.0, *) {
                    try await BGTaskScheduler.shared.submitTaskRequest(request)
                } else {
                    try BGTaskScheduler.shared.submit(request)
                }
            } catch {
                NSLog("UniBrief: background refresh scheduling failed: %@", error.localizedDescription)
            }
        }
    }

    @MainActor
    @discardableResult
    static func refreshFollowedFeeds() async -> Bool {
        let container: ModelContainer
        do {
            container = try ModelContainer(for: SavedArticle.self, FollowedFeed.self, CachedArticle.self)
        } catch {
            NSLog("UniBrief: unable to open the local article store: %@", error.localizedDescription)
            return false
        }

        return await refreshFollowedFeeds(in: ModelContext(container))
    }

    @MainActor
    @discardableResult
    static func refreshFollowedFeeds(in context: ModelContext) async -> Bool {
        let feeds = (try? context.fetch(FetchDescriptor<FollowedFeed>())) ?? []
        var allSucceeded = true
        var notificationsByFeed: [(FollowedFeed, [CachedArticle])] = []

        for feed in feeds {
            if Task.isCancelled { return false }
            let feedURL = feed.rssURL
            let existing = (try? context.fetch(FetchDescriptor<CachedArticle>(predicate: #Predicate { $0.feedURL == feedURL }))) ?? []
            let oldIDs = Set(existing.map(\.id))
            do {
                let value = Feed(name: feed.name, name_en: feed.nameEN, rss_url: feed.rssURL, type: feed.type)
                let fetched = try await FeedService().articles(from: value)
                var newArticles: [CachedArticle] = []
                for article in fetched {
                    if Task.isCancelled { return false }
                    let articleID = article.id
                    if let cached = existing.first(where: { $0.id == articleID }) {
                        cached.title = article.title
                        cached.publishedAt = article.date ?? .distantPast
                        cached.articleDescription = article.summary
                        cached.thumbnailURL = article.thumbnail?.absoluteString
                        cached.fetchedAt = .now
                    } else {
                        let cached = CachedArticle(article: article, followedFeed: feed)
                        context.insert(cached)
                        if !oldIDs.contains(articleID) { newArticles.append(cached) }
                    }
                }
                if !newArticles.isEmpty { notificationsByFeed.append((feed, newArticles)) }
                try context.save()
            } catch {
                allSucceeded = false
                NSLog("UniBrief: feed refresh failed for %@: %@", feed.rssURL, error.localizedDescription)
            }
        }

        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "lastRefreshDate")
        await postNotifications(for: notificationsByFeed)
        WidgetSnapshotStore.write(from: context)
        return allSucceeded
    }

    private static func postNotifications(for updates: [(FollowedFeed, [CachedArticle])]) async {
        guard UserDefaults.standard.bool(forKey: "notificationsEnabled") else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        for (feed, articles) in updates {
            let content = UNMutableNotificationContent()
            let feedLabel = feed.nameEN ?? feed.name
            content.title = "\(articles.count) new \(articles.count == 1 ? "article" : "articles") in \(feedLabel) — \(feed.universityShort)"
            content.body = articles.count == 1 ? articles[0].title : "Open UniBrief to read the latest articles."
            content.threadIdentifier = feed.id
            if articles.count == 1, let article = articles.first {
                content.userInfo = ["articleURL": article.link, "articleTitle": article.title, "feedURL": feed.rssURL]
            } else {
                content.userInfo = ["feedURL": feed.rssURL]
            }
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
    }
}

final class UniBriefAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BackgroundRefreshController.register()
        UNUserNotificationCenter.current().delegate = self
        BackgroundRefreshController.schedule()
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        BackgroundRefreshController.schedule()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let articleURL = info["articleURL"] as? String {
            UserDefaults.standard.set(articleURL, forKey: "pendingNotificationArticleURL")
            UserDefaults.standard.set(info["articleTitle"] as? String ?? "Article", forKey: "pendingNotificationArticleTitle")
        } else if let feedURL = info["feedURL"] as? String {
            UserDefaults.standard.set(feedURL, forKey: "pendingNotificationFeedURL")
        }
        NotificationCenter.default.post(name: Notification.Name("UniBriefNotificationTapped"), object: nil)
        completionHandler()
    }
}
