import SwiftUI
import BarabriCore

// Every sheet keeps what was typed when saving fails, shows the error inside the sheet,
// and closes only after a successful save.

/// Shared chrome: navigation bar with Cancel / Save, error banner, saving state.
struct SheetScaffold<Content: View>: View {
    let title: String
    let saveTitle: String
    let canSave: Bool
    @ObservedObject var model: AppModel
    let save: () async -> Bool
    /// Row to bring into view above the keyboard when it changes (e.g. the focused split field).
    var scrollTarget: AnyHashable?
    @ViewBuilder let content: () -> Content

    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    if let message = model.errorMessage {
                        Section {
                            Label(message, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.negative)
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    content()
                }
                .onChange(of: scrollTarget) { target in
                    guard let target else { return }
                    Task {
                        // Wait for the keyboard to finish sliding in, then lift the row above it.
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        withAnimation { proxy.scrollTo(target, anchor: .center) }
                    }
                }
            }
            .dismissKeyboardOnScroll()
            .keyboardDoneButton()
            .navigationTitle(title)
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        model.clearError()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button(saveTitle) {
                            Task {
                                isSaving = true
                                let saved = await save()
                                isSaving = false
                                if saved { dismiss() }
                            }
                        }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                    }
                }
            }
        }
        .onAppear { model.clearError() }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }
}

/// A large, centred amount field.
struct AmountField: View {
    @Binding var text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("Rs.")
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
            TextField("0", text: $text)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .amountKeyboard()
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Personal expense

struct PersonalExpenseSheet: View {
    @ObservedObject var model: AppModel
    @State private var title = ""
    @State private var amount = ""
    @State private var categoryID: UUID?

    var body: some View {
        SheetScaffold(
            title: "Personal expense",
            saveTitle: "Save",
            canSave: !title.trimmingCharacters(in: .whitespaces).isEmpty && !amount.isEmpty,
            model: model,
            save: { await model.addPersonalExpense(title: title, amountText: amount, categoryID: categoryID) },
            content: {
                Section("Amount") { AmountField(text: $amount) }
                Section("Details") {
                    TextField("What was it for? e.g. Groceries", text: $title)
                    if let categories = model.budget?.categories, !categories.isEmpty {
                        Picker("Category", selection: $categoryID) {
                            Text("None").tag(UUID?.none)
                            ForEach(categories) { category in
                                Label(category.name, systemImage: CategoryIcon.symbol(for: category.name))
                                    .tag(UUID?.some(category.id))
                            }
                        }
                    }
                }
            }
        )
    }
}

// MARK: - Settle up

struct SettleUpSheet: View {
    @ObservedObject var model: AppModel
    let groupID: UUID
    @State private var from: ParticipantID
    @State private var to: ParticipantID
    @State private var amount: String
    @State private var method: SettlementMethod = .cash

    init(
        model: AppModel,
        groupID: UUID,
        suggestedFrom: ParticipantID?,
        suggestedTo: ParticipantID?,
        suggestedAmount: Decimal?
    ) {
        self.model = model
        self.groupID = groupID
        let overview = model.groups.first(where: { $0.id == groupID })
        // With no suggestion, start from the first debt that involves the user, if any.
        let firstDebt = overview?.obligations.first {
            $0.debtor == model.environment.user || $0.creditor == model.environment.user
        } ?? overview?.obligations.first
        let members = overview?.group.members.map(\.id) ?? []
        let fallbackFrom = members.first ?? model.environment.user
        let fallbackTo = members.dropFirst().first ?? fallbackFrom
        _from = State(initialValue: suggestedFrom ?? firstDebt?.debtor ?? fallbackFrom)
        _to = State(initialValue: suggestedTo ?? firstDebt?.creditor ?? fallbackTo)
        let suggested = suggestedAmount ?? (suggestedFrom == nil ? firstDebt?.amount : nil)
        _amount = State(initialValue: suggested.map { NSDecimalNumber(decimal: $0).stringValue } ?? "")
    }

