import UIKit
import UserNotifications

enum ReminderPlan: String, Codable, CaseIterable {
    case afterShift, beforeShiftEnds, beforeAndAfter

    var title: String {
        switch self {
        case .afterShift: L.t("At shift end")
        case .beforeShiftEnds: L.t("Before shift end")
        case .beforeAndAfter: L.t("Before and at shift end")
        }
    }
}

@MainActor
enum Reminders {
    private static let id = "shift.end"
    private static let earlyID = "shift.end.early"
    private static var pendingChange: Task<Void, Never>?

    static func authorize() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func schedule(endMinute: Int, after now: Date, plan: ReminderPlan, premiumUntil expiry: Date?) {
        let time = DateComponents(hour: endMinute / 60, minute: endMinute % 60)
        guard let next = Calendar.tipsheet.nextDate(after: now, matching: time, matchingPolicy: .nextTime) else { return }
        let early = next.addingTimeInterval(-15 * 60)
        let useEarly = plan != .afterShift && early > now && (expiry.map { early < $0 } ?? true)
        var schedule: [(String, Date)] = []
        if useEarly { schedule.append((earlyID, early)) }
        if !useEarly || plan != .beforeShiftEnds { schedule.append((id, next)) }
        replace(with: schedule)
    }

    private static func replace(with schedule: [(String, Date)]) {
        let previous = pendingChange
        previous?.cancel()
        pendingChange = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: [id, earlyID])
            for (identifier, date) in schedule {
                guard !Task.isCancelled else { return }
                try? await center.add(request(identifier, at: date))
            }
        }
    }

    private static func request(_ id: String, at date: Date) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = L.t("Log tonight’s tips?")
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.tipsheet.dateComponents([.year, .month, .day, .hour, .minute], from: date),
                                                    repeats: false)
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }

    static func cancel() { replace(with: []) }
}

final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { WidgetBridge.requestLog() }
    }
}
