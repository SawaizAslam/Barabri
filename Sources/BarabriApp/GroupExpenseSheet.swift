import SwiftUI
import BarabriCore

// MARK: - Group expense

struct GroupExpenseSheet: View {
    @ObservedObject var model: AppModel
    @State private var groupID: UUID?
    @State private var title = ""
    @State private var amount = ""
    @State private var payer: ParticipantID
    @State private var split: SplitInput
    @FocusState private var focusedMember: ParticipantID?

    init(model: AppModel, initialGroupID: UUID?) {
        self.model = model
        let group = model.groups.first(where: { $0.id == initialGroupID }) ?? model.groups.first
        _groupID = State(initialValue: group?.id)
        _payer = State(initialValue: model.environment.user)
        _split = State(initialValue: SplitInput(participants: group?.group.members.map(\.id) ?? []))
    }

    private var group: ExpenseGroup? {
        model.groups.first(where: { $0.id == groupID })?.group
    }

    var body: some View {
        SheetScaffold(
            title: "Split a bill",
            saveTitle: "Save",
            canSave: group != nil && !title.trimmingCharacters(in: .whitespaces).isEmpty
                && !amount.isEmpty && !split.participants.isEmpty,
            model: model,
            save: {
                guard let groupID else { return false }
                return await model.addGroupExpense(
                    groupID: groupID,
                    title: title,
                    amountText: amount,
                    payer: payer,
                    split: split
                )
            },
            scrollTarget: focusedMember.map(AnyHashable.init),
            content: { formContent }
        )
    }

    @ViewBuilder
    private var formContent: some View {
        if model.groups.isEmpty {
            Section {
                Text("Create a group first on the Groups tab.")
                    .foregroundStyle(Theme.secondaryText)
            }
        } else {
            Section("Amount") { AmountField(text: $amount) }
            Section("Details") {
                TextField("What was it for? e.g. Dinner", text: $title)
                if model.groups.count > 1 {
                    Picker("Group", selection: $groupID) {
                        ForEach(model.groups) { Text($0.group.name).tag(UUID?.some($0.id)) }
                    }
                    .onChange(of: groupID) { _ in resetForGroup() }
                }
                if let group {
                    Picker("Paid by", selection: $payer) {
                        ForEach(group.members, id: \.id) { member in
                            Text(model.displayName(of: member.id, in: group)).tag(member.id)
                        }
                    }
                }
            }
            if let group {
                Section {
                    Picker("Split", selection: $split.mode) {
                        Text("Equally").tag(SplitInput.Mode.equal)
                        Text("Amounts").tag(SplitInput.Mode.exact)
                        Text("Percent").tag(SplitInput.Mode.percentage)
                    }
                    .pickerStyle(.segmented)
                    ForEach(group.members, id: \.id) { member in
                        participantRow(member, in: group)
                    }
                } header: {
                    Text("Split between")
                } footer: {
                    Text(splitFooter)
                }
            }
        }
    }

    private func participantRow(_ member: Member, in group: ExpenseGroup) -> some View {
        let isIn = split.participants.contains(member.id)
        return HStack(spacing: 12) {
            Button {
                toggle(member.id)
            } label: {
                Image(systemName: isIn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isIn ? Theme.accent : Theme.secondaryText)
            }
            .buttonStyle(.plain)
            Avatar(name: model.displayName(of: member.id, in: group), size: 30)
            Text(model.displayName(of: member.id, in: group))
            Spacer()
            if isIn {
                switch split.mode {
                case .equal:
                    Text(equalShareText)
                        .foregroundStyle(Theme.secondaryText)
                        .monospacedDigit()
                case .exact, .percentage:
                    TextField(split.mode == .exact ? "Rs." : "%", text: valueBinding(for: member.id))
                        .multilineTextAlignment(.trailing)
                        .amountKeyboard()
                        .focused($focusedMember, equals: member.id)
                        .frame(maxWidth: 90)
                }
            }
        }
        .id(AnyHashable(member.id))
    }

    private func toggle(_ id: ParticipantID) {
        if let index = split.participants.firstIndex(of: id) {
            split.participants.remove(at: index)
        } else if let group {
            // Keep the group's member order.
            let order = group.members.map(\.id)
            split.participants = order.filter { split.participants.contains($0) || $0 == id }
        }
    }

    private func valueBinding(for id: ParticipantID) -> Binding<String> {
        Binding(get: { split.values[id] ?? "" }, set: { split.values[id] = $0 })
    }

    private func resetForGroup() {
        let members = group?.members.map(\.id) ?? []
        split = SplitInput(participants: members)
        payer = members.contains(model.environment.user) ? model.environment.user : (members.first ?? payer)
    }

    private var parsedAmount: Decimal? { try? AmountParser.parse(amount) }

    private var equalShareText: String {
        guard let total = parsedAmount, !split.participants.isEmpty else { return "—" }
        return RupeeFormatter.string(from: total / Decimal(split.participants.count))
    }

    private var splitFooter: String {
        switch split.mode {
        case .equal:
            return "Everyone ticked pays the same share."
        case .exact:
            let entered = split.participants.compactMap { try? AmountParser.parse(split.values[$0] ?? "") }
                .reduce(Decimal(0), +)
            let total = parsedAmount ?? 0
            let enteredText = RupeeFormatter.string(from: entered)
            return "Entered \(enteredText) of \(RupeeFormatter.string(from: total)). Amounts must add up to the total."
        case .percentage:
            let entered = split.participants.compactMap { try? AmountParser.parse(split.values[$0] ?? "") }
                .reduce(Decimal(0), +)
            return "Entered \(NSDecimalNumber(decimal: entered).stringValue)% of 100%. Percentages must add up to 100."
        }
    }
}