    private var overview: GroupOverview? { model.groups.first(where: { $0.id == groupID }) }

    var body: some View {
        SheetScaffold(
            title: "Settle up",
            saveTitle: "Record",
            canSave: from != to && !amount.isEmpty,
            model: model,
            save: {
                await model.recordSettlement(groupID: groupID, from: from, to: to, amountText: amount, method: method)
            },
            content: {
                if let group = overview?.group {
                    Section {
                        Picker("Who paid", selection: $from) {
                            ForEach(group.members, id: \.id) { member in
                                Text(model.displayName(of: member.id, in: group)).tag(member.id)
                            }
                        }
                        Picker("Paid to", selection: $to) {
                            ForEach(group.members, id: \.id) { member in
                                Text(model.displayName(of: member.id, in: group)).tag(member.id)
                            }
                        }
                    } header: {
                        Text(group.name)
                    } footer: {
                        Text(owedHint(in: group))
                    }
                    Section("Amount") { AmountField(text: $amount) }
                    Section("Paid with") {
                        Picker("Method", selection: $method) {
                            ForEach(SettlementMethod.allCases, id: \.self) { method in
                                Text(method.displayName).tag(method)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    Section {
                        Text("Barabri only records the payment. No money is moved.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        )
    }

    private func owedHint(in group: ExpenseGroup) -> String {
        let owed = overview?.obligations.first { $0.debtor == from && $0.creditor == to }?.amount ?? 0
        let debtor = model.displayName(of: from, in: group)
        let creditor = model.displayName(of: to, in: group)
        if owed == 0 { return "\(debtor) does not owe \(creditor) anything right now." }
        let verb = from == model.environment.user ? "owe" : "owes"
        return "\(debtor) currently \(verb) \(creditor) \(RupeeFormatter.string(from: owed))."
    }
}

// MARK: - Groups, members, categories

struct NewGroupSheet: View {
    @ObservedObject var model: AppModel
    @State private var name = ""

    var body: some View {
        SheetScaffold(
            title: "New group",
            saveTitle: "Create",
            canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty,
            model: model,
            save: { await model.createGroup(name: name) },
            content: {
                Section {
                    TextField("Group name, e.g. Naran trip", text: $name)
                } footer: {
                    Text("You are added automatically. Add the others from the group's page.")
                }
            }
        )
    }
}

struct AddMemberSheet: View {
    @ObservedObject var model: AppModel
    let groupID: UUID
    @State private var name = ""

    var body: some View {
        SheetScaffold(
            title: "Add member",
            saveTitle: "Add",
            canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty,
            model: model,
            save: { await model.addMember(groupID: groupID, name: name) },
            content: {
                Section {
                    HStack(spacing: 12) {
                        Avatar(name: name.isEmpty ? "?" : name)
                        TextField("Name", text: $name)
                    }
                }
            }
        )
    }
}

struct AddCategorySheet: View {
    @ObservedObject var model: AppModel
    @State private var name = ""
    @State private var limit = ""

    var body: some View {
        SheetScaffold(
            title: "New category",
            saveTitle: "Add",
            canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty && !limit.isEmpty,
            model: model,
            save: { await model.addCategory(name: name, limitText: limit) },
            content: {
                Section {
                    HStack(spacing: 12) {
                        IconBadge(systemName: CategoryIcon.symbol(for: name), size: 32)
                        TextField("Name, e.g. Food", text: $name)
                    }
                }
                Section {
                    AmountField(text: $limit)
                } header: {
                    Text("Monthly limit")
                } footer: {
                    Text(remainingHint)
                }
            }
        )
    }

    private var remainingHint: String {
        guard let budget = model.budget else { return "" }
        let allocated = budget.categories.reduce(Decimal(0)) { $0 + $1.limit.amount }
        let left = budget.limit.amount - allocated
        let total = RupeeFormatter.string(from: budget.limit.amount)
        return "\(RupeeFormatter.string(from: left)) of your \(total) budget is not yet given to a category."
    }
}
