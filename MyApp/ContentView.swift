import SwiftUI
import SwiftData
import WebKit
import UserNotifications
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

private let apiBaseURL = URL(string: "https://api-rss-feeds.unibrief.eu/")

struct Country: Decodable, Identifiable, Hashable {
    var name: String
    var code: String
    var file: String
    var id: String { code }
}

struct University: Decodable, Identifiable, Hashable {
    var name: String
    var short: String
    var domain: String
    var file: String
    var id: String { short }
}

struct Feed: Decodable, Identifiable, Hashable {
    var name: String
    var name_en: String?
    var rss_url: String
    var type: String
    var id: String { rss_url }
    var displayName: String { name_en.map { "\(name) · \($0)" } ?? name }
}

struct Article: Identifiable, Hashable {
    var title: String
    var link: URL
    var date: Date?
    var summary: String
    var thumbnail: URL?
    var author: String?
    var guid: String? = nil
    var id: String { guid?.nilIfEmpty ?? link.absoluteString }
}

@Model
final class FollowedFeed {
    @Attribute(.unique) var id: String
    var rssURL: String
    var name: String
    var nameEN: String?
    var type: String
    var universityShort: String
    var universityName: String
    var domain: String
    var followedAt: Date

    init(feed: Feed, university: University) {
        rssURL = feed.rss_url
        id = "\(university.short)|\(feed.rss_url)"
        name = feed.name
        nameEN = feed.name_en
        type = feed.type
        universityShort = university.short
        universityName = university.name
        domain = university.domain
        followedAt = .now
    }
}

@Model
final class CachedArticle {
    @Attribute(.unique) var id: String
    var title: String
    var link: String
    var publishedAt: Date
    var articleDescription: String
    var thumbnailURL: String?
    var feedURL: String
    var feedName: String
    var feedNameEN: String?
    var feedType: String
    var universityShort: String
    var universityName: String
    var read: Bool
    var fetchedAt: Date

    init(article: Article, followedFeed: FollowedFeed) {
        id = article.id
        title = article.title
        link = article.link.absoluteString
        publishedAt = article.date ?? .distantPast
        articleDescription = article.summary
        thumbnailURL = article.thumbnail?.absoluteString
        feedURL = followedFeed.rssURL
        feedName = followedFeed.name
        feedNameEN = followedFeed.nameEN
        feedType = followedFeed.type
        universityShort = followedFeed.universityShort
        universityName = followedFeed.universityName
        read = false
        fetchedAt = .now
    }
}

@Model
final class SavedArticle {
    @Attribute(.unique) var link: String
    var title: String
    var publishedAt: Date?
    var feedName: String
    var universityShort: String
    var thumbnailURL: String?
    init(_ article: Article, feed: String, university: String) {
        link = article.link.absoluteString
        title = article.title
        publishedAt = article.date
        feedName = feed
        universityShort = university
        thumbnailURL = article.thumbnail?.absoluteString
    }
}

enum APIError: LocalizedError {
    case invalidURL, badResponse, parsing
    var errorDescription: String? {
        switch self {
        case .invalidURL: "The feed URL is invalid."
        case .badResponse: "The server returned an unexpected response."
        case .parsing: "The feed could not be read."
        }
    }
}

struct APIClient {
    func resolve(_ file: String, relativeTo currentURL: URL) throws -> URL {
        guard let url = URL(string: file, relativeTo: currentURL)?.absoluteURL else { throw APIError.invalidURL }
        return url
    }

    func fetch<T: Decodable>(_ type: T.Type, at url: URL) async throws -> T {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.badResponse }
        return try JSONDecoder().decode(type, from: data)
    }

    func countries() async throws -> [Country] {
        guard let apiBaseURL else { throw APIError.invalidURL }
        return try await fetch([Country].self, at: resolve("countries.json", relativeTo: apiBaseURL))
    }

    func universities(in country: Country) async throws -> [University] {
        guard let apiBaseURL else { throw APIError.invalidURL }
        let countriesURL = try resolve("countries.json", relativeTo: apiBaseURL)
        return try await fetch([University].self, at: resolve(country.file, relativeTo: countriesURL))
    }

    func feeds(for university: University) async throws -> [Feed] {
        guard let apiBaseURL else { throw APIError.invalidURL }
        let current = try resolve("gr.json", relativeTo: apiBaseURL)
        return try await fetch([Feed].self, at: resolve(university.file, relativeTo: current))
    }
}

