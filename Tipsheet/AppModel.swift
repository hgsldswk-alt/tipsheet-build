import Combine
import Foundation
import LocalAuthentication
import StoreKit
import UIKit
import UserNotifications
import WidgetKit

enum AppTab: String, CaseIterable {
    case home, calendar, insights

    var title: String {
        switch self {
        case .home: L.t("Home")
        case .calendar: L.t("Calendar")
        case .insights: L.t("Insights")
        }
    }

    var icon: String {
        switch self {
        case .home: "chart.bar.xaxis"
        case .calendar: "calendar"
        case .insights: "chart.line.uptrend.xyaxis"
        }
    }
}

enum Sheet: Identifiable {
    case shift(Day, Shift?, focus: Bool)
    case day(Day)
    case settings, paywall, weekShare, milestones, coworker, tax
    case receipt(Shift)

    var id: String {
        switch self {
        case .shift(let day, let shift, _): "shift-" + (shift?.id.uuidString ?? day.rawValue)
        case .day(let day): "day-" + day.rawValue
        case .settings: "settings"
        case .paywall: "paywall"
        case .weekShare: "week-share"
        case .milestones: "milestones"
        case .coworker: "coworker"
        case .tax: "tax"
        case .receipt(let shift): "receipt-" + shift.id.uuidString
        }
    }
}

enum PremiumFeature: String {
    case insights, history, csvExport, backupExport, taxReport, taxExport, csvImport
    case widgetStyles, lockScreenWidget, lockScreenControl, advancedReminders, theme, biometrics
    case jobColor, tipRules, overtime, automaticPay, tags, milestones, milestoneShare, weekShare, tipReceipt, jobSetup, jobSetupShare
}

struct PremiumOffer {
    let id = UUID()
    let feature: PremiumFeature
    let presenter: String?
    let action: @MainActor (Bool) async -> Bool
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var data = AppData()
    @Published private(set) var earned: [EarnedShift] = []
    @Published private(set) var now = Date()
    @Published private(set) var cloudState = CloudState.checking
    @Published private(set) var locked = false
    @Published private(set) var authenticating = false
    @Published private(set) var busy = false
    @Published private(set) var products: [String: Product] = [:]
    @Published private(set) var purchaseMessage: String?
    @Published private(set) var storageBlocked = false
    @Published var notice: String?
    @Published var sheet: Sheet? {
        didSet {
            if let offer = premiumOffer, offer.presenter != sheet?.id { premiumOffer = nil }
        }
    }
    @Published var tab = AppTab.home {
        didSet {
            if tab != .insights { showingInsightsPreview = false }
        }
    }
    @Published var jobFilter: UUID?
    @Published var undoID: UUID?
    @Published var pendingReview = false
    @Published var importCode = ""
    @Published var importRows: [CSVShift] = []
    @Published var pendingFiles: [URL] = []
    @Published private(set) var usedPreviews: Set<String> = []
    @Published private(set) var premiumOffer: PremiumOffer?
    @Published private(set) var awaitingFirstPaywall = false
    @Published private(set) var firstPaywallVisible = false
    @Published private(set) var previewTheme: LedgerTheme?
    @Published private(set) var showingInsightsPreview = false

    private static let legacyTrialID = "com.hgsldswk.tipsheet.trial"
    static let proID = "com.hgsldswk.tipsheet.pro"
    private static let previewKey = "premium.previews.used"
    private static let welcomeKey = "premium.welcome.seen"
    private let cloud = PrivateCloud()
    private var syncing: Task<Void, Never>?
    private var cloudNeedsRun = false
    private var storeUpdates: Task<Void, Never>?
    private var undoTimer: Task<Void, Never>?
    private var pendingURL: URL?
    private var pendingLog = false
    private var started = false
    private var runningPreview: PremiumFeature?
    private var welcomeStorageKey: String?
    private let isolated: Bool
    private let forcePro: Bool

