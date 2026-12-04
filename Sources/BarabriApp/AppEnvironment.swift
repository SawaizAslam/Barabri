import Foundation
import BarabriCore

/// Composition root: the one place that creates the store, the repositories and the services.
/// Everything else receives its dependencies through initialisers.
struct AppEnvironment: Sendable {
    /// The person using the app. Their id is `ParticipantID("ali")` and their display name is `userName`.
    let user: ParticipantID
    let userName: String
    let budgetID: UUID
    /// The seeded first group, kept for compatibility. Screens should use the groups in `AppModel.groups`.
    let group: ExpenseGroup
    let budgetService: BudgetService
    let groupService: GroupService
    let expenseService: ExpenseService
    let settlementService: SettlementService
    let recorder: GroupExpenseRecorder
    let facade: DashboardFacade
    let budgetRepository: any BudgetRepository
    let expenseRepository: any ExpenseRepository
    let settlementRepository: any SettlementRepository

    /// Builds all repositories and services over one `JSONFileStore`.
    /// Seeds a "Monthly budget" (limit 50000) and a "Flatmates" group (Ali, Ahmed, Sara) when the store has none.
    /// Otherwise reuses the first existing budget and group.
    /// - Parameter writer: Performs the disk writes. Defaults to the atomic file writer.
    static func make(fileURL: URL?, writer: any StoreWriter = AtomicFileWriter()) async throws -> AppEnvironment {
        let store = JSONFileStore(fileURL: fileURL, writer: writer)
        let budgetRepository = JSONBudgetRepository(store: store)
        let groupRepository = JSONGroupRepository(store: store)
        let expenseRepository = JSONExpenseRepository(store: store)
        let settlementRepository = JSONSettlementRepository(store: store)

        let budgetService = BudgetService(repository: budgetRepository)
        let groupService = GroupService(repository: groupRepository)
        let expenseService = ExpenseService(expenses: expenseRepository, groups: groupRepository)
        let settlementService = SettlementService(
            settlements: settlementRepository,
            expenses: expenseRepository,
            groups: groupRepository
        )
        let recorder = GroupExpenseRecorder(expenses: expenseRepository, groups: groupRepository)

        let budget = try await defaultBudget(repository: budgetRepository, service: budgetService)
        let group = try await defaultGroup(service: groupService)

        let user = ParticipantID("ali")
        let facade = DashboardFacade(
            user: user,
            budgetID: budget.id,
            budgetService: budgetService,
            expenses: expenseRepository,
            settlements: settlementRepository
        )

        return AppEnvironment(
            user: user,
            userName: "Ali",
            budgetID: budget.id,
            group: group,
            budgetService: budgetService,
            groupService: groupService,
            expenseService: expenseService,
            settlementService: settlementService,
            recorder: recorder,
            facade: facade,
            budgetRepository: budgetRepository,
            expenseRepository: expenseRepository,
            settlementRepository: settlementRepository
        )
    }

    /// The first stored budget, or a new "Monthly budget" (limit 50000) when there is none.
    private static func defaultBudget(
        repository: JSONBudgetRepository,
        service: BudgetService
    ) async throws -> Budget {
        if let existing = try await repository.budgets().first {
            return existing
        }
        return try await service.createBudget(name: "Monthly budget", limit: 50000)
    }

    /// The first stored group, or a new "Flatmates" group with Ali, Ahmed and Sara when there is none.
    private static func defaultGroup(service: GroupService) async throws -> ExpenseGroup {
        if let existing = try await service.groups().first {
            return existing
        }
        var created = try await service.createGroup(name: "Flatmates")
        let members: [(id: String, name: String)] = [("ali", "Ali"), ("ahmed", "Ahmed"), ("sara", "Sara")]
        for member in members {
            created = try await service.addMember(
                toGroup: created.id,
                id: ParticipantID(member.id),
                name: member.name
            )
        }
        return created
    }
}

extension AppEnvironment {
    /// Builds an environment around services the caller already has. The group, recorder and
    /// repository parts that the caller does not supply are wired over a new in-memory store, so
    /// they do not see the caller's data. Use `make(fileURL:writer:)` for a working app.
    init(
        user: ParticipantID,
        budgetID: UUID,
        group: ExpenseGroup,
        budgetService: BudgetService,
        expenseService: ExpenseService,
        settlementService: SettlementService,
        facade: DashboardFacade
    ) {
        let store = JSONFileStore(fileURL: nil)
        let groupRepository = JSONGroupRepository(store: store)
        let expenseRepository = JSONExpenseRepository(store: store)
        self.init(
            user: user,
            userName: "Ali",
            budgetID: budgetID,
            group: group,
            budgetService: budgetService,
            groupService: GroupService(repository: groupRepository),
            expenseService: expenseService,
            settlementService: settlementService,
            recorder: GroupExpenseRecorder(expenses: expenseRepository, groups: groupRepository),
            facade: facade,
            budgetRepository: JSONBudgetRepository(store: store),
            expenseRepository: expenseRepository,
            settlementRepository: JSONSettlementRepository(store: store)
        )
    }
}