struct FeedService {
    func articles(from feed: Feed) async throws -> [Article] {
        guard let url = URL(string: feed.rss_url) else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.badResponse }
        let parser = FeedXMLParser(baseURL: url)
        guard parser.parse(data) else { throw APIError.parsing }
        var seenIDs = Set<String>()
        return parser.articles.filter { seenIDs.insert($0.id).inserted }
    }
}

private final class FeedXMLParser: NSObject, XMLParserDelegate {
    let baseURL: URL
    var articles: [Article] = []
    private var current: [String: String] = [:]
    private var activeField: String?
    private var text = ""
    private var inItem = false

    init(baseURL: URL) { self.baseURL = baseURL }

    func parse(_ data: Data) -> Bool {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldResolveExternalEntities = false
        return parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let element = elementName.lowercased()
        if element == "item" || element == "entry" { inItem = true; current = [:] }
        guard inItem else { return }
        if ["title", "link", "guid", "id", "description", "content:encoded", "content", "summary", "pubdate", "published", "updated", "dc:date", "author", "name", "dc:creator", "creator"].contains(element) {
            activeField = element
            text = ""
        }
        if element == "link", let href = attributes["href"] { current["link"] = href }
        if element == "enclosure", let url = attributes["url"], attributes["type"]?.hasPrefix("image/") == true { current["thumbnail"] = url }
        if element == "media:thumbnail" || element == "thumbnail", let url = attributes["url"] { current["thumbnail"] = url }
        if (element == "media:content" || element == "content"), let url = attributes["url"], attributes["medium"] == "image" { current["thumbnail"] = url }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { if activeField != nil { text += string } }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let element = elementName.lowercased()
        if let field = activeField, field == element {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                if field == "link", current["link"] == nil { current["link"] = value }
                else if field == "name" || field == "dc:creator" || field == "creator" { current["author"] = value }
                else { current[field] = value }
            }
            activeField = nil
            text = ""
        }
        if element == "item" || element == "entry" { addCurrent(); inItem = false }
    }

    private func addCurrent() {
        guard let raw = current["link"], let link = URL(string: raw, relativeTo: baseURL)?.absoluteURL,
              let title = current["title"]?.htmlDecoded.nilIfEmpty else { return }
        let rawDate = current["pubdate"] ?? current["published"] ?? current["updated"] ?? current["dc:date"]
        let date = rawDate.flatMap(Self.parseDate)
        let content = current["content:encoded"] ?? current["description"] ?? current["summary"] ?? current["content"] ?? ""
        let decoded = content.htmlDecoded
        var imageURL = current["thumbnail"]
        if imageURL == nil, let match = decoded.range(of: #"<img[^>]+src=[\"']([^\"']+)[\"']"#, options: [.regularExpression, .caseInsensitive]) {
            let tag = String(decoded[match])
            if let range = tag.range(of: #"src=[\"']([^\"']+)[\"']"#, options: [.regularExpression, .caseInsensitive]) {
                imageURL = String(tag[range]).dropFirst(5).dropLast().description
            }
        }
        let thumbnail = imageURL.flatMap { URL(string: $0, relativeTo: baseURL)?.absoluteURL }
        let clean = decoded.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression).htmlDecoded
        articles.append(Article(title: title, link: link, date: date, summary: clean, thumbnail: thumbnail, author: current["author"], guid: current["guid"] ?? current["id"]))
    }

    nonisolated private static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "yyyy-MM-dd HH:mm:ss"] {
            let parser = DateFormatter()
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.dateFormat = format
            if let date = parser.date(from: value) { return date }
        }
        return nil
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
    var htmlDecoded: String {
        guard let data = data(using: .utf8),
              let result = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil) else { return self }
        return result.string
    }
}

@Observable
final class BrowseModel {
    var countries: [Country] = []
    var universities: [University] = []
    var feeds: [Feed] = []
    var articles: [Article] = []
    var isLoading = false
    var error: String?
    private let api = APIClient()
    private let feedService = FeedService()

