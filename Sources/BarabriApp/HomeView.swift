import SwiftUI
import BarabriCore

/// Home tab: the budget headline, what you are owed and owe, quick actions and recent activity.
struct HomeView: View {
    @ObservedObject var model: AppModel
    @Binding var sheet: ActiveSheet?
    @Binding var selection: Tab

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spacing) {
                    greeting
                    BudgetHeroCard(model: model)
                    balanceTiles
                    quickActions
                    recentActivity
                }
                .padding(.horizontal, Theme.spacing)
                .padding(.bottom, 24)
            }
            .screenBackground()
            .navigationTitle("Barabri")
            .refreshable { await model.load() }
        }
    }

    private var greeting: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Assalam-o-Alaikum, \(model.environment.userName)")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            Text(monthTitle)
                .font(.headline)
        }
        .padding(.top, 4)
    }

    private var monthTitle: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: Date())
    }

    private var balanceTiles: some View {
        HStack(spacing: 12) {
            BalanceTile(
                title: "Owed to you",
                amount: model.summary?.receivables ?? 0,
                systemImage: "arrow.down.left.circle.fill",
                tint: Theme.positive
            )
            BalanceTile(
                title: "You owe",
                amount: model.summary?.payables ?? 0,
                systemImage: "arrow.up.right.circle.fill",
                tint: Theme.negative
            )
        }
    }

    private var quickActions: some View {
        HStack(spacing: 12) {
            QuickAction(title: "Expense", systemImage: "cart.fill") { sheet = .personalExpense }
            QuickAction(title: "Split bill", systemImage: "person.2.fill") { sheet = .groupExpense(groupID: nil) }
            QuickAction(title: "Settle up", systemImage: "checkmark.seal.fill") {
                if let group = model.groups.first {
                    sheet = .settleUp(groupID: group.id, from: nil, to: nil, amount: nil)
                } else {
                    sheet = .newGroup
                }
            }
        }
    }

    private var recentActivity: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Recent activity", action: ("See all", { selection = .activity }))
            VStack(spacing: 0) {
                if model.activity.isEmpty {
                    EmptyStateView(
                        systemImage: "sparkles",
                        title: "Nothing yet",
                        message: "Add an expense or split a bill and it will show up here."
                    )
                } else {
                    ForEach(Array(model.activity.prefix(5).enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 62) }
                        ActivityRow(item: item)
                    }
                }
            }
            .card(padding: 12)
        }
    }
}

/// The green headline card: budget left this month and how much of it is used.
struct BudgetHeroCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(model.budget?.name ?? "Monthly budget", systemImage: "wallet.pass.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                if let summary = model.budgetSummary, summary.isOverBudget {
                    Text("Over budget")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.2), in: Capsule())
                        .foregroundStyle(.white)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Left to spend")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.8))
                AmountText(amount: model.summary?.budgetRemaining ?? 0, size: 38, weight: .bold, color: .white)
            }

            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25))
                        Capsule().fill(.white).frame(width: proxy.size.width * min(usedFraction, 1))
                    }
                }
                .frame(height: 8)
                HStack {
                    Text("Spent \(RupeeFormatter.string(from: model.budgetSummary?.spent ?? 0))")
                    Spacer()
                    Text("of \(RupeeFormatter.string(from: model.budget?.limit.amount ?? 0))")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
            }

            Divider().overlay(.white.opacity(0.25))

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cash change")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                    AmountText(amount: model.summary?.cashChange ?? 0, size: 17, weight: .semibold, color: .white)
                }
                Spacer()
                Text("Net money in and out of your pocket")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 150, alignment: .trailing)
            }
        }
        .padding(20)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Theme.accent.opacity(0.25), radius: 14, x: 0, y: 8)
    }

    private var usedFraction: Double {
        guard let summary = model.budgetSummary, summary.budget.limit.amount > 0 else { return 0 }
        return NSDecimalNumber(decimal: summary.spent / summary.budget.limit.amount).doubleValue
    }
}

private struct BalanceTile: View {
    let title: String
    let amount: Decimal
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(tint)
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.secondaryText)
            AmountText(amount: amount, size: 22, weight: .bold, color: amount == 0 ? .primary : tint)
        }
        .card()
    }
}

private struct QuickAction: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 46, height: 46)
                    .background(Theme.accentSoft, in: Circle())
                    .foregroundStyle(Theme.accent)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 8, x: 0, y: 3)
        }
        .buttonStyle(.plain)
    }
}
