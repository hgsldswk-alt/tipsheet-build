import AppIntents
import Foundation

enum WidgetBridge {
    static let group = "group.com.hgsldswk.tipsheet"
    static let logURL = URL(string: "tipsheet://log")!
    static let controlURL = URL(string: "tipsheet://premium-lock-control")!
    static let logRequest = Notification.Name("tipsheet.open-log")
    private static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

    enum PremiumStyle: String {
        case home = "premium-widget"
        case lockScreen = "premium-lock-widget"

        var url: URL { URL(string: "tipsheet://" + rawValue)! }
        var key: String { "widget.preview." + rawValue }
    }

    struct Snapshot: Codable {
        var total: String
        var hourly: String
        var bars: [Double]
        var currentDay: Int
        var periodEnd: Date
        var proUntil: Date?
        var unlimited: Bool
        var hidden: Bool

        func hasPremium(at date: Date) -> Bool { unlimited || proUntil.map { date < $0 } == true }
    }

    static func save(_ snapshot: Snapshot) {
        defaults?.set(try? JSONEncoder().encode(snapshot), forKey: "widget.snapshot")
    }

    static func read() -> Snapshot? {
        guard let data = defaults?.data(forKey: "widget.snapshot") else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    static func savePreview(_ snapshot: Snapshot, style: PremiumStyle) -> Bool {
        guard let defaults, let data = try? JSONEncoder().encode(snapshot) else { return false }
        defaults.set(data, forKey: style.key)
        return true
    }

    static func readPreview(_ style: PremiumStyle) -> Snapshot? {
        guard let data = defaults?.data(forKey: style.key) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    static func requestLog(destination: URL = WidgetBridge.logURL) {
        defaults?.set(destination.host ?? "log", forKey: "widget.open-log")
        NotificationCenter.default.post(name: logRequest, object: nil)
    }

    static func consumeLaunchURL() -> URL? {
        guard let request = defaults?.object(forKey: "widget.open-log") else { return nil }
        defaults?.removeObject(forKey: "widget.open-log")
        if let host = request as? String, host == controlURL.host { return controlURL }
        return logURL
    }
}

@available(iOS 18.0, *)
enum TipsheetDestination: String, AppEnum {
    case log
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Tipsheet")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.log: "Log shift"]
}

@available(iOS 18.0, *)
struct OpenTipsheetLog: OpenIntent {
    static let title: LocalizedStringResource = "Log shift"
    static let openAppWhenRun = true

    @Parameter(title: "Destination") var target: TipsheetDestination

    init() {}
    init(_ destination: TipsheetDestination) { target = destination }

    @MainActor func perform() async throws -> some IntentResult {
        WidgetBridge.requestLog(destination: WidgetBridge.controlURL)
        return .result()
    }
}
