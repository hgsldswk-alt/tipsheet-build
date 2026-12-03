import Foundation

enum L {
    static func t(_ key: String) -> String { NSLocalizedString(key, comment: "") }

    static func f(_ key: String, _ values: String...) -> String {
        String(format: t(key), locale: .current, arguments: values)
    }

    static func remainingPremium(_ days: Int) -> String {
        days == 1 ? t("Premium access remaining: 1 day") : f("Premium access remaining: %@ days", days.formatted())
    }
}
