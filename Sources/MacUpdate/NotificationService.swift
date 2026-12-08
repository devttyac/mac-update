import Foundation
import MacUpdateCore
import UserNotifications

private final class ForegroundNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

@MainActor
final class NotificationService {
    private var hasRequestedAuthorization = false
    private let delegate = ForegroundNotificationDelegate()

    private var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    init() {
        if isBundledApp {
            UNUserNotificationCenter.current().delegate = delegate
        }
    }

    func requestAuthorizationIfNeeded() async {
        guard isBundledApp, !hasRequestedAuthorization else { return }
        hasRequestedAuthorization = true
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    func notifyOutdatedPackages(_ newlyOutdated: [OutdatedPackage], totalOutdatedCount: Int) async {
        guard isBundledApp, !newlyOutdated.isEmpty else { return }

        await requestAuthorizationIfNeeded()

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = totalOutdatedCount == 1
            ? "1 Package Update Available"
            : "\(totalOutdatedCount) Package Updates Available"

        let previewNames = newlyOutdated
            .prefix(4)
            .map { TextSanitizer.clean($0.name, maxLength: 64) }
            .joined(separator: ", ")
        let remaining = newlyOutdated.count - min(newlyOutdated.count, 4)
        if remaining > 0 {
            content.body = "\(previewNames), and \(remaining) more."
        } else {
            content.body = previewNames
        }
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "macupdate-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }
}