    func loadCountries() async { await load { countries = try await api.countries() } }
    func loadUniversities(_ country: Country) async { await load { universities = try await api.universities(in: country) } }
    func loadFeeds(_ university: University) async {
        await load {
            feeds = try await api.feeds(for: university).sorted { ($0.type == "main") && ($1.type != "main") }
        }
    }
    func loadArticles(_ feed: Feed) async { await load { articles = try await feedService.articles(from: feed) } }

    private func load(_ operation: () async throws -> Void) async {
        isLoading = true
        error = nil
        do { try await operation() } catch { self.error = error.localizedDescription }
        isLoading = false
    }
}

private struct NotificationFeedListView: View {
    let feedURL: String
    @Query(sort: \CachedArticle.publishedAt, order: .reverse) private var cachedArticles: [CachedArticle]

    private var articles: [CachedArticle] { cachedArticles.filter { $0.feedURL == feedURL } }

    var body: some View {
        List {
            if articles.isEmpty {
                ContentUnavailableView("No cached articles", systemImage: "wifi.exclamationmark", description: Text("This feed may have been removed or is unavailable offline."))
            }
            ForEach(articles) { item in
                NavigationLink {
                    ReaderView(article: item.asArticle, cachedArticleID: item.id)
                } label: {
                    CachedArticleRow(item: item)
                }
            }
        }
        .navigationTitle(articles.first?.feedNameEN ?? articles.first?.feedName ?? "Feed articles")
    }
}

struct HomeTimelineView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var followedFeeds: [FollowedFeed]
    @Query(sort: \CachedArticle.publishedAt, order: .reverse) private var cachedArticles: [CachedArticle]
    @State private var unreadOnly = false
    @State private var isRefreshing = false
    @State private var search = ""
    @State private var feedErrors: [String: String] = [:]

    private var activeArticles: [CachedArticle] {
        let followedURLs = Set(followedFeeds.map(\.rssURL))
        return cachedArticles.filter { item in
            followedURLs.contains(item.feedURL) &&
            (!unreadOnly || !item.read) &&
            (search.isEmpty || item.title.localizedCaseInsensitiveContains(search) || item.articleDescription.localizedCaseInsensitiveContains(search))
        }
    }

    private var unreadCount: Int {
        cachedArticles.filter { article in
            !article.read && followedFeeds.contains(where: { $0.rssURL == article.feedURL })
        }.count
    }

    private var followedFeedRefreshKey: String {
        followedFeeds.map(\.rssURL).sorted().joined(separator: "|")
    }

    var body: some View {
        List {
            if followedFeeds.isEmpty {
                ContentUnavailableView("Follow a department", systemImage: "dot.radiowaves.left.and.right", description: Text("Visit Browse and tap Follow beside a department feed to build your Home timeline."))
            } else if activeArticles.isEmpty {
                if cachedArticles.filter({ article in followedFeeds.contains(where: { $0.rssURL == article.feedURL }) }).isEmpty {
                    if isRefreshing {
                        ForEach(0..<5, id: \.self) { _ in ArticleSkeletonRow() }
                    } else {
                        ContentUnavailableView("Nothing fetched yet", systemImage: "arrow.clockwise", description: Text("Pull to refresh your followed feeds."))
                    }
                } else if unreadOnly {
                    ContentUnavailableView("All caught up", systemImage: "checkmark.circle", description: Text("There are no unread articles."))
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }

            ForEach(activeArticles) { item in
                VStack(alignment: .leading, spacing: 5) {
                    NavigationLink {
                        ReaderView(article: item.asArticle, cachedArticleID: item.id)
                    } label: {
                        CachedArticleRow(item: item)
                    }
                }
            }
            ForEach(feedErrors.keys.sorted(), id: \.self) { feedURL in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Label(followedFeeds.first(where: { $0.rssURL == feedURL })?.name ?? "Feed unavailable", systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                        Text(feedErrors[feedURL] ?? "Unable to refresh this feed.")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Button("Retry") { Task { await refresh(feed: followedFeeds.first(where: { $0.rssURL == feedURL })) } }
                        .font(.caption)
                }
                .accessibilityElement(children: .contain)
            }
        }
        .listStyle(.plain)
        .navigationTitle("Home")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Picker("Articles", selection: $unreadOnly) {
                    Text("All").tag(false)
                    Text("Unread").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Mark all as read", systemImage: "checkmark.circle") {
                    for item in cachedArticles where !item.read && followedFeeds.contains(where: { $0.rssURL == item.feedURL }) { item.read = true }
                    try? modelContext.save()
                    WidgetSnapshotStore.write(from: modelContext)
                }
                .labelStyle(.iconOnly)
                .accessibilityLabel("Mark all as read")
                .disabled(unreadCount == 0)
            }
        }
        .searchable(text: $search, prompt: "Search cached articles")
        .refreshable { await refreshAll() }
        .task(id: followedFeedRefreshKey) {
            try? await UNUserNotificationCenter.current().setBadgeCount(unreadCount)
            if followedFeeds.contains(where: { feed in !cachedArticles.contains(where: { $0.feedURL == feed.rssURL }) }) {
                await refreshAll()
            }
        }
        .onChange(of: unreadCount) { _, count in
            Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
        }
    }

    private func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        feedErrors = [:]
        for feed in followedFeeds { await refresh(feed: feed) }
        isRefreshing = false
    }

    private func refresh(feed: FollowedFeed?) async {
        guard let feed else { return }
        let value = Feed(name: feed.name, name_en: feed.nameEN, rss_url: feed.rssURL, type: feed.type)
        do {
            let articles = try await FeedService().articles(from: value)
            for article in articles {
                let articleID = article.id
                let descriptor = FetchDescriptor<CachedArticle>(predicate: #Predicate { $0.id == articleID })
                if let existing = try? modelContext.fetch(descriptor).first {
                    existing.title = article.title
                    existing.publishedAt = article.date ?? .distantPast
                    existing.articleDescription = article.summary
                    existing.thumbnailURL = article.thumbnail?.absoluteString
                    existing.fetchedAt = .now
                } else {
                    modelContext.insert(CachedArticle(article: article, followedFeed: feed))
                }
            }
            feedErrors[feed.rssURL] = nil
            try modelContext.save()
            WidgetSnapshotStore.write(from: modelContext)
        } catch {
            feedErrors[feed.rssURL] = error.localizedDescription
        }
    }
}

