import Foundation

enum Launch {
    static let freePeriod = false
}

struct Entitlement: Codable, Equatable {
    static let legacyTrialDays = 30
    static let freeShiftLimit = 5
    static let freeHistoryDays = 30

    var proStartedAt: Date?
    var trialClaimedAt: Date?
    var purchasedPro: Bool
    var trialDays: Int

    init(proStartedAt: Date? = nil, trialClaimedAt: Date? = nil, purchasedPro: Bool = false, trialDays: Int = 0) {
        self.proStartedAt = proStartedAt
        self.trialClaimedAt = trialClaimedAt
        self.purchasedPro = purchasedPro
        self.trialDays = trialDays
    }

    enum CodingKeys: String, CodingKey {
        case proStartedAt, trialClaimedAt, purchasedPro, trialDays
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        proStartedAt = try values.decodeIfPresent(Date.self, forKey: .proStartedAt)
        trialClaimedAt = try values.decodeIfPresent(Date.self, forKey: .trialClaimedAt)
        purchasedPro = try values.decodeIfPresent(Bool.self, forKey: .purchasedPro) ?? false
        trialDays = try values.decodeIfPresent(Int.self, forKey: .trialDays) ?? Self.legacyTrialDays
    }

    mutating func restoreLegacyAccess(claimedAt date: Date) {
        trialDays = Self.legacyTrialDays
        trialClaimedAt = min(trialClaimedAt ?? date, date)
    }

    var trialStart: Date? {
        [proStartedAt, trialClaimedAt].compactMap { $0 }.min()
    }

    var trialEnd: Date? {
        guard trialDays > 0 else { return nil }
        return trialStart?.addingTimeInterval(Double(trialDays) * 86400)
    }

    func hasPro(at date: Date, free: Bool = Launch.freePeriod) -> Bool {
        if free || purchasedPro { return true }
        guard let start = trialStart, let end = trialEnd else { return false }
        return date >= start.addingTimeInterval(-600) && date < end
    }

    func remainingDays(at date: Date) -> Int {
        guard let end = trialEnd else { return 0 }
        return Int(ceil(max(0, min(Double(trialDays), end.timeIntervalSince(date) / 86400))))
    }
}
