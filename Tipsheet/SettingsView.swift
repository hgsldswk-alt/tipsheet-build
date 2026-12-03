import StoreKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.requestReview) private var requestReview
    @State private var input: Input?
    @State private var showPicker = false
    @State private var previewCSV = false

    private enum Input: Equatable { case backup, csv }

    var body: some View {
        NavigationStack {
            Form {
                if !Launch.freePeriod {
                    Section {
                        upgradeCard
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                Section {
                    NavigationLink {
                        JobsView()
                    } label: { Label(L.t("Jobs"), systemImage: "briefcase") }
                    Picker(L.t("Week starts on"), selection: binding(\.firstWeekday)) {
                        ForEach(1...7, id: \.self) { day in
                            Text(weekday(day)).tag(day)
                        }
                    }
                    Picker(L.t("Pay cycle"), selection: binding(\.payCycle)) {
                        ForEach(PayCycle.allCases) { cycle in Text(cycle.title).tag(cycle) }
                    }
                    if model.data.preferences.payCycle == .biweekly {
                        DatePicker(L.t("First day of a pay period"), selection: Binding(
                            get: { model.data.preferences.payAnchor.date() ?? model.now },
                            set: { model.set(\.payAnchor, Day($0)) }), displayedComponents: .date)
                    }
                }

                Section {
                    Toggle(L.t("Hide amounts"), isOn: binding(\.hideAmounts))
                    Toggle(L.t("Face ID or passcode"), isOn: Binding(get: { model.data.preferences.biometrics && model.hasPro },
                        set: { value in Task { await model.setBiometrics(value) } }))
                    Toggle(L.t("After-shift reminder"), isOn: Binding(get: { model.data.preferences.reminders },
                        set: { value in Task { await model.setReminders(value) } }))
                    Menu {
                        ForEach(ReminderPlan.allCases, id: \.self) { plan in
                            Button(plan.title) { model.setReminderPlan(plan) }
                        }
                    } label: { Label(L.t("Reminder timing"), systemImage: "bell.badge") }
                    .accessibilityIdentifier("reminderTiming")
                    Menu {
                        ForEach(LedgerTheme.allCases, id: \.self) { theme in
                            Button(theme.title) { model.setTheme(theme) }
                        }
                    } label: { Label(L.t("Color theme"), systemImage: "paintpalette") }
                    .accessibilityIdentifier("colorTheme")
                }

                Section(L.t("Widgets")) {
                    Label(L.t("Small Home Screen widget"), systemImage: "square")
                    Button { model.previewWidget(.home) } label: {
                        Label(L.t("More widget sizes"), systemImage: "square.grid.2x2")
                    }
                    .accessibilityIdentifier("moreWidgets")
                    Button { model.previewWidget(.lockScreen) } label: {
                        Label(L.t("Lock Screen widget"), systemImage: "lock.rectangle")
                    }
                    .accessibilityIdentifier("lockScreenWidget")
                }

                Section(L.t("Your data")) {
                    Toggle(L.t("iCloud sync"), isOn: Binding(get: { model.data.preferences.cloudEnabled }, set: model.setCloud))
                    if model.data.preferences.cloudEnabled {
                        Button { model.requestCloud() } label: {
                            Label(cloudStatus, systemImage: "icloud").font(.subheadline)
                        }
                        .disabled(model.cloudState == .running)
                    }
                    Button(L.t("Export CSV")) { model.exportCSV() }.accessibilityIdentifier("exportCSV")
                    Button(L.t("Export backup")) { model.exportBackup() }
                    Button(L.t("Restore backup")) { pick(.backup) }
                    Button(L.t("Import CSV")) { if model.canUsePremium(.csvImport) { pick(.csv) } }
                    if !model.hasPro, !model.olderShifts.isEmpty {
                        NavigationLink(L.t("Manage older shifts")) { OlderShiftsView() }
                    }
                    NavigationLink(L.t("Recently deleted")) { TrashView() }
                }

                Section {
                    Button { model.sheet = .coworker } label: {
                        Label(L.t("Tell a coworker"), systemImage: "person.2")
                    }
                    Link(destination: StoreLinks.support) { Label(L.t("Privacy and help"), systemImage: "questionmark.circle") }
                    Button { requestReview() } label: { Label(L.t("Rate Tipsheet"), systemImage: "star") }
                }
            }
            .scrollContentBackground(.hidden).ledgerCanvas()
            .navigationTitle(L.t("Settings")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton() } }
            .navigationDestination(isPresented: $previewCSV) { CSVPreview() }
            .onChange(of: model.importRows.isEmpty) { _, empty in
                if !empty { previewCSV = true }
            }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: input == .backup ? [.tipsheetBackup] : [.commaSeparatedText, .plainText]) { result in
            guard let url = try? result.get() else { return }
            if input == .backup { model.restoreFile(url) }
            else { model.loadCSV(url) }
        }
        .accessibilityIdentifier("settingsScreen")
    }

    private var upgradeCard: some View {
        Button { model.sheet = .paywall } label: {
            HStack(spacing: 13) {
                Image(systemName: model.data.entitlement.purchasedPro ? "checkmark.seal.fill" : "lock.open.fill")
                    .font(.headline)
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.data.entitlement.purchasedPro ? L.t("Premium is unlocked.") : L.t("Unlock Premium"))
                        .font(.headline)
                    let days = model.data.entitlement.remainingDays(at: model.now)
                    Text(!model.data.entitlement.purchasedPro && model.hasPro && days > 0
                         ? L.remainingPremium(days)
                         : L.t("One-time purchase · Lifetime access"))
                        .font(.footnote).foregroundStyle(.white.opacity(0.92))
                }
                Spacer(minLength: 5)
                Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
            }
            .padding(15)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Color(red: 0.09, green: 0.25, blue: 0.21),
                                                Color(red: 0.18, green: 0.42, blue: 0.35)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("upgradeButton")
    }

    private func pick(_ file: Input) {
        input = file
        model.importRows = []
        showPicker = true
    }

    private func binding<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { model.data.preferences[keyPath: key] }, set: { _ = model.set(key, $0) })
    }

    private func weekday(_ day: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        return formatter.weekdaySymbols[day - 1]
    }

    private var cloudStatus: String {
        switch model.cloudState {
        case .checking: L.t("Check iCloud sync")
        case .disabled: L.t("iCloud sync off")
        case .unavailable: L.t("iCloud unavailable · records saved on this iPhone")
        case .running: L.t("Syncing with iCloud…")
        case .synced(let date): L.f("Synced %@", date.formatted(.relative(presentation: .named)))
        case .failed: L.t("Sync paused · tap to retry")
        case .changedAccount: L.t("iCloud account changed · sync paused")
        }
    }
}

