import SwiftUI
import UserNotifications
import SwiftData
import UIKit

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("backgroundRefreshEnabled") private var backgroundRefreshEnabled = true
    @AppStorage("notificationsEnabled") private var notificationsEnabled = false
    @AppStorage("lastRefreshDate") private var lastRefreshTimestamp = 0.0
    @State private var notificationStatus = "Not requested"
    @State private var isRefreshing = false

    var body: some View {
        Form {
            Section("Updates") {
                Toggle("Background refresh", isOn: $backgroundRefreshEnabled)
                    .onChange(of: backgroundRefreshEnabled) { _, _ in BackgroundRefreshController.schedule() }
                Text("Refresh timing is controlled by iOS.")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("Notifications", isOn: $notificationsEnabled)
                    .onChange(of: notificationsEnabled) { _, isEnabled in
                        guard isEnabled else { return }
                        Task { await requestNotifications() }
                    }
                if notificationsEnabled && notificationStatus == "Denied" {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Notifications are disabled in system settings.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Open System Settings", systemImage: "gear") {
                            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                            UIApplication.shared.open(url)
                        }
                    }
                } else {
                    Text("Notification permission: \(notificationStatus)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                LabeledContent("Last refreshed") {
                    Text(lastRefreshTimestamp == 0 ? "Never" : Date(timeIntervalSince1970: lastRefreshTimestamp).formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary)
                }
                Button {
                    isRefreshing = true
                    Task {
                        _ = await BackgroundRefreshController.refreshFollowedFeeds(in: modelContext)
                        lastRefreshTimestamp = UserDefaults.standard.double(forKey: "lastRefreshDate")
                        BackgroundRefreshController.schedule()
                        isRefreshing = false
                    }
                } label: {
                    if isRefreshing { ProgressView() } else { Label("Refresh now", systemImage: "arrow.clockwise") }
                }
                .disabled(isRefreshing)
            }

            Section("About") {
                if let privacyURL = URL(string: "https://api-rss-feeds.unibrief.eu/privacy.html") {
                    Link(destination: privacyURL) { Label("Privacy policy", systemImage: "hand.raised") }
                }
                if let termsURL = URL(string: "https://api-rss-feeds.unibrief.eu/terms.html") {
                    Link(destination: termsURL) { Label("Terms of use", systemImage: "doc.text") }
                }
            }
        }
        .navigationTitle("Settings")
        .task { await loadNotificationStatus() }
    }

    private func requestNotifications() async {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if !granted { notificationStatus = "Denied" }
        else { await loadNotificationStatus() }
    }

    private func loadNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: notificationStatus = "Allowed"
        case .denied: notificationStatus = "Denied"
        case .notDetermined: notificationStatus = "Not requested"
        @unknown default: notificationStatus = "Unavailable"
        }
    }
}
