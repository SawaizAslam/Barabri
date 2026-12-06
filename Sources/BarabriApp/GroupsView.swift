import SwiftUI
import BarabriCore

/// Groups tab: every group with your net position, and a detail screen per group.
struct GroupsView: View {
    @ObservedObject var model: AppModel
    @Binding var sheet: ActiveSheet?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if model.groups.isEmpty {
                        EmptyStateView(
                            systemImage: "person.3",
                            title: "No groups yet",
                            message: "Create a group for your flat, a trip or the office lunch."
                        )
                        .card()
                    }
                    ForEach(model.groups) { overview in
                        NavigationLink(value: overview.id) {
                            GroupCard(model: model, overview: overview)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(Theme.spacing)
            }
            .screenBackground()
            .navigationTitle("Groups")
            .navigationDestination(for: UUID.self) { groupID in
                GroupDetailView(model: model, groupID: groupID, sheet: $sheet)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        sheet = .newGroup
                    } label: {
                        Label("New group", systemImage: "plus.circle.fill")
                    }
                }
            }
            .refreshable { await model.load() }
        }
    }
}

private struct GroupCard: View {
    @ObservedObject var model: AppModel
    let overview: GroupOverview

    var body: some View {
        HStack(spacing: 14) {
            IconBadge(systemName: "person.3.fill", size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(overview.group.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(memberLine)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            NetBadge(net: overview.net(for: model.environment.user))
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.secondaryText)
        }
        .card()
    }

    private var memberLine: String {
        let names = overview.group.members.map { model.displayName(of: $0.id, in: overview.group) }
        return "\(names.count) members · \(names.joined(separator: ", "))"
    }
}

/// "You are owed Rs. 2,000" in green, "You owe Rs. 500" in orange, or "Settled up".
struct NetBadge: View {
    let net: Decimal

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Theme.secondaryText)
            if net != 0 {
                AmountText(
                    amount: net.magnitude,
                    size: 15,
                    weight: .bold,
                    color: net > 0 ? Theme.positive : Theme.negative
                )
            }
        }
    }

    private var label: String {
        if net > 0 { return "you are owed" }
        if net < 0 { return "you owe" }
        return "settled up"
    }
}

/// One group: balances (who owes whom, with Settle buttons), members, and its expenses.
struct GroupDetailView: View {
    @ObservedObject var model: AppModel
    let groupID: UUID
    @Binding var sheet: ActiveSheet?
    @State private var memberToRemove: Member?

    var body: some View {
        Group {
            if let overview = model.groups.first(where: { $0.id == groupID }) {
                content(overview)
            } else {
                EmptyStateView(systemImage: "questionmark.folder", title: "Group not found", message: "")
            }
        }
        .screenBackground()
    }

