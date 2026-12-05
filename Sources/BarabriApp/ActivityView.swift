import SwiftUI
import BarabriCore

/// Activity tab: everything recorded, newest first, grouped by day.
struct ActivityView: View {
    @ObservedObject var model: AppModel
    @State private var filter: Filter = .all

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", personal = "Personal", groups = "Groups", settlements = "Settlements"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spacing) {
                    Picker("Show", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if days.isEmpty {
                        EmptyStateView(
                            systemImage: "clock",
                            title: "No activity",
                            message: "Expenses, split bills and settlements will be listed here."
                        )
                        .card()
                    }
                    ForEach(days, id: \.title) { day in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(day.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.secondaryText)
                            VStack(spacing: 0) {
                                ForEach(Array(day.items.enumerated()), id: \.element.id) { index, item in
                                    if index > 0 { Divider().padding(.leading, 62) }
                                    ActivityRow(item: item)
                                }
                            }
                            .card(padding: 12)
                        }
                    }
                }
                .padding(Theme.spacing)
            }
            .screenBackground()
            .navigationTitle("Activity")
            .refreshable { await model.load() }
        }
    }

    private var filtered: [ActivityItem] {
        model.activity.filter { item in
            switch filter {
            case .all: true
            case .personal: item.kind == .personal
            case .groups: item.kind == .groupExpense
            case .settlements: item.kind == .settlement
            }
        }
    }

    private var days: [(title: String, items: [ActivityItem])] {
        var result: [(title: String, items: [ActivityItem])] = []
        for item in filtered {
            let title = DayFormatter.string(from: item.date)
            if let last = result.indices.last, result[last].title == title {
                result[last].items.append(item)
            } else {
                result.append((title, [item]))
            }
        }
        return result
    }
}

/// One line of activity with an icon, a title, where it belongs and the amount.
struct ActivityRow: View {
    let item: ActivityItem

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemName: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            AmountText(amount: item.amount, size: 15, color: item.kind == .settlement ? Theme.positive : .primary)
        }
        .padding(.vertical, 8)
    }

    private var symbol: String {
        switch item.kind {
        case .personal:
            // A category's own icon, or a cart for the budget itself.
            CategoryIcon.symbol(for: item.subtitle).replacingOccurrences(of: "tag.fill", with: "cart.fill")
        case .groupExpense: "person.2.fill"
        case .settlement: "checkmark.seal.fill"
        }
    }

    private var tint: Color {
        switch item.kind {
        case .personal: Theme.accent
        case .groupExpense: .blue
        case .settlement: Theme.positive
        }
    }
}
