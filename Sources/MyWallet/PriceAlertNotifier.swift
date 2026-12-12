import Foundation
import UserNotifications

enum PriceAlertAuthorization: Equatable {
    case unknown, notDetermined, denied, authorized, unavailable
}

@MainActor
protocol PriceAlertNotifying: AnyObject {
    func authorization() async -> PriceAlertAuthorization
    func requestAuthorization() async -> PriceAlertAuthorization
    func deliver(title: String, body: String, id: String) async
}

enum PriceAlertText {
    static func title(for alert: PriceAlert) -> String {
        "\(alert.assetName): cena \(alert.reason.title)"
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

    func deliver(title: String, body: String, id: String) async {
        guard let center, await authorization() == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}