extension UTType {
    static let tipsheetBackup = UTType(exportedAs: "com.hgsldswk.tipsheet.backup")
}

private struct OlderShiftsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            ForEach(model.olderShifts) { item in
                let shift = item.shift
                Button {
                    if model.data.preferences.legacyShiftIDs?.contains(shift.id) == true {
                        model.sheet = .shift(shift.day, shift, focus: false)
                    } else {
                        model.withPremium(.history) { _ in
                            model.sheet = .shift(shift.day, shift, focus: false)
                            return true
                        }
                    }
                } label: {
                    Label(Display.day(shift.day, style: .dateTime.year().month().day()),
                          systemImage: model.data.preferences.legacyShiftIDs?.contains(shift.id) == true ? "square.and.pencil" : "lock")
                }
                .swipeActions {
                    Button(role: .destructive) { model.deactivate(shift) } label: { Label(L.t("Delete"), systemImage: "trash") }
                }
            }
        }
        .scrollContentBackground(.hidden).ledgerCanvas()
        .navigationTitle(L.t("Manage older shifts"))
    }
}

struct TrashView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            if model.deleted.isEmpty { Text(L.t("No recently deleted shifts")).foregroundStyle(Palette.subdued) }
            else {
                Section {
                    ForEach(model.deleted) { entry in
                        if let shift = entry.shift {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(model.job(shift.jobID).title)
                                    Text(Display.day(shift.day)).font(.caption).foregroundStyle(Palette.subdued)
                                }
                                Spacer()
                                Button(L.t("Restore")) { model.restore(entry.id) }
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).ledgerCanvas()
        .navigationTitle(L.t("Recently deleted")).navigationBarTitleDisplayMode(.inline)
    }
}

struct CSVPreview: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                ForEach(Array(model.importRows.prefix(40).enumerated()), id: \.offset) { item in
                    let row = item.element
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L.f("%@ · %@", Display.day(row.day), row.job.isEmpty ? L.t("My job") : row.job))
                        Text(L.f("%@ in tips · %@ hr", model.display(row.card + row.cash + row.pool - row.tipOut), Display.hours(row.time.minutes)))
                            .font(.caption).foregroundStyle(Palette.subdued)
                    }
                }
            } header: {
                Text(L.f("Shifts to import: %@", model.importRows.count.formatted()))
            }
        }
        .scrollContentBackground(.hidden).ledgerCanvas()
        .navigationTitle(L.t("CSV preview")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L.t("Import")) {
                    model.withPremium(.csvImport) { _ in
                        guard model.confirmCSV() else { return false }
                        dismiss()
                        return true
                    }
                }
                    .disabled(model.importRows.isEmpty)
            }
        }
        .onDisappear { model.importRows = [] }
    }
}

