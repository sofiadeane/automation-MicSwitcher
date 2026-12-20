import Foundation
import UserNotifications

public struct UserNotice: Equatable, Sendable {
    public enum Kind: Sendable { case success, failure }

    public var kind: Kind
    public var title: String
    public var body: String

    public init(kind: Kind, title: String = "MicSwitch", body: String) {
        self.kind = kind
        self.title = title
        self.body = body
    }
}

public enum NotificationAuthorization: String, Sendable {
    case notDetermined, denied, authorized, provisional, unknown
}

/// Fire-and-forget delivery. The audio logic never waits on notifications and
/// never cares whether they were allowed.
@MainActor
public protocol NotificationPosting: AnyObject {
    func post(_ notice: UserNotice)
}

/// Native notifications via UserNotifications. Alerts only: no sounds, no badges.
@MainActor
public final class NotificationService: NotificationPosting {
    private let logger: EventLogging?

    public init(logger: EventLogging? = nil) {
        self.logger = logger
    }

    public func authorizationStatus() async -> NotificationAuthorization {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        case .provisional, .ephemeral: return .provisional
        @unknown default: return .unknown
        }
    }

    /// Asks only if the user has never been asked. macOS itself also refuses to
    /// prompt twice, but checking first keeps us honest and quiet.
    @discardableResult
    public func requestAuthorizationIfNeeded() async -> NotificationAuthorization {
        let status = await authorizationStatus()
        guard status == .notDetermined else { return status }
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
        } catch {
            logger?.error("Notification authorization request failed: \(error.localizedDescription)")
        }
        return await authorizationStatus()
    }

    /// For troubleshooting only: the unfiltered answer from UserNotifications.
    public func rawAuthorizationReport() async -> String {
        let before = await UNUserNotificationCenter.current().notificationSettings()
        var report = "authorizationStatus=\(before.authorizationStatus.rawValue) alertSetting=\(before.alertSetting.rawValue)"
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
            report += " requestGranted=\(granted)"
        } catch {
            let nsError = error as NSError
            report += " requestError=\(nsError.domain)#\(nsError.code) \(nsError.localizedDescription)"
        }
        return report
    }

    public func post(_ notice: UserNotice) {
        Task { [logger] in
            _ = await self.deliver(notice, logger: logger)
        }
    }

    /// Same as `post`, but tells you whether macOS accepted it. Handy for `micswitchctl test-notification`.
    public func deliver(_ notice: UserNotice, logger: EventLogging? = nil) async -> Result<Void, Error> {
        let status = await authorizationStatus()
        guard status == .authorized || status == .provisional else {
            // Not allowed is a perfectly fine state. Just skip, no nagging.
            logger?.debug("Skipped notification (authorization: \(status.rawValue)): \(notice.body)")
            return .failure(NotificationDeliveryError.notAuthorized(status))
        }

        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            return .success(())
        } catch {
            logger?.error("Couldn't post notification: \(error.localizedDescription)")
            return .failure(error)
        }
    }
}

public enum NotificationDeliveryError: Error, CustomStringConvertible {
    case notAuthorized(NotificationAuthorization)

    public var description: String {
        switch self {
        case .notAuthorized(let status):
            "Notifications aren't allowed for MicSwitch (status: \(status.rawValue))."
        }
    }
}