    private func content(_ overview: GroupOverview) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing) {
                header(overview)
                balances(overview)
                members(overview)
                expenses(overview)
            }
            .padding(Theme.spacing)
        }
        .navigationTitle(overview.group.name)
        .inlineTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    sheet = .groupExpense(groupID: overview.id)
                } label: {
                    Label("Add expense", systemImage: "plus.circle.fill")
                }
            }
        }
        .confirmationDialog(
            "Remove \(memberToRemove?.name ?? "member")?",
            isPresented: Binding(get: { memberToRemove != nil }, set: { if !$0 { memberToRemove = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                if let member = memberToRemove {
                    Task { await model.removeMember(groupID: overview.id, id: member.id) }
                }
                memberToRemove = nil
            }
        }
    }

    private func header(_ overview: GroupOverview) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Total spent")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                AmountText(amount: overview.totalSpent, size: 26, weight: .bold, color: .white)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(netLabel(overview.net(for: model.environment.user)))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                AmountText(
                    amount: overview.net(for: model.environment.user).magnitude,
                    size: 20,
                    weight: .bold,
                    color: .white
                )
            }
        }
        .padding(18)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func netLabel(_ net: Decimal) -> String {
        if net > 0 { return "You are owed" }
        if net < 0 { return "You owe" }
        return "All settled"
    }

    private func balances(_ overview: GroupOverview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Balances")
            VStack(spacing: 0) {
                if overview.obligations.isEmpty {
                    EmptyStateView(
                        systemImage: "checkmark.seal.fill",
                        title: "Everyone is settled up",
                        message: "No one owes anyone in this group."
                    )
                } else {
                    ForEach(Array(overview.obligations.enumerated()), id: \.offset) { index, obligation in
                        if index > 0 { Divider().padding(.leading, 56) }
                        ObligationRow(model: model, group: overview.group, obligation: obligation) {
                            sheet = .settleUp(
                                groupID: overview.id,
                                from: obligation.debtor,
                                to: obligation.creditor,
                                amount: obligation.amount
                            )
                        }
                    }
                }
            }
            .card(padding: 12)
        }
    }

    private func members(_ overview: GroupOverview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Members", action: ("Add", { sheet = .addMember(groupID: overview.id) }))
            VStack(spacing: 0) {
                ForEach(Array(overview.group.members.enumerated()), id: \.element.id) { index, member in
                    if index > 0 { Divider().padding(.leading, 56) }
                    HStack(spacing: 12) {
                        Avatar(name: member.name)
                        Text(model.displayName(of: member.id, in: overview.group))
                            .font(.body.weight(.medium))
                        Spacer()
                        if member.id != model.environment.user {
                            Button {
                                memberToRemove = member
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(member.name)")
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
            .card(padding: 12)
        }
    }

    private func expenses(_ overview: GroupOverview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Expenses")
            VStack(spacing: 0) {
                if overview.expenses.isEmpty && overview.settlements.isEmpty {
                    EmptyStateView(
                        systemImage: "receipt",
                        title: "No expenses yet",
                        message: "Tap + to split the first bill."
                    )
                } else {
                    ForEach(Array(overview.expenses.enumerated()), id: \.element.id) { index, record in
                        if index > 0 { Divider().padding(.leading, 62) }
                        ExpenseRow(model: model, group: overview.group, record: record)
                    }
                    ForEach(overview.settlements) { settlement in
                        Divider().padding(.leading, 62)
                        SettlementRow(model: model, group: overview.group, settlement: settlement)
                    }
                }
            }
            .card(padding: 12)
        }
    }
}

private struct ObligationRow: View {
    @ObservedObject var model: AppModel
    let group: ExpenseGroup
    let obligation: Obligation
    let settle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Avatar(name: model.displayName(of: obligation.debtor, in: group))
            VStack(alignment: .leading, spacing: 2) {
                Text(sentence)
                    .font(.subheadline.weight(.medium))
                AmountText(amount: obligation.amount, size: 15, weight: .bold, color: tint)
            }
            Spacer()
            Button("Settle", action: settle)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.small)
        }
        .padding(.vertical, 8)
    }

    private var sentence: String {
        let debtor = model.displayName(of: obligation.debtor, in: group)
        let creditor = model.displayName(of: obligation.creditor, in: group)
        let verb = obligation.debtor == model.environment.user ? "owe" : "owes"
        return "\(debtor) \(verb) \(creditor)"
    }

    private var tint: Color {
        if obligation.creditor == model.environment.user { return Theme.positive }
        if obligation.debtor == model.environment.user { return Theme.negative }
        return .primary
    }
}

private struct ExpenseRow: View {
    @ObservedObject var model: AppModel
    let group: ExpenseGroup
    let record: SharedExpenseRecord

    private var day: String { DayFormatter.string(from: record.recordedAt) }

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemName: "receipt.fill")
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).font(.body.weight(.medium))
                Text("\(model.displayName(of: record.payer, in: group)) paid · \(day)")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                AmountText(amount: record.total.amount, size: 15)
                if let share = record.shares.first(where: { $0.participant == model.environment.user }) {
                    Text("your share \(RupeeFormatter.string(from: share.amount.amount))")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .padding(.vertical, 8)
    }
}

private struct SettlementRow: View {
    @ObservedObject var model: AppModel
    let group: ExpenseGroup
    let settlement: Settlement

    private func name(_ id: ParticipantID) -> String { model.displayName(of: id, in: group) }

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemName: "checkmark.seal.fill", tint: Theme.positive)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(name(settlement.from)) paid \(name(settlement.to))")
                    .font(.body.weight(.medium))
                Text("\(settlement.method.displayName) · \(DayFormatter.string(from: settlement.recordedAt))")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            AmountText(amount: settlement.amount.amount, size: 15, color: Theme.positive)
        }
        .padding(.vertical, 8)
    }
}
