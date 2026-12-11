import SwiftUI
import SwiftData
import UIKit

@main struct MyApp: App {
    @UIApplicationDelegateAdaptor(UniBriefAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .modelContainer(for: [SavedArticle.self, FollowedFeed.self, CachedArticle.self] as [any PersistentModel.Type])
        }
    }
}
