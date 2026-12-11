# UniBrief for iOS

Native SwiftUI RSS reader for European university news. The app preserves the original browse flow (countries → universities → department feeds → articles), with local bookmarks and an in-app WKWebView reader.

## Features

- Follow or unfollow department and main feeds from Browse.
- Home timeline merges followed feeds by published date, with All/Unread filtering, unread badges, mark-all-as-read, offline article cache, and cached article search.
- Feed refresh failures remain isolated to the affected feed and can be retried.
- Local bookmarks remain available after a feed is unfollowed.
- Settings include on-demand refresh, optional notifications, background refresh controls, and privacy/terms links.
- A medium and large WidgetKit widget shows recent unread articles or a follow-a-feed hint.

## API and feed fetching

The app loads `https://api-rss-feeds.unibrief.eu/countries.json`, resolves each country's `file` relative to the response URL, loads university records, resolves each university's `file`, and fetches each feed's `rss_url`. It does not construct university paths from codes. RSS/Atom parsing uses Foundation XMLParser and feed requests keep a browser-like iPhone User-Agent.

Feeds are fetched directly from university servers. Some feeds may block URLSession or require HTTP. The starter project did not include ATS exceptions and the current project adds none; HTTP-only feeds require narrowly scoped ATS exceptions for their verified hosts.

## Persistence and sharing

SwiftData stores three additive entities:

- `SavedArticle`: the existing local bookmark record. Its fields and unique link are preserved.
- `FollowedFeed`: feed metadata, university metadata, identity, and follow date.
- `CachedArticle`: link-keyed article content, feed metadata, read state, and fetched-at timestamp.

The app container adds the two new entities to the existing model container. This is an additive SwiftData schema change and uses SwiftData's lightweight migration behavior; bookmarks remain in the existing entity.

The app and widget share a JSON snapshot in `UserDefaults(suiteName: "group.eu.unibrief")`. The app writes the five newest unread articles and followed-feed count after refresh, follow/unfollow, and read-state changes. This avoids opening the app's SwiftData store from the extension and keeps widget reads small and independent. Both targets have the `group.eu.unibrief` App Group entitlement.

## Background refresh and notifications

The app registers `eu.unibrief.app.refresh` as a `BGAppRefreshTask`, schedules it best-effort on launch and foreground return, and refreshes only followed feeds. The task upserts cached articles, isolates feed errors, records the last refresh date, updates the widget snapshot, and posts grouped local notifications only when new articles arrive and notifications are enabled and authorized.

Background refresh defaults to on; notifications default to off. iOS controls actual refresh timing. Permission is requested only when the Notifications setting is enabled. The app's Info.plist includes `UIBackgroundModes` values `fetch` and `processing`, and the permitted task identifier.

Simulator background execution and notification delivery are system-controlled and may not occur on demand. A manual refresh is available in Settings. Feeds that reject the app's request still fail at URLSession; the UI preserves cached articles and shows a retry affordance.

## Privacy

The app has no accounts, backend, iCloud sync, analytics, ads, or tracking SDKs. Feed data, bookmarks, follows, cached articles, and read state remain on device; the widget snapshot is limited to the App Group container. `PrivacyInfo.xcprivacy` continues to declare no collected data and no tracking domains.

- Privacy policy: https://api-rss-feeds.unibrief.eu/privacy.html
- Terms: https://api-rss-feeds.unibrief.eu/terms.html
- Android reference: https://github.com/BeAIGreece/unibrief-android-app

## Build and run

Open `Untitled Project.xcodeproj`, select the `MyApp` scheme, choose an iOS 17 or newer simulator, and press Run. The widget extension is embedded in the app target. Device builds require a signing team and an App Group enabled for `group.eu.unibrief` on the signing account.

## Manual verification

1. Run the app and open Browse. Select Greece → DUTH → a department feed such as Law, then tap its Follow control.
2. Open Home and pull to refresh. Confirm the feed's articles appear, with dates, source labels, thumbnails where available, and unread styling.
3. Open an article. Return Home and confirm it is now read; check Unread, then use Mark all as read and confirm the unread badge clears.
4. Force-quit, relaunch offline, and check Home, read state, follows, and Bookmarks.
5. Search Home for a cached article title while offline.
6. Unfollow the feed. Confirm its articles leave Home and its saved articles remain in Bookmarks.
7. In Settings, run Refresh now. Confirm the timestamp changes and repeated refreshes do not create duplicate cached articles. Enable notifications to exercise authorization and grouped delivery; denied authorization should leave the rest of the app usable.
8. Add the UniBrief widget. Check its unread article rows after a refresh, then check the follow-a-department hint with no followed feeds.
9. Background refresh delivery is best-effort; on a physical device, use Xcode's Background Tasks debugger to simulate `eu.unibrief.app.refresh`.

## Validation notes

The iOS app and WidgetKit extension build together in Xcode. Simulator background scheduling, notification delivery, offline force-quit behavior, and home-screen widget placement depend on simulator/runtime state and should be checked using the steps above.