private struct ArticleSkeletonRow: View {
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8).fill(.quaternary).frame(width: 78, height: 70)
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(height: 14)
                RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(height: 10)
            }
        }.redacted(reason: .placeholder)
    }
}

private struct CachedArticleRow: View {
    let item: CachedArticle
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: item.thumbnailURL.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary).overlay(Image(systemName: "newspaper").foregroundStyle(.secondary))
            }
            .frame(width: 78, height: 70).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title).font(item.read ? .body : .headline).fontWeight(item.read ? .regular : .semibold).lineLimit(3)
                Text("\(item.universityName) · \(item.feedNameEN ?? item.feedName)").font(.caption).foregroundStyle(.secondary)
                if item.publishedAt != .distantPast { Text(item.publishedAt.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(.secondary) }
                if !item.articleDescription.isEmpty { Text(item.articleDescription).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            }
            if !item.read { Circle().fill(.tint).frame(width: 8, height: 8).accessibilityLabel("Unread") }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.read ? "Read" : "Unread"), \(item.title), \(item.universityName), \(item.feedName), \(item.publishedAt.formatted(date: .abbreviated, time: .omitted))")
    }
}

private extension CachedArticle {
    var asArticle: Article {
        Article(title: title, link: URL(string: link) ?? URL(fileURLWithPath: "/"), date: publishedAt == .distantPast ? nil : publishedAt, summary: articleDescription, thumbnail: thumbnailURL.flatMap(URL.init(string:)), author: nil)
    }
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var browse = BrowseModel()
    @State private var selectedTab = "home"
    @State private var notificationArticle: Article?
    @State private var notificationFeedURL: String?
    @Environment(\.scenePhase) private var scenePhase
    @Query private var followedFeeds: [FollowedFeed]
    @Query private var cachedArticles: [CachedArticle]