    var today: Day { Day(now) }
    var hasPro: Bool { forcePro || data.entitlement.hasPro(at: now) }
    var hidden: Bool { data.preferences.hideAmounts }
    var colorTheme: LedgerTheme { previewTheme ?? (hasPro ? data.preferences.colorTheme : nil) ?? .classic }
    var historyCutoff: Day { today.adding(1 - Entitlement.freeHistoryDays) }
    var canAddShift: Bool { hasPro || data.ledger.shifts.count < Entitlement.freeShiftLimit }
    var jobs: [Job] {
        data.ledger.jobs.sorted {
            if $0.id == Job.defaultID { return $1.id != Job.defaultID }
            if $1.id == Job.defaultID { return false }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }
    var defaultJob: Job { job(data.preferences.lastJob ?? Job.defaultID) }
    var week: DayRange { today.week(firstWeekday: data.preferences.firstWeekday) }
    var weekRows: [EarnedShift] { rows(in: week, jobID: jobFilter) }
    var displayRows: [EarnedShift] {
        earned.filter { (hasPro || $0.shift.day >= historyCutoff) && (jobFilter == nil || $0.shift.jobID == jobFilter) }
    }
    var olderShifts: [EarnedShift] { Array(earned.filter { $0.shift.day < historyCutoff }.reversed()) }
    var canShare: Bool { !weekRows.isEmpty }
    var deleted: [ShiftEntry] {
        data.ledger.entries.filter { $0.deleted && $0.shift != nil && now.timeIntervalSince($0.updated) < 30 * 86400 }
            .sorted { $0.updated > $1.updated }
    }

    init() {
        #if DEBUG
        let args = Set(ProcessInfo.processInfo.arguments)
        isolated = !args.isDisjoint(with: ["-demo", "-ui-testing", "-expired", "-paywall", "-paid-mode"])
        forcePro = args.contains("-demo") && !args.contains("-expired") && !args.contains("-paywall")
        if isolated {
            if args.contains("-demo") {
                now = DemoData.reference
                data = DemoData.make(now: now)
            }
            if args.contains("-expired") {
                data.entitlement.proStartedAt = now.addingTimeInterval(-31 * 86400)
                data.entitlement.trialDays = Entitlement.legacyTrialDays
            }
            if args.contains("-calendar") { tab = .calendar }
            if args.contains("-insights") { tab = .insights }
            if args.contains("-hidden") { data.preferences.hideAmounts = true }
            if args.contains("-paywall") { sheet = .paywall }
            else if args.contains("-share") { sheet = .weekShare }
            else if args.contains("-sample-shift") { sheet = .shift(Day.shiftDefault(at: now), nil, focus: true) }
            welcomeStorageKey = args.first { $0.hasPrefix("-welcome-state-") }
            awaitingFirstPaywall = args.contains("-first-launch-paywall") && !args.contains("-skip-first-paywall")
                && welcomeStorageKey.map { !UserDefaults.standard.bool(forKey: $0) } != false
        }
        #else
        isolated = false
        forcePro = false
        #endif

        if !isolated {
            var existingInstall = false
            do {
                if let saved = try LocalStore.load() {
                    data = saved
                    existingInstall = true
                }
            }
            catch {
                storageBlocked = true
                notice = L.t("Could not read your records. Your local file is preserved.")
            }
            if !Launch.freePeriod, let legacyStart = TrialClock.read() {
                data.entitlement.trialDays = Entitlement.legacyTrialDays
                data.entitlement.proStartedAt = min(data.entitlement.proStartedAt ?? legacyStart, legacyStart)
                existingInstall = true
            }
            usedPreviews = Set(UserDefaults.standard.stringArray(forKey: Self.previewKey) ?? [])
            welcomeStorageKey = Self.welcomeKey
            awaitingFirstPaywall = !existingInstall && !storageBlocked && !Launch.freePeriod
                && !UserDefaults.standard.bool(forKey: Self.welcomeKey)
                && !ProcessInfo.processInfo.arguments.contains("-skip-first-paywall")
        }
        if !Launch.freePeriod, data.entitlement.trialDays > 0 {
            data.entitlement.proStartedAt = data.entitlement.proStartedAt ?? now
            if !isolated, let start = data.entitlement.trialStart { TrialClock.keep(start) }
        }
        locked = data.preferences.biometrics && data.entitlement.hasPro(at: now)
        var initial = data
        initial.ledger.purge(at: now)
        if !awaitingFirstPaywall {
            _ = commit(initial, requestCloud: false)
            openFirstEditor()
        }
        rebuild()
    }

    func start() async {
        guard !started else { return }
        started = true
        guard !isolated, !Launch.freePeriod else {
            decideFirstPaywall()
            handleLaunchFlag()
            requestCloud()
            return
        }
        storeUpdates = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self, case .verified(let transaction) = result,
                      [Self.proID, Self.legacyTrialID].contains(transaction.productID) else { continue }
                await self.refreshEntitlements()
                await transaction.finish()
            }
        }
        async let fetchProducts: () = loadProducts()
        await refreshEntitlements()
        decideFirstPaywall()
        handleLaunchFlag()
        requestCloud()
        await fetchProducts
    }

    private func decideFirstPaywall() {
        guard awaitingFirstPaywall else { return }
        awaitingFirstPaywall = false
        if let welcomeStorageKey { UserDefaults.standard.set(true, forKey: welcomeStorageKey) }
        if !isolated {
            _ = commit(data, requestCloud: false)
        }
        if hasPro || data.entitlement.trialDays > 0 { openFirstEditor() }
        else {
            firstPaywallVisible = true
            sheet = .paywall
        }
    }

    func sheetDismissed() {
        guard firstPaywallVisible, sheet == nil else { return }
        firstPaywallVisible = false
        openFirstEditor()
        if pendingLog {
            pendingLog = false
            logShift()
        }
        if let url = pendingURL {
            pendingURL = nil
            open(url)
        }
    }

    private func openFirstEditor() {
        guard sheet == nil, !storageBlocked, !data.preferences.loggedFirstShift, data.ledger.shifts.isEmpty else { return }
        sheet = .shift(Day.shiftDefault(at: now), nil, focus: true)
    }

    func refreshTime() {
        guard !isolated else { return }
        let old = now
        now = Date()
        let proChanged = data.entitlement.hasPro(at: old) != data.entitlement.hasPro(at: now)
        if proChanged {
            if !hasPro { locked = false }
            writeWidget()
            if !hasPro, let shift = earned.last?.shift { scheduleReminder(shift: shift) }
        } else if Day(old) != today {
            var next = data
            next.ledger.purge(at: now)
            if next.ledger != data.ledger { _ = commit(next) }
            else { writeWidget() }
        }
    }

    func foreground() {
        refreshTime()
        guard !awaitingFirstPaywall else { return }
        handleLaunchFlag()
        if let last = data.preferences.lastSync, now.timeIntervalSince(last) < 30 { return }
        requestCloud()
    }

    func foregroundTick() {
        refreshTime()
        if case .synced(let last) = cloudState, now.timeIntervalSince(last) >= 180 {
            requestCloud()
        }
    }

    var proPriceText: String? {
        products[Self.proID]?.displayPrice ?? (isolated ? "US$5.99" : nil)
    }

    func background() {
        previewTheme = nil
        if data.preferences.biometrics && hasPro { locked = true }
    }

    func unlock() async {
        guard locked, !authenticating else { return }
        authenticating = true
        defer { authenticating = false }
        let context = LAContext()
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                   localizedReason: L.t("Unlock your Tipsheet records")) else { return }
            locked = false
            if let url = pendingURL { pendingURL = nil; open(url) }
            if pendingLog { pendingLog = false; logShift() }
        } catch {}
    }

    func setBiometrics(_ enabled: Bool) async {
        if !enabled { set(\.biometrics, false); return }
        withPremium(.biometrics) { [self] preview in
            let context = LAContext()
            do {
                guard try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                       localizedReason: L.t("Protect your Tipsheet records")) else { return false }
            } catch {
                notice = L.t("Set up Face ID or a device passcode first.")
                return false
            }
            if preview { notice = L.t("Device authentication succeeded.") }
            else { set(\.biometrics, true) }
            return true
        }
    }

    func handleLaunchFlag() {
        guard !isolated, let url = WidgetBridge.consumeLaunchURL() else { return }
        open(url)
    }

    func logShift(day: Day? = nil) {
        guard !locked, !awaitingFirstPaywall, !firstPaywallVisible else { pendingLog = true; return }
        if case .shift(_, nil, _) = sheet { return }
        guard canAddShift else { sheet = .paywall; return }
        sheet = .shift(day ?? Day.shiftDefault(at: now), nil, focus: true)
    }

    func requirePro() -> Bool {
        if hasPro { return true }
        sheet = .paywall
        return false
    }

    func canUsePremium(_ feature: PremiumFeature) -> Bool {
        if hasPro || !usedPreviews.contains(feature.rawValue) { return true }
        sheet = .paywall
        return false
    }

    func withPremium(_ feature: PremiumFeature, action: @escaping @MainActor (Bool) async -> Bool) {
        guard canUsePremium(feature) else { return }
        if hasPro { Task { _ = await action(false) }; return }
        guard premiumOffer == nil, runningPreview == nil else { return }
        premiumOffer = PremiumOffer(feature: feature, presenter: sheet?.id, action: action)
    }

    func cancelPremiumOffer(_ offer: PremiumOffer) {
        guard premiumOffer?.id == offer.id else { return }
        premiumOffer = nil
    }

    func confirmPremiumOffer(_ offer: PremiumOffer) {
        guard premiumOffer?.id == offer.id else { return }
        cancelPremiumOffer(offer)
        guard offer.presenter == sheet?.id, runningPreview == nil, canUsePremium(offer.feature) else { return }
        let preview = !hasPro
        if preview { runningPreview = offer.feature }
        Task {
            let succeeded = await offer.action(preview)
            guard preview else { return }
            if succeeded {
                usedPreviews.insert(offer.feature.rawValue)
                if !isolated { UserDefaults.standard.set(usedPreviews.sorted(), forKey: Self.previewKey) }
            }
            runningPreview = nil
        }
    }

    func setTheme(_ choice: LedgerTheme) {
        if choice == .classic { previewTheme = nil; set(\.colorTheme, choice); return }
        if hasPro, colorTheme == choice { return }
        withPremium(.theme) { [self] preview in
            if preview { previewTheme = choice; return true }
            return set(\.colorTheme, choice)
        }
    }

    func openInsights() {
        withPremium(.insights) { [self] preview in
            showingInsightsPreview = preview
            tab = .insights
            return true
        }
    }

    func job(_ id: UUID) -> Job { data.ledger.jobs.first { $0.id == id } ?? jobs[0] }
    func rows(in range: DayRange, jobID: UUID? = nil, fullHistory: Bool = false) -> [EarnedShift] {
        earned.filter {
            (fullHistory || hasPro || $0.shift.day >= historyCutoff) && range.contains($0.shift.day)
                && (jobID == nil || $0.shift.jobID == jobID)
        }
    }
    func rows(on day: Day) -> [EarnedShift] {
        Array(earned.filter { $0.shift.day == day }.reversed())
    }

    func display(_ amount: Int) -> String { hidden ? L.t("••••") : Money.text(amount) }
    func hourly(_ amount: Int?) -> String { amount.map { L.f("%@ / hr", Money.text($0)) } ?? "—" }

    @discardableResult
    func set<T>(_ setting: WritableKeyPath<Preferences, T>, _ value: T) -> Bool {
        var next = data
        next.preferences[keyPath: setting] = value
        return commit(next, requestCloud: false)
    }

    func preview(_ shift: Shift) -> EarnedShift? {
        var shifts = data.ledger.shifts.filter { $0.id != shift.id }
        shifts.append(shift)
        return Earnings.calculate(shifts, firstWeekday: data.preferences.firstWeekday).first { $0.id == shift.id }
    }

    @discardableResult
    func save(_ draft: Shift, new: Bool) -> Bool {
        guard draft.isValid, data.ledger.jobs.contains(where: { $0.id == draft.jobID }) else { return false }
        var next = data
        var shift = draft
        if !new {
            guard let record = next.ledger.entries.first(where: { $0.id == draft.id }), !record.deleted else { return false }
            shift.updated = max(Date(), record.updated.addingTimeInterval(0.001))
            if var existing = record.shift {
                existing.updated = shift.updated
                if existing == shift { return true }
            }
        } else {
            guard canAddShift else { sheet = .paywall; return false }
            guard !next.ledger.entries.contains(where: { $0.id == draft.id }) else { return false }
            shift.updated = Date()
            shift.created = shift.updated
            next.preferences.savedShifts += 1
            next.preferences.loggedFirstShift = true
            next.preferences.lastJob = shift.jobID
            var job = self.job(shift.jobID)
            job.updated = max(shift.updated, job.updated.addingTimeInterval(0.001))
            job.time = shift.time
            job.hourly = shift.hourly
            next.ledger.put(job)
        }
        next.ledger.put(shift)
        let ask = new && next.preferences.savedShifts == 3 && !next.preferences.reviewRequested && !isolated
        if ask { next.preferences.reviewRequested = true }
        guard commit(next) else { return false }
        if new {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            tab = .home
            sheet = nil
            if ask { pendingReview = true }
            scheduleReminder(shift: shift)
        }
        return true
    }

    @discardableResult
    func saveJob(_ input: Job) -> Bool {
        let existing = data.ledger.jobs.first { $0.id == input.id }
        guard existing != nil || requirePro() else { return false }
        guard input.isValid else { return false }
        var job = input
        job.updated = max(Date(), (existing?.updated ?? .distantPast).addingTimeInterval(0.001))
        var next = data
        next.ledger.put(job)
        return commit(next)
    }

    func createJob(named name: String) -> Job? {
        guard requirePro() else { return nil }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let job = Job(name: clean, color: data.ledger.jobs.count % 5)
        return saveJob(job) ? job : nil
    }

    func deactivate(_ shift: Shift) {
        var next = data
        guard let index = next.ledger.entries.firstIndex(where: { $0.id == shift.id && !$0.deleted }) else { return }
        next.ledger.entries[index].deleted = true
        next.ledger.entries[index].updated = max(Date(), next.ledger.entries[index].updated.addingTimeInterval(0.001))
        guard commit(next) else { return }
        undoID = shift.id
        undoTimer?.cancel()
        undoTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.undoID = nil
        }
    }

    func restore(_ id: UUID) {
        var next = data
        guard let entry = deleted.first(where: { $0.id == id }), var shift = entry.shift else { return }
        shift.updated = max(Date(), entry.updated.addingTimeInterval(0.001))
        next.ledger.put(shift)
        if commit(next), undoID == id { undoID = nil }
    }

    func open(_ url: URL) {
        guard !locked, !awaitingFirstPaywall, !firstPaywallVisible else { pendingURL = url; return }
        if url.isFileURL {
            restoreFile(url)
            return
        }
        if url.scheme == "tipsheet", url.host == "log" { logShift(); return }
        if url == WidgetBridge.controlURL {
            guard canAddShift else { sheet = .paywall; return }
            withPremium(.lockScreenControl) { [self] _ in
                guard canAddShift else { sheet = .paywall; return false }
                logShift()
                return true
            }
            return
        }
        if url.scheme == "tipsheet", let host = url.host,
           let style = WidgetBridge.PremiumStyle(rawValue: host) {
            previewWidget(style)
            return
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let code: String?
        if url.scheme == "tipsheet", url.host == "setup" {
            code = components.queryItems?.first(where: { $0.name == "code" })?.value
        } else if url.scheme == "https", url.host == StoreLinks.support.host, url.path == StoreLinks.support.path {
            code = components.fragment
        } else { return }
        guard let code, JobSetup.parse(code) != nil else { return }
        _ = addSetup(code)
    }

    @discardableResult
    func addSetup(_ code: String) -> Bool {
        guard let setup = JobSetup.parse(code) else {
            notice = L.t("That setup code could not be read.")
            return false
        }
        let candidate = setup.job()
        if jobs.contains(where: {
            $0.name == candidate.name && $0.hourly == candidate.hourly && $0.overtime == candidate.overtime
                && $0.rules == candidate.rules
        }) {
            importCode = ""
            notice = L.t("This job setup is already saved.")
            return true
        }
        let existing = jobs.first { $0.id == Job.defaultID && $0.updated == .distantPast }
        var job = candidate
        if let existing, data.ledger.shifts.isEmpty { job.id = existing.id }
        if job.id != existing?.id, !hasPro {
            importCode = code
            sheet = .paywall
            return false
        }
        withPremium(.jobSetup) { [self] _ in
            if job.id == existing?.id, !data.ledger.shifts.isEmpty, !requirePro() { return false }
            guard saveJob(job) else { return false }
            importCode = ""
            notice = L.f("Added %@", job.title)
            return true
        }
        return true
    }

    func restoreFile(_ url: URL) {
        do {
            let raw = try readFile(url)
            let backup = try JSONDecoder().decode(Ledger.self, from: raw)
            guard backup.isValid else { throw ExchangeError.invalidFile }
            var next = data
            next.ledger = next.ledger.merged(with: backup)
            if !next.ledger.shifts.isEmpty { next.preferences.loggedFirstShift = true }
            if commit(next) {
                notice = L.t("Backup merged with your records.")
                if case .shift(_, nil, _) = sheet, !data.ledger.shifts.isEmpty { sheet = nil }
            }
        } catch { notice = L.t("Could not restore this backup.") }
    }

    func loadCSV(_ url: URL) {
        guard canUsePremium(.csvImport) else { return }
        do {
            let raw = try readFile(url)
            guard let source = String(data: raw, encoding: .utf8) else { throw ExchangeError.invalidFile }
            importRows = try ShiftCSV.parse(source)
        } catch ExchangeError.invalidRow(let line) {
            notice = L.f("Check CSV row %@.", String(line))
        } catch { notice = L.t("Could not read this CSV file.") }
    }

    func confirmCSV() -> Bool {
        guard !importRows.isEmpty else { return false }
        var next = data
        var signatures = Dictionary(grouping: next.ledger.shifts, by: importSignature).mapValues { $0.count }
        for row in importRows {
            let name = row.job.isEmpty ? L.t("My job") : row.job
            var found = next.ledger.jobs.first { $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame }
            if !hasPro, found == nil, next.ledger.shifts.isEmpty, next.ledger.jobs.count == 1,
               var unused = next.ledger.jobs.first, unused.updated == .distantPast {
                unused.name = row.job
                unused.updated = now
                guard unused.isValid else { return false }
                next.ledger.put(unused)
                found = unused
            }
            let job = found ?? Job(name: row.job, color: next.ledger.jobs.count % 5)
            let shift = row.makeShift(jobID: job.id, now: now)
            let signature = importSignature(shift)
            if let matches = signatures[signature], matches > 0 {
                signatures[signature] = matches - 1
                continue
            }
            guard hasPro || (found != nil && next.ledger.shifts.count < Entitlement.freeShiftLimit) else {
                sheet = .paywall
                return false
            }
            if found == nil { next.ledger.put(job) }
            next.ledger.put(shift)
        }
        next.preferences.loggedFirstShift = true
        guard commit(next) else { return false }
        importRows = []
        notice = L.t("CSV import finished.")
        return true
    }

    private func importSignature(_ shift: Shift) -> String {
        let numbers = [shift.time.start, shift.time.end, shift.time.breakMinutes, shift.card, shift.cash,
                       shift.pool, shift.tipOut, shift.hourly, shift.sales, shift.covers]
        let fields = [shift.day.rawValue, shift.jobID.uuidString, String(shift.reported ?? -1),
                      shift.recipientNames, shift.notes] + shift.tags
        return numbers.map { String($0) }.joined(separator: ",") + fields.map { "\($0.utf8.count):\($0)" }.joined()
    }

    private func readFile(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 24_000_000 else { throw ExchangeError.invalidFile }
        return try Data(contentsOf: url)
    }

    func exportBackup() {
        withPremium(.backupExport) { [self] _ in
            prepareExport { [try ExportFiles.write(JSONEncoder().encode(data.ledger), as: "Tipsheet-backup.tipsheet")] }
        }
    }

    func exportCSV() {
        withPremium(.csvExport) { [self] _ in
            prepareExport { [try ExportFiles.csv(earned, jobName: { self.job($0).title })] }
        }
    }

    func prepareExport(_ files: () throws -> [URL]) -> Bool {
        do { pendingFiles = try files(); return true }
        catch { notice = L.t("Could not prepare the export."); return false }
    }

    func setReminders(_ enabled: Bool) async {
        if enabled {
            if !isolated, !(await Reminders.authorize()) {
                notice = L.t("Allow notifications in iPhone Settings to use reminders.")
                return
            }
            set(\.reminders, true)
            scheduleReminder(endMinute: earned.last?.shift.time.end ?? defaultJob.time.end)
        } else {
            set(\.reminders, false)
            if !isolated { Reminders.cancel() }
        }
    }

    func setReminderPlan(_ plan: ReminderPlan) {
        if plan == .afterShift {
            set(\.reminderPlan, plan)
            scheduleReminder(endMinute: earned.last?.shift.time.end ?? defaultJob.time.end)
            return
        }
        withPremium(.advancedReminders) { [self] preview in
            if !isolated, !(await Reminders.authorize()) {
                notice = L.t("Allow notifications in iPhone Settings to use reminders.")
                return false
            }
            var next = data
            next.preferences.reminders = true
            if !preview { next.preferences.reminderPlan = plan }
            guard commit(next, requestCloud: false) else { return false }
            if !isolated {
                let endMinute = earned.last?.shift.time.end ?? defaultJob.time.end
                let expiry = preview || data.entitlement.purchasedPro || Launch.freePeriod ? nil : data.entitlement.trialEnd
                Reminders.schedule(endMinute: endMinute, after: Date(), plan: plan, premiumUntil: expiry)
            }
            if preview { notice = L.t("Advanced reminder scheduled for your next shift.") }
            return true
        }
    }

    private func scheduleReminder(shift: Shift) {
        scheduleReminder(endMinute: shift.time.end)
    }

    private func scheduleReminder(endMinute: Int) {
        guard !isolated, data.preferences.reminders else { return }
        let plan = hasPro ? data.preferences.reminderPlan ?? .afterShift : .afterShift
        let expiry = data.entitlement.purchasedPro || Launch.freePeriod ? nil : data.entitlement.trialEnd
        Reminders.schedule(endMinute: endMinute, after: Date(), plan: plan, premiumUntil: expiry)
    }

    func setCloud(_ enabled: Bool) {
        set(\.cloudEnabled, enabled)
        if enabled { requestCloud() }
        else { syncing?.cancel(); cloudState = .disabled }
    }

    func requestCloud() {
        guard !isolated, !storageBlocked, data.preferences.cloudEnabled else { return }
        cloudNeedsRun = true
        guard syncing == nil else { return }
        syncing = Task { [weak self] in await self?.syncLoop() }
    }

    private func syncLoop() async {
        defer {
            syncing = nil
            if cloudNeedsRun && data.preferences.cloudEnabled { requestCloud() }
        }
        while cloudNeedsRun && data.preferences.cloudEnabled && !Task.isCancelled {
            cloudNeedsRun = false
            cloudState = .running
            do {
                let account = try await cloud.account()
                try Task.checkCancellation()
                if let known = data.preferences.cloudAccount, known != account { throw CloudProblem.changedAccount }
                if data.preferences.cloudAccount == nil {
                    var bound = data
                    bound.preferences.cloudAccount = account
                    guard commit(bound, requestCloud: false) else { cloudState = .failed; return }
                }
                var local = data.ledger
                local.purge(at: now)
                let remote = try await cloud.sync(local, account: account, at: now)
                try Task.checkCancellation()
                guard data.preferences.cloudEnabled else { return }
                var next = data
                next.ledger = next.ledger.merged(with: remote)
                next.ledger.purge(at: now)
                next.preferences.lastSync = Date()
                if !next.ledger.shifts.isEmpty { next.preferences.loggedFirstShift = true }
                guard commit(next, requestCloud: false) else { cloudState = .failed; return }
                cloudState = .synced(next.preferences.lastSync ?? now)
            } catch is CancellationError {
                return
            } catch CloudProblem.unavailable {
                cloudState = .unavailable
            } catch CloudProblem.changedAccount {
                cloudState = .changedAccount
            } catch {
                if !Task.isCancelled { cloudState = .failed }
            }
        }
    }

    func loadProducts() async {
        guard !isolated, !Launch.freePeriod else { return }
        do {
            let available = try await Product.products(for: [Self.proID])
            products = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0) })
        } catch { purchaseMessage = L.t("The App Store is currently unavailable.") }
    }

    func purchasePro() async {
        guard !isolated, !busy, !Launch.freePeriod else { return }
        busy = true
        purchaseMessage = nil
        defer { busy = false }
        if products[Self.proID] == nil { await loadProducts() }
        guard let product = products[Self.proID] else {
            purchaseMessage = L.t("The App Store is currently unavailable.")
            return
        }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await refreshEntitlements(verified: transaction)
                await transaction.finish()
                if data.entitlement.purchasedPro { purchaseMessage = L.t("Premium is unlocked.") }
                else { purchaseMessage = L.t("Purchase could not be completed.") }
            case .success(.unverified):
                purchaseMessage = L.t("Purchase could not be verified.")
            case .pending:
                purchaseMessage = L.t("Purchase pending approval.")
            case .userCancelled: break
            @unknown default: break
            }
        } catch { purchaseMessage = L.t("Purchase could not be completed.") }
    }

    func restorePurchases() async {
        guard !isolated, !busy, !Launch.freePeriod else { return }
        busy = true
        purchaseMessage = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if data.entitlement.purchasedPro { purchaseMessage = L.t("Premium is unlocked.") }
            else if hasPro { purchaseMessage = L.t("Premium access restored.") }
            else { purchaseMessage = L.t("No Premium purchase found.") }
        } catch { purchaseMessage = L.t("Purchases could not be restored.") }
    }

    private func refreshEntitlements(verified: Transaction? = nil) async {
        var purchased = verified?.productID == Self.proID
        var claim = verified?.productID == Self.legacyTrialID ? verified?.originalPurchaseDate : nil
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, transaction.revocationDate == nil else { continue }
            if transaction.productID == Self.proID { purchased = true }
            if transaction.productID == Self.legacyTrialID {
                claim = min(claim ?? transaction.originalPurchaseDate, transaction.originalPurchaseDate)
            }
        }
        var next = data
        next.entitlement.purchasedPro = purchased
        if let claim { next.entitlement.restoreLegacyAccess(claimedAt: claim) }
        guard next.entitlement != data.entitlement else { return }
        if let start = next.entitlement.trialStart { TrialClock.keep(start) }
        let previouslyPro = hasPro
        guard commit(next, requestCloud: false) else { return }
        if !hasPro { locked = false }
        if hasPro, !importCode.isEmpty { _ = addSetup(importCode) }
        if previouslyPro != hasPro, let shift = earned.last?.shift { scheduleReminder(shift: shift) }
    }

    private func commit(_ next: AppData, requestCloud: Bool = true) -> Bool {
        guard !storageBlocked else { return false }
        var next = next
        if next.entitlement.trialDays > 0,
           next.preferences.legacyShiftIDs == nil || next.entitlement.trialEnd.map({ now < $0 }) == true {
            var legacyIDs = next.preferences.legacyShiftIDs ?? []
            legacyIDs.formUnion(next.ledger.shifts.map(\.id))
            next.preferences.legacyShiftIDs = legacyIDs
        }
        do {
            if !isolated { try LocalStore.save(next) }
            let recalculate = data.ledger != next.ledger || data.preferences.firstWeekday != next.preferences.firstWeekday
            let changedWidget = recalculate || data.entitlement != next.entitlement
                || data.preferences.hideAmounts != next.preferences.hideAmounts || data.preferences.biometrics != next.preferences.biometrics
            data = next
            if recalculate { rebuild() }
            else if changedWidget { writeWidget() }
            if requestCloud { self.requestCloud() }
            return true
        } catch {
            notice = L.t("Could not save changes. Try again after freeing storage.")
            return false
        }
    }

    private func rebuild() {
        earned = Earnings.calculate(data.ledger.shifts, firstWeekday: data.preferences.firstWeekday)
        writeWidget()
    }

    private func writeWidget() {
        guard !isolated, let snapshot = widgetSnapshot() else { return }
        WidgetBridge.save(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func previewWidget(_ style: WidgetBridge.PremiumStyle) {
        let feature: PremiumFeature = style == .home ? .widgetStyles : .lockScreenWidget
        withPremium(feature) { [self] preview in
            if preview, !isolated {
                guard let snapshot = widgetSnapshot(), WidgetBridge.savePreview(snapshot, style: style) else {
                    notice = L.t("Could not prepare the widget.")
                    return false
                }
                WidgetCenter.shared.reloadAllTimelines()
            }
            notice = L.t("Add Weekly earnings from the widget gallery.")
            return true
        }
    }

    private func widgetSnapshot() -> WidgetBridge.Snapshot? {
        guard let periodEnd = week.end.date() else { return nil }
        let weekRows = rows(in: week)
        let total = Totals(weekRows)
        let values = (0..<7).map { day in max(0, Totals(weekRows.filter { $0.shift.day == week.start.adding(day) }).total) }
        let maxValue = Double(max(1, values.max() ?? 0))
        let hidden = hidden || data.preferences.biometrics
        return WidgetBridge.Snapshot(total: hidden ? "••••" : Money.text(total.total), hourly: hidden ? "••••" : hourly(total.hourly),
            bars: hidden ? [] : values.map { Double($0) / maxValue }, currentDay: (0..<7).first { week.start.adding($0) == today } ?? 0,
            periodEnd: periodEnd, proUntil: data.entitlement.trialEnd,
            unlimited: Launch.freePeriod || data.entitlement.purchasedPro, hidden: hidden)
    }
}

enum DemoData {
    static var reference: Date {
        let day = Day(rawValue: "2025-11-15").date() ?? Date()
        return day.addingTimeInterval(14 * 3600)
    }

    static func make(now: Date) -> AppData {
        var data = AppData()
        let today = Day(now)
        let start = today.week(firstWeekday: 2).start
        let first = Job(id: Job.defaultID, name: "The Larder · Server", hourly: 750,
                        time: WorkTime(start: 990, end: 70, breakMinutes: 30),
                        rules: [TipRule(name: "Bar", basis: .sales, value: 150), TipRule(name: "Busser", basis: .tips, value: 300)])
        let second = Job(name: "Ninth St Bar · Bartender", color: 1, hourly: 675,
                         time: WorkTime(start: 1140, end: 120))
        data.ledger.jobs = [first, second]
        for (index, day) in [-12, -10, -9, -7, -6, -5, -3, 1, 2, 4, 5].enumerated() {
            let job = index % 3 == 2 ? second : first
            var shift = Shift(updated: now, created: now, day: start.adding(day), jobID: job.id, time: job.time,
                              hourly: job.hourly, card: 12_450 + (index % 5) * 2860, cash: 4900 + index * 450, sales: 128_000)
            shift.payouts = job.rules.map { $0.payout(sales: shift.sales, tips: shift.gross) }
            data.ledger.put(shift)
        }
        data.preferences.lastJob = first.id
        data.preferences.loggedFirstShift = true
        return data
    }
}
