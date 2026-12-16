import Foundation
import UserNotifications

enum PriceAlertAuthorization: Equatable {
    case unknown, notDetermined, denied, authorized, unavailable
}

@MainActor
protocol PriceAlertNotifying: AnyObject {
    func authorization() async -> PriceAlertAuthorization
    func requestAuthorization() async -> PriceAlertAuthorization
    /// True when the system accepted the notification for display.
    @discardableResult
    func deliver(title: String, body: String, id: String) async -> Bool
}

enum PriceAlertText {
    /// `contextName` is given only when the file has more than one context.
    static func title(for alert: PriceAlert, contextName: String?) -> String {
        let title = "\(alert.assetName): cena \(alert.reason.title)"
        return contextName.map { "\($0): \(title)" } ?? title
    }

    static func body(for alert: PriceAlert) -> String {
        "Aktualna cena \(PriceTicks.format(alert.priceTicks)) jest niższa niż \(PriceTicks.format(alert.referenceTicks))."
    }
}

/// Shows banners even while Money Map is the frontmost app.
private final class ForegroundBannerDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}

/// System notifications through UNUserNotificationCenter. They need a real app
/// bundle, so outside "Money Map.app" (for example under `swift test`) it reports
/// `.unavailable` and never touches the notification center.
@MainActor
final class SystemPriceAlertNotifier: PriceAlertNotifying {
    private var bannerDelegate: ForegroundBannerDelegate?

    private var center: UNUserNotificationCenter? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundlePath.hasSuffix(".app") else { return nil }
        let center = UNUserNotificationCenter.current()
        if bannerDelegate == nil {
            let delegate = ForegroundBannerDelegate()
            bannerDelegate = delegate
            center.delegate = delegate
        }
        return center
    }

    private static func map(_ status: UNAuthorizationStatus) -> PriceAlertAuthorization {
        switch status {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized, .provisional, .ephemeral: return .authorized
        @unknown default: return .unavailable
        }
    }

    func authorization() async -> PriceAlertAuthorization {
        guard let center else { return .unavailable }
        return Self.map(await center.notificationSettings().authorizationStatus)
    }

    func requestAuthorization() async -> PriceAlertAuthorization {
        guard let center else { return .unavailable }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        return await authorization()
    }

    @discardableResult
    func deliver(title: String, body: String, id: String) async -> Bool {
        guard let center, await authorization() == .authorized else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            return true
        } catch {
            return false
        }
    }
}
