import SwiftUI
import BarabriCore

/// Budget tab: the monthly limit, spending per category with progress bars, and personal expenses.
struct BudgetView: View {
    @ObservedObject var model: AppModel
    @Binding var sheet: ActiveSheet?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spacing) {
                    BudgetHeroCard(model: model)
                    categories
                    personalExpenses
                }
                .padding(Theme.spacing)
            }
            .screenBackground()
            .navigationTitle("Budget")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        sheet = .personalExpense
                    } label: {
                        Label("Add expense", systemImage: "plus.circle.fill")
                    }
                }
            }
            .refreshable { await model.load() }
        }
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Categories", action: ("Add", { sheet = .addCategory }))
            VStack(spacing: 0) {
                let list = model.budget?.categories ?? []
                if list.isEmpty {
                    EmptyStateView(
                        systemImage: "square.grid.2x2",
                        title: "No categories",
                        message: "Split your budget into Food, Transport, Bills and more to see where it goes."
                    )
                } else {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, category in
                        if index > 0 { Divider().padding(.vertical, 4) }
                        CategoryRow(
                            category: category,
                            spent: model.budgetSummary?.spentByCategory[category.id] ?? 0
                        )
                    }
                    if let uncategorised = uncategorisedSpending, uncategorised > 0 {
                        Divider().padding(.vertical, 4)
                        HStack {
                            IconBadge(systemName: "tray.fill", tint: Theme.secondaryText, size: 32)
                            Text("Uncategorised").font(.subheadline.weight(.medium))
                            Spacer()
                            AmountText(amount: uncategorised, size: 15)
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .card(padding: 14)
        }
    }

    private var uncategorisedSpending: Decimal? {
        guard let summary = model.budgetSummary else { return nil }
        let categorised = summary.spentByCategory.values.reduce(Decimal(0), +)
        return summary.spent - categorised
    }

    private var personalExpenses: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Spending")
            VStack(spacing: 0) {
                let items = model.activity.filter { $0.kind == .personal }
                if items.isEmpty {
                    EmptyStateView(
                        systemImage: "cart",
                        title: "No spending yet",
                        message: "Tap + to record what you spend."
                    )
                } else {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 62) }
                        ActivityRow(item: item)
                    }
                }
            }
            .card(padding: 12)
        }
    }
}

private struct CategoryRow: View {
    let category: BudgetCategory
    let spent: Decimal

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                IconBadge(systemName: CategoryIcon.symbol(for: category.name), size: 32)
                Text(category.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(RupeeFormatter.string(from: spent)) of \(RupeeFormatter.string(from: category.limit.amount))")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(spent > category.limit.amount ? Theme.negative : Theme.secondaryText)
            }
            BudgetBar(fraction: fraction)
        }
        .padding(.vertical, 6)
    }

    private var fraction: Double {
        guard category.limit.amount > 0 else { return 0 }
        return NSDecimalNumber(decimal: spent / category.limit.amount).doubleValue
    }
}

/// Picks a fitting SF Symbol from a category's name.
enum CategoryIcon {
    static func symbol(for name: String) -> String {
        let lower = name.lowercased()
        let table: [(keys: [String], symbol: String)] = [
            (["food", "grocer", "dinner", "lunch", "restaurant", "khana"], "fork.knife"),
            (["transport", "fuel", "petrol", "uber", "careem", "travel"], "car.fill"),
            (["bill", "electric", "gas", "internet", "utility", "phone"], "bolt.fill"),
            (["rent", "home", "house"], "house.fill"),
            (["health", "medic", "doctor", "pharma"], "cross.case.fill"),
            (["shop", "cloth"], "bag.fill"),
            (["fun", "entertain", "movie", "game"], "gamecontroller.fill"),
            (["study", "book", "uni", "fee", "educat"], "book.fill")
        ]
        return table.first { entry in entry.keys.contains { lower.contains($0) } }?.symbol ?? "tag.fill"
    }
}