    private var unreadCount: Int {
        cachedArticles.filter { item in !item.read && followedFeeds.contains(where: { $0.rssURL == item.feedURL }) }.count
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack { HomeTimelineView() }
                .tabItem { Label("Home", systemImage: "house") }
                .badge(unreadCount == 0 ? nil : "\(unreadCount)")
                .tag("home")
            NavigationStack {
                List {
                    Section {
                        ForEach(browse.countries) { country in
                            NavigationLink(value: country) {
                                Label(country.name, systemImage: "globe.europe.africa")
                            }
                        }
                    } header: { Text("Countries") }

                    if browse.isLoading && browse.countries.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                    if let error = browse.error { errorRow(error) { Task { await browse.loadCountries() } } }
                    Section {
                        if let privacyURL = URL(string: "https://api-rss-feeds.unibrief.eu/privacy.html") {
                            Link(destination: privacyURL) { Label("Privacy policy", systemImage: "hand.raised") }
                        }
                    } footer: { Text("News from university feeds across Europe.") }
                }
                .navigationTitle("UniBrief")
                .navigationDestination(for: Country.self) { country in UniversityListView(country: country, browse: browse) }
                .task { if browse.countries.isEmpty { await browse.loadCountries() } }
            }
            .tabItem { Label("Browse", systemImage: "square.grid.2x2") }
            .tag("browse")
            NavigationStack { BookmarkListView() }
                .tabItem { Label("Bookmarks", systemImage: "bookmark") }
                .tag("bookmarks")
            NavigationStack { SettingsView() }
                .tabItem { Label("Settings", systemImage: "gear") }
                .tag("settings")
        }
        .tint(Color(red: 0.18, green: 0.39, blue: 0.72))
        .onAppear { handlePendingNotification() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("UniBriefNotificationTapped"))) { _ in
            handlePendingNotification()
        }
        .onOpenURL { _ in selectedTab = "home" }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                WidgetSnapshotStore.write(from: modelContext)
                handlePendingNotification()
            }
        }
        .sheet(item: $notificationArticle) { article in
            NavigationStack { ReaderView(article: article) }
        }
        .sheet(isPresented: Binding(
            get: { notificationFeedURL != nil },
            set: { if !$0 { notificationFeedURL = nil } }
        )) {
            if let feedURL = notificationFeedURL {
                NavigationStack { NotificationFeedListView(feedURL: feedURL) }
            }
        }
    }

    private func handlePendingNotification() {
        selectedTab = "home"
        if let link = UserDefaults.standard.string(forKey: "pendingNotificationArticleURL"), let url = URL(string: link) {
            let title = UserDefaults.standard.string(forKey: "pendingNotificationArticleTitle") ?? "Article"
            notificationArticle = Article(title: title, link: url, date: nil, summary: "", thumbnail: nil, author: nil)
            UserDefaults.standard.removeObject(forKey: "pendingNotificationArticleURL")
            UserDefaults.standard.removeObject(forKey: "pendingNotificationArticleTitle")
        }
        if let feedURL = UserDefaults.standard.string(forKey: "pendingNotificationFeedURL") {
            notificationFeedURL = feedURL
            UserDefaults.standard.removeObject(forKey: "pendingNotificationFeedURL")
        }
    }

    @ViewBuilder private func errorRow(_ message: String, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Something went wrong", systemImage: "exclamationmark.triangle")
                .font(.headline)
            Text(message).font(.subheadline).foregroundStyle(.secondary)
            Button("Retry", action: retry)
        }.padding(.vertical, 8)
    }
}

struct UniversityListView: View {
    let country: Country
    @Bindable var browse: BrowseModel
    @State private var search = ""

