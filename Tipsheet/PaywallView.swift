import SwiftUI

struct PaywallView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    hero
                    if typeSize.isAccessibilitySize { actions }
                    benefits
                    comparison
                }
                .padding(.horizontal, 20).padding(.bottom, 16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .ledgerCanvas()
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !typeSize.isAccessibilitySize { actions }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: {
                        Label(model.firstPaywallVisible ? L.t("Continue with Free") : L.t("Close"), systemImage: "xmark")
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("closePaywall")
                }
            }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 11) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "list.bullet.rectangle.portrait.fill")
                    .font(.system(size: 39, weight: .semibold))
                    .rotationEffect(.degrees(-10))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .padding(10)
                Image(systemName: "dollarsign.circle.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color(red: 1, green: 0.83, blue: 0.50), Color(red: 0.19, green: 0.35, blue: 0.29))
            }
            .accessibilityHidden(true)
            Text(L.t("Unlock Premium"))
                .font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Text(L.t("See what each shift earns and keep every record at your fingertips."))
                .font(.subheadline).foregroundStyle(.white.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .foregroundStyle(.white)
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(LinearGradient(colors: [Color(red: 0.09, green: 0.25, blue: 0.21),
                                              Color(red: 0.18, green: 0.42, blue: 0.35)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L.t("What you unlock")).font(.headline).accessibilityAddTraits(.isHeader)
            feature("briefcase.fill", Palette.accent, L.t("Unlimited shifts and jobs"),
                    L.t("Keep every shift and organize work by job."))
            feature("chart.bar.xaxis", Palette.jobs[3], L.t("Complete history and insights"),
                    L.t("Find better-paying shifts and compare pay periods."))
            feature("doc.text.fill", Palette.jobs[1], L.t("Exports and tip reports"),
                    L.t("Save CSV files, PDFs and portable backups."))
            feature("square.grid.2x2.fill", Palette.accent, L.t("Home and Lock Screen widgets"),
                    L.t("Check earnings at a glance in more sizes."))
            feature("bell.badge.fill", Palette.jobs[4], L.t("Advanced reminders and Face ID"),
                    L.t("Get a heads-up before clocking out and protect your records."))
            feature("paintpalette.fill", Palette.jobs[3], L.t("Themes and job rules"),
                    L.t("Pick your colors and automate tip-out and overtime."))
        }
        .padding(16).ledgerCard()
        .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
    }

    private func feature(_ icon: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.body.weight(.semibold))
                .foregroundStyle(color).frame(width: 38, height: 38)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(Palette.subdued)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L.t("Compare plans")).font(.headline).accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 9, verticalSpacing: 9) {
                GridRow {
                    Text(L.t("Feature")).fontWeight(.bold)
                    Text(L.t("Free")).fontWeight(.bold)
                    Text(L.t("Premium")).fontWeight(.bold).foregroundStyle(Palette.accent)
                }
                Divider()
                comparisonRow(L.t("Active shifts"), L.t("Up to 5"), L.t("Unlimited"))
                comparisonRow(L.t("History"), L.t("Recent"), L.t("Complete"))
                comparisonRow(L.t("Jobs"), L.t("1 job"), L.t("Unlimited"))
                comparisonRow(L.t("Widgets"), L.t("Small"), L.t("All sizes"))
                comparisonRow(L.t("Reminders"), L.t("Basic"), L.t("Advanced"))
            }
            .font(.footnote)
        }
        .padding(16).ledgerCard()
        .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
    }

    private func comparisonRow(_ label: String, _ free: String, _ premium: String) -> some View {
        GridRow {
            Text(label).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
            Text(free).foregroundStyle(Palette.subdued).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(L.f("%@ · %@ · %@", label, L.t("Free"), free))
            Text(premium).foregroundStyle(Palette.accent).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(L.f("%@ · %@ · %@", label, L.t("Premium"), premium))
        }
    }

    private var actions: some View {
        VStack(spacing: 3) {
            if model.data.entitlement.purchasedPro {
                Label(L.t("Premium is unlocked."), systemImage: "checkmark.circle.fill")
                    .font(.headline).foregroundStyle(Palette.accent)
            } else {
                let days = model.data.entitlement.remainingDays(at: model.now)
                if days > 0 && model.hasPro {
                    Text(L.remainingPremium(days))
                        .font(.footnote.weight(.medium))
                }
                Button {
                    Task { await model.purchasePro() }
                } label: {
                    let price = model.proPriceText
                    VStack(spacing: 3) {
                        Label(price.map { L.f("Buy once · %@", $0) } ?? L.t("See App Store price"), systemImage: "lock.open.fill")
                            .font(.headline)
                        Text(L.t("One-time purchase · Lifetime access")).font(.caption.weight(.medium))
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8).padding(.vertical, 7)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(Palette.onAccent)
                    .background(Palette.accent, in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("buyPro")
            }
            Text(L.t("No subscription. No ads."))
                .font(.caption).foregroundStyle(Palette.subdued)
            Button {
                Task { await model.restorePurchases() }
            } label: {
                Text(L.t("Restore purchases")).font(.subheadline.weight(.medium))
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("restorePurchases")
            if let message = model.purchaseMessage {
                Text(message).font(.footnote).multilineTextAlignment(.center)
                    .foregroundStyle(Palette.subdued).accessibilityIdentifier("purchaseStatus")
            }
        }
        .disabled(model.busy)
        .padding(.horizontal, 20).padding(.top, 8)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(Palette.background)
    }
}