struct JobsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var newJob = false

    var body: some View {
        List {
            ForEach(model.jobs) { job in
                NavigationLink {
                    JobEditor(job: job)
                } label: {
                    HStack(spacing: 8) { JobDot(job: job); Text(job.title) }
                }
            }
            Button {
                if model.requirePro() { newJob = true }
            } label: { Label(L.t("New job"), systemImage: "plus") }
        }
        .scrollContentBackground(.hidden).ledgerCanvas().navigationTitle(L.t("Jobs")).navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $newJob) { JobEditor(job: Job(color: model.jobs.count % 5), creating: true) }
    }
}

private struct RuleDraft: Identifiable {
    var rule: TipRule
    var amount: String
    var id: UUID { rule.id }

    init(_ rule: TipRule) {
        self.rule = rule
        amount = rule.value == 0 ? "" : Money.entry(rule.value)
    }
}

struct JobEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var job: Job
    @State private var hourly: String
    @State private var rules: [RuleDraft]
    @State private var showRules = false
    @State private var showOvertime = false
    let creating: Bool

    init(job: Job, creating: Bool = false) {
        _job = State(initialValue: job)
        _hourly = State(initialValue: job.hourly == 0 ? "" : Money.entry(job.hourly))
        _rules = State(initialValue: job.rules.map(RuleDraft.init))
        self.creating = creating
    }

    var body: some View {
        Form {
            Section {
                TextField(L.t("Job name"), text: $job.name)
                TextField(L.t("Base hourly wage"), text: $hourly).keyboardType(.decimalPad)
                HStack {
                    Text(L.t("Job color"))
                    Spacer()
                    ForEach(Palette.jobs.indices, id: \.self) { index in
                        Button {
                            guard job.color != index else { return }
                            model.withPremium(.jobColor) { _ in job.color = index; return true }
                        } label: {
                            Circle().fill(Palette.jobs[index]).overlay {
                                if job.color == index { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) }
                            }.frame(width: 23, height: 23).frame(minWidth: 33, minHeight: 42)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L.f("Color %@", String(index + 1)))
                        .accessibilityAddTraits(job.color == index ? .isSelected : [])
                    }
                }
                DatePicker(L.t("Start"), selection: clock(\.start), displayedComponents: .hourAndMinute)
                DatePicker(L.t("End"), selection: clock(\.end), displayedComponents: .hourAndMinute)
                Stepper(L.f("%@ min break", String(job.time.breakMinutes)), value: $job.time.breakMinutes, in: 0...240, step: 5)
            }
            Section(L.t("Overtime at 1.5×")) {
                if model.hasPro || showOvertime {
                    Toggle(L.t("After 40 hours per week"), isOn: $job.overtime.weekly)
                    Toggle(L.t("After 8 hours per day"), isOn: $job.overtime.daily)
                } else {
                    Button(L.t("Configure overtime")) {
                        model.withPremium(.overtime) { _ in showOvertime = true; return true }
                    }
                }
            }
            Section(L.t("Tip-out rules")) {
                if model.hasPro || showRules {
                    ForEach($rules) { $draft in
                        VStack(alignment: .leading) {
                            TextField(L.t("Recipient or role"), text: $draft.rule.name)
                            Picker(L.t("Calculation"), selection: $draft.rule.basis) {
                                ForEach(TipRule.Basis.allCases) { basis in Text(basis.title).tag(basis) }
                            }
                            TextField(draft.rule.basis == .fixed ? L.t("Amount") : L.t("Percentage"), text: $draft.amount)
                                .keyboardType(.decimalPad)
                        }
                    }
                    .onDelete { rules.remove(atOffsets: $0) }
                    Button(L.t("Add rule")) { rules.append(RuleDraft(TipRule())) }.disabled(rules.count >= 20)
                } else {
                    Button(L.t("Configure tip-out rules")) {
                        model.withPremium(.tipRules) { _ in showRules = true; return true }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).ledgerCanvas()
        .navigationTitle(creating ? L.t("New job") : job.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L.t("Save")) {
                    if let candidate, model.saveJob(candidate) { dismiss() }
                }
                .disabled(candidate == nil)
            }
        }
    }

    private var candidate: Job? {
        var value = job
        value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hourly = Money.cents(hourly), !creating || !value.name.isEmpty else { return nil }
        value.hourly = hourly
        if model.hasPro || showRules {
            value.rules = rules.compactMap { draft in
                guard let amount = Money.cents(draft.amount), !draft.amount.isEmpty else { return nil }
                var rule = draft.rule
                rule.name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
                rule.value = amount
                return rule.isValid ? rule : nil
            }
            guard value.rules.count == rules.count else { return nil }
        }
        return value.isValid ? value : nil
    }

    private func clock(_ key: WritableKeyPath<WorkTime, Int>) -> Binding<Date> {
        Binding(get: { Display.clock(job.time[keyPath: key]) }, set: { job.time[keyPath: key] = Display.minute($0) })
    }
}