    var results: [University] {
        guard !search.isEmpty else { return browse.universities }
        return browse.universities.filter {
            $0.name.localizedCaseInsensitiveContains(search) ||
            $0.short.localizedCaseInsensitiveContains(search) ||
            $0.domain.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            if browse.isLoading && browse.universities.isEmpty { ProgressView().frame(maxWidth: .infinity) }
            ForEach(results) { university in
                NavigationLink(value: university) {
                    HStack(spacing: 14) {
                        AsyncImage(url: URL(string: "https://www.google.com/s2/favicons?domain=\(university.domain)&sz=128")) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            Image(systemName: "building.2.crop.circle").resizable().scaledToFit().foregroundStyle(.secondary)
                        }
                        .frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(university.name).font(.body)
                            Text(university.domain).font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 4)
                }
            }
            if let error = browse.error {
                Label(error, systemImage: "exclamationmark.triangle")
                Button("Retry") { Task { await browse.loadUniversities(country) } }
            }
        }
        .searchable(text: $search, prompt: "Name, code, or domain")
        .navigationTitle(country.name)
        .navigationDestination(for: University.self) { university in FeedListView(university: university, browse: browse) }
        .task { await browse.loadUniversities(country) }
    }
}

struct FeedListView: View {
    let university: University
    @Bindable var browse: BrowseModel
    @Environment(\.modelContext) private var modelContext
    @Query private var followedFeeds: [FollowedFeed]

    private func isFollowed(_ feed: Feed) -> Bool {
        followedFeeds.contains { $0.id == "\(university.short)|\(feed.rss_url)" }
    }

    private func toggleFollow(_ feed: Feed) {
        let identity = "\(university.short)|\(feed.rss_url)"
        if let followed = followedFeeds.first(where: { $0.id == identity }) {
            modelContext.delete(followed)
        } else {
            modelContext.insert(FollowedFeed(feed: feed, university: university))
        }
        try? modelContext.save()
        WidgetSnapshotStore.write(from: modelContext)
    }

    var body: some View {
        List {
            if browse.isLoading && browse.feeds.isEmpty { ProgressView().frame(maxWidth: .infinity) }
            if !browse.isLoading && browse.error == nil && browse.feeds.isEmpty {
                ContentUnavailableView("No feeds available yet", systemImage: "dot.radiowaves.left.and.right", description: Text("There are no university news feeds to show right now."))
            }
            ForEach(browse.feeds) { feed in
                HStack {
                    NavigationLink(value: feed) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(feed.name).font(.body)
                            if let english = feed.name_en, english != feed.name {
                                Text(english).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Text(feed.type.capitalized).font(.caption).foregroundStyle(.tint)
                        }.padding(.vertical, 4)
                    }
                    Button {
                        toggleFollow(feed)
                    } label: {
                        Label(isFollowed(feed) ? "Following" : "Follow", systemImage: isFollowed(feed) ? "checkmark.circle.fill" : "plus.circle")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .tint(isFollowed(feed) ? .green : .accentColor)
                    .accessibilityLabel(isFollowed(feed) ? "Unfollow \(feed.displayName)" : "Follow \(feed.displayName)")
                    .accessibilityHint(isFollowed(feed) ? "Removes this feed from Home" : "Adds this feed to Home")
                }
            }
            if let error = browse.error {
                Text(error).foregroundStyle(.secondary)
                Button("Retry") { Task { await browse.loadFeeds(university) } }
            }
        }
        .navigationTitle(university.short)
        .navigationDestination(for: Feed.self) { feed in ArticleListView(feed: feed, university: university, browse: browse) }
        .task { await browse.loadFeeds(university) }
    }
}

