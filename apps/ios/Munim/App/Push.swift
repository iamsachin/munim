import SwiftUI
import UserNotifications

/// What Apple's push service and this app have to say to each other: where this iPhone can be
/// reached, and what the owner did with a notification that came.
@MainActor @Observable final class Push {
    static let shared = Push()

    /// What a notification that was tapped leads to. The app goes there and clears it.
    enum Leads: Equatable { case item(Int), digest, several }
    var leads: Leads?

    /// Where Apple finds this app on this iPhone, once it has said.
    private(set) var token: String?
    private var waiting: [CheckedContinuation<String, any Error>] = []

    /// Asks Apple for this iPhone's address.
    func address() async throws -> String {
        if let token { return token }
        return try await withCheckedThrowingContinuation {
            waiting.append($0)
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    fileprivate func answered(_ result: Result<String, any Error>) {
        token = try? result.get()
        waiting.forEach { $0.resume(with: result) }
        waiting = []
    }
}

/// What can be done from a notification without opening the app (a long press on it). A
/// notification names its group, and each group says its own word for what it is from: iOS
/// takes these words from the app, not from the notification, so they cannot name the one.
enum Act: String, CaseIterable {
    case later, read, summary, off

    static let groups = ["NL": "this newsletter", "RSS": "this feed", "YT": "this channel", "HN": "Hacker News", "W": "this watch"]

    static var categories: Set<UNNotificationCategory> {
        Set(groups.map { group, one in
            UNNotificationCategory(identifier: group, actions: allCases.map { $0.action(one) }, intentIdentifiers: [])
        })
    }

    private func action(_ one: String) -> UNNotificationAction {
        let title = switch self {
        case .later: "Read later"
        case .read: "Mark as read"
        case .summary: "Put \(one) in the summary"
        case .off: "Turn off for \(one)"
        }
        return UNNotificationAction(identifier: rawValue, title: title, options: self == .off ? .destructive : [])
    }

    /// Does it, on the server.
    func done(item: Int?, group: String, which: String, by api: Client) async throws {
        switch self {
        case .later, .read:
            guard let item else { return }
            _ = try await api.readerApiChangeItem(path: .init(itemId: item), body: .json(self == .later ? .init(later: true) : .init(read: true))).ok
        case .summary, .off:
            _ = try await api.readerApiSetNotifyRule(body: .json(.init(group: group, which: which, how: self == .off ? .off : .summary))).ok
        }
    }
}

/// Hears from the system. An app that may not be pushed to (built without the entitlement) is
/// told so when it asks for its address.
final class AppDelegate: NSObject, UIApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(Act.categories)
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Push.shared.answered(.success(token.map { String(format: "%02x", $0) }.joined()))
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        Push.shared.answered(.failure(error))
    }

    /// One that comes while the app is open is shown as any other. This and the next are on the
    /// main actor on purpose: iOS stops an app that answers it from anywhere else.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let told = response.notification.request.content.userInfo
        let item = told["item"] as? Int
        if let act = Act(rawValue: response.actionIdentifier) {
            await does(act, item: item, group: told["group"] as? String ?? "", which: told["which"] as? String ?? "")
        } else if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            Push.shared.leads = if let item { .item(item) } else if told["digest"] != nil { .digest } else if told["several"] != nil { .several } else { nil }
        }
    }

    /// The app may have been started for this alone, with no screen: it asks the server itself.
    /// What could not be done is said, since a press that did nothing looks like one that did.
    private func does(_ act: Act, item: Int?, group: String, which: String) async {
        guard let api = Session().api else { return }
        do {
            try await act.done(item: item, group: group, which: which, by: api)
        } catch {
            let said = UNMutableNotificationContent()
            said.title = "Not done"
            said.body = refusal(error)?.status == 423 ? "Munim is locked. Open it to unlock it." : reason(error)
            try? await UNUserNotificationCenter.current().add(.init(identifier: UUID().uuidString, content: said, trigger: nil))
        }
    }
}