struct ArticleListView: View {
    let feed: Feed
    let university: University
    @Bindable var browse: BrowseModel
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        List {
            if browse.isLoading && browse.articles.isEmpty {
                ForEach(0..<6, id: \.self) { _ in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 8).fill(.quaternary).frame(width: 76, height: 64)
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(height: 14)
                            RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 150, height: 10)
                        }
                    }.redacted(reason: .placeholder)
                }
            }
            if let error = browse.error {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Couldn’t load this feed", systemImage: "exclamationmark.triangle").font(.headline)
                    Text(error).font(.subheadline).foregroundStyle(.secondary)
                    Button("Retry") { Task { await browse.loadArticles(feed) } }
                }.padding(.vertical, 8)
            }
            ForEach(browse.articles) { article in
                NavigationLink(value: article) {
                    ArticleRow(article: article)
                }
                .swipeActions(edge: .leading) {
                    Button {
                        if !isSaved(article) {
                            modelContext.insert(SavedArticle(article, feed: feed.displayName, university: university.short))
                            try? modelContext.save()
                            WidgetSnapshotStore.write(from: modelContext)
                        }
                    } label: { Label("Bookmark", systemImage: "bookmark") }
                    .tint(.blue)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(feed.name_en ?? feed.name)
        .navigationDestination(for: Article.self) { article in ReaderView(article: article, cachedArticleID: article.id) }
        .task { await browse.loadArticles(feed) }
        .refreshable { await browse.loadArticles(feed) }
    }

    private func isSaved(_ article: Article) -> Bool {
        let articleLink = article.link.absoluteString
        let descriptor = FetchDescriptor<SavedArticle>(predicate: #Predicate { $0.link == articleLink })
        return (try? modelContext.fetch(descriptor).isEmpty == false) ?? false
    }
}

struct ArticleRow: View {
    let article: Article
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: article.thumbnail) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary).overlay(Image(systemName: "newspaper").foregroundStyle(.secondary))
            }
            .frame(width: 78, height: 70).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 5) {
                Text(article.title).font(.headline).lineLimit(3)
                if let date = article.date {
                    Text(date.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
                }
                if !article.summary.isEmpty {
                    Text(article.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }.padding(.vertical, 5)
    }
}

struct BookmarkListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SavedArticle.publishedAt, order: .reverse) private var bookmarks: [SavedArticle]

    var body: some View {
        List {
            if bookmarks.isEmpty {
                ContentUnavailableView("No bookmarks yet", systemImage: "bookmark", description: Text("Save articles from Browse to read them later, even offline."))
            }
            ForEach(bookmarks) { saved in
                if let url = URL(string: saved.link) {
                    NavigationLink(value: url) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(saved.title).font(.headline)
                            Text("\(saved.universityShort) · \(saved.feedName)").font(.caption).foregroundStyle(.secondary)
                            if let date = saved.publishedAt { Text(date.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundStyle(.secondary) }
                        }.padding(.vertical, 4)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            modelContext.delete(saved)
                            try? modelContext.save()
                            WidgetSnapshotStore.write(from: modelContext)
                        } label: { Label("Remove", systemImage: "trash") }
                    }
                }
            }
        }
        .navigationTitle("Bookmarks")
        .navigationDestination(for: URL.self) { url in ReaderView(article: Article(title: url.host ?? "Article", link: url, date: nil, summary: "", thumbnail: nil, author: nil)) }
    }
}

struct ReaderView: View {
    let article: Article
    var cachedArticleID: String? = nil
    @State private var failed = false
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        VStack(spacing: 0) {
            if failed {
                ContentUnavailableView("Unable to load article", systemImage: "wifi.exclamationmark", description: Text("Try opening the article in Safari."))
                Button("Open in Safari") { openURL(article.link) }.padding()
            } else {
                WebArticleView(url: article.link) { failed = true }
            }
        }
        .task {
            let articleKey = cachedArticleID ?? article.link.absoluteString
            let descriptor = FetchDescriptor<CachedArticle>(predicate: #Predicate { $0.id == articleKey || $0.link == articleKey })
            if let cached = try? modelContext.fetch(descriptor).first {
                cached.read = true
                try? modelContext.save()
                WidgetSnapshotStore.write(from: modelContext)
            }
        }
        .navigationTitle(article.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: article.link) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share article")
                Button { openURL(article.link) } label: { Image(systemName: "safari") }
                    .accessibilityLabel("Open in Safari")
            }
        }
    }
}

#if canImport(UIKit)
struct WebArticleView: UIViewRepresentable {
    let url: URL
    let onFailure: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onFailure: onFailure) }
    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
    final class Coordinator: NSObject, WKNavigationDelegate {
        let onFailure: () -> Void
        init(onFailure: @escaping () -> Void) { self.onFailure = onFailure }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { onFailure() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { onFailure() }
    }
}
#else
struct WebArticleView: NSViewRepresentable {
    let url: URL
    let onFailure: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onFailure: onFailure) }
    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
    final class Coordinator: NSObject, WKNavigationDelegate {
        let onFailure: () -> Void
        init(onFailure: @escaping () -> Void) { self.onFailure = onFailure }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { onFailure() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { onFailure() }
    }
}
#endif
