# Barabri architecture (final, Milestone 3)

This describes the code on `main` after the Milestone 3 merges. File paths are relative to the repository root.

## 1. Layers

```
SwiftUI presentation   Sources/BarabriApp
                       RootView (4 tabs) · HomeView · GroupsView · BudgetView · ActivityView · sheets
                       AppModel (@MainActor, ObservableObject) · AppEnvironment (composition root)
        │ depends on
Application services   ExpenseService · GroupExpenseRecorder · SettlementService ·
                       BudgetService · GroupService · DashboardFacade
        │ depend on
Domain                 Money · ParticipantID · Expense · SplitStrategy (+3) · SplitStrategyCreator (+3) ·
                       BalanceEngine · ExpenseGroup / Budget / PersonalExpense / SharedExpenseRecord / Settlement ·
                       ExpenseRequest · SettlementRequest · BarabriError
        │ abstractions
Repository protocols   ExpenseRepository · SettlementRepository · BudgetRepository · GroupRepository
                       AtomicGroupExpenseRepository · AtomicSettlementRepository · AtomicGroupRepository
        │ implemented by
Persistence            JSON*Repository adapters → one JSONFileStore actor → StoreWriter → one JSON file
```

- `BarabriCore` imports only `Foundation` and `os`. No core type knows about SwiftUI or a concrete repository.
- `AppEnvironment.make(fileURL:writer:)` is the only place that creates the store, the repositories and the services. Everything else receives its dependencies through initialisers.
- The app target is built two ways: `swift run BarabriApp` (SwiftPM, Mac) and `App/Barabri.xcodeproj` (iPhone and Mac app), from the same source folder.

## 2. Modules and owners

| Module | Owner | Types | Tests |
|---|---|---|---|
| Expense and split engine | Sawaiz | `SplitStrategy` + 3 strategies, `SplitStrategyCreator` + 3 creators, `ExpenseService`, `ExpenseRequest`, `ExpenseRecordBuilder`, `GroupExpenseRecorder` | `ExpenseSplittingTests`, `SplitValidationTests`, `PercentageSplitGapTests`, `SplitStrategyCreatorTests`, `ExpenseServiceTests`, `ExpenseShareValidationTests`, `GroupExpenseRecorderTests` |
| Balance engine | Sawaiz | `BalanceEngine`, `Expense`, `BalanceResult`, `Obligation` | `BalanceEngineTests`, `BalanceEngineNetBalanceTests`, `BalanceEngineGapTests` |
| Settlements | Sawaiz | `SettlementService`, `SettlementRequest`, `SettlementMethod` | `SettlementServiceTests`, `SettlementConcurrencyTests` |
| Persistence | Sawaiz | `JSONFileStore`, `StoreWriter`, `AtomicFileWriter`, `JSON*Repository` | `MoneyTests`, `JSONFileStoreTests`, `JSONRepositoriesTests`, `StoreWriteFailureTests`, `ConcurrencyTests` |
| Personal budgeting | Mehreen | `BudgetService`, `BudgetSummary` | `BudgetServiceTests`, `BudgetCategoryTests` |
| Group management | Mehreen | `GroupService` | `GroupServiceTests`, `GroupServiceConcurrencyTests`, `GroupMemberIDTrimTests` |
| Dashboard | Mehreen | `DashboardFacade`, `DashboardSummary` | `DashboardFacadeTests`, `DashboardCashChangeTests`, `DashboardBudgetReadTests`, `DashboardPerformanceTests` |
| SwiftUI app | Sawaiz | `AppModel`, `AppEnvironment`, `SplitInput`, `AmountParser`, `RupeeFormatter`, views | `BarabriAppTests` (74 tests) |

## 3. Main flows

**Split a bill.** The sheet builds a `SplitInput` (mode, participants and per-person values). `AppModel.addGroupExpense` turns it into an `ExpenseRequest` and calls `GroupExpenseRecorder.record(_:personalShareFor:budgetID:)`:

1. `ExpenseRecordBuilder` validates the request in a fixed order (title → amount → participants → duplicates → group → membership → payer → split).
2. It gets the allocations from `request.split.creator` (Factory Method → Strategy).
3. It builds an `Expense`, which checks that no share is negative and that the shares add up to the total.
4. `AtomicGroupExpenseRepository.save(_:personalShare:)` writes the shared expense and the user's linked `PersonalExpense` (`sharedExpenseID` set) in **one** store update. Either both are saved or neither is.

**Settle up.** `SettlementService.recordSettlement(_ request:)` validates the request and calls `AtomicSettlementRepository.save(inGroup:deciding:)`. Inside one store update, the repository passes the group's ledger to a check that recomputes the outstanding debt with `BalanceEngine` and saves the settlement only if it fits.

**Dashboard.** `DashboardFacade.loadSummary()` starts four reads with `async let` (budget summary, personal expenses, shared expenses, settlements) and returns `DashboardSummary`:

| Figure | How it is computed |
|---|---|
| budget remaining | budget limit minus personal spending |
| personal spending | from the budget summary |
| receivables, payables | per group, from `BalanceEngine` |
| cash change | group cash flow minus personal expenses that are not linked shares |

Worked example: Ali pays 3,000, split equally three ways → cash change −3,000, spending 1,000, remaining 49,000, receivables 2,000.

## 4. Design patterns

| Pattern | Where | Why |
|---|---|---|
| **Strategy** (behavioural) | `SplitStrategy` with `EqualSplitStrategy`, `ExactAmountSplitStrategy` and `PercentageSplitStrategy` (`ExpenseSplitting.swift`) | Three interchangeable allocation algorithms with one contract: shares add up to the total exactly, and the rounding remainder goes to the first participant. A new split type does not change existing code. |
| **Factory Method** (creational) | `SplitStrategyCreator.makeStrategy()` with `EqualSplitCreator`, `ExactAmountSplitCreator` and `PercentageSplitCreator` (`SplitStrategyCreator.swift`); `SplitType.creator` picks the creator | The expense workflow asks a creator for a strategy and never names a concrete class. |
| **Facade** (structural) | `DashboardFacade` (`Dashboard/DashboardFacade.swift`) | The UI gets one call, `loadSummary()`, instead of coordinating budgets, two repositories and `BalanceEngine`. |

Not claimed as patterns:
- Singleton: rejected, because the store is injected.
- Repository, dependency injection and layering: these are architectural techniques, not GoF patterns.
- `AppModel` is a view model, not a hand-written Observer.

## 5. SOLID

- **Single responsibility.** Each of these is a separate type:
  - splitting;
  - strategy creation;
  - request validation (`ExpenseRecordBuilder`);
  - recording a shared expense (`ExpenseService`);
  - recording it together with the user's share (`GroupExpenseRecorder`);
  - balance arithmetic (`BalanceEngine`);
  - settlements, budgets and groups (one service each);
  - storage (`JSONFileStore`);
  - the disk write (`StoreWriter`).
- **Open/closed.** A new split type is a new strategy plus a new creator. `ExpenseService` and the existing strategies stay unchanged.
- **Liskov substitution.** All three strategies follow the same contract. `SplitValidationTests` runs the same invalid inputs against each of them.
- **Interface segregation.** The repository protocols are small. The atomic variants extend them only for the services that need an atomic check-then-write.
- **Dependency inversion.** Services depend on protocols. Tests use in-memory stores and a failing `StoreWriter`; only `AppEnvironment` names concrete types.

## 6. Concurrency and robustness

- **One isolation point.** All persistent state is one `StoreDocument` inside the `JSONFileStore` actor. Repositories and services are stateless `Sendable` structs, and the package builds in Swift 6 language mode with no warnings.
- **Atomic check-then-write.** `JSONFileStore.update` runs read → change → write → cache inside one actor call with no `await` inside, so no other task can interleave. Every operation that checks something before writing does the check inside that closure:

  | Operation | Repository method |
  |---|---|
  | Settlement debt check | `AtomicSettlementRepository.save(inGroup:deciding:)` |
  | Member duplicate check | `AtomicGroupRepository.update` |
  | Expense plus personal share | `AtomicGroupExpenseRepository.save(_:personalShare:)` |

- **No deadlocks by construction.** There is one actor, no locks and no nested actor calls inside `update`.
- **Failure handling.** `update` changes a copy. The copy is written through `StoreWriter`, and the cache is replaced only after the write succeeds. A failed write throws `BarabriError.persistenceFailure`, and memory and disk keep the previous document.

| Failure scenario (tested) | Test | Result |
|---|---|---|
| Disk write fails (injected `StoreWriter`) | `StoreWriteFailureTests`: 5 tests | `persistenceFailure`; previous document kept; next write succeeds |
| Write fails while saving a group expense and its share | `GroupExpenseRecorderTests.testFailedWriteSavesNeitherRecordOnDisk`, `AppModelGroupExpenseTests.testFailedWriteSavesNeitherExpenseNorShareAndRetrySucceeds` | Neither record is saved; the app shows the error and a retry succeeds |
| 50 simultaneous full settlements of one debt | `SettlementConcurrencyTests`: 4 tests | Exactly one succeeds; the rest get `settlementExceedsObligation` |
| Simultaneous `addMember`, with the same id and with different ids | `GroupServiceConcurrencyTests`: 2 tests | Each id is added exactly once, and no member is lost |
| 100 concurrent writers and readers | `ConcurrencyTests`: 4 tests | No lost or partial records |

CI runs the concurrency tests 20 extra times on every push.

## 7. Refactoring in Milestone 3 (code smells removed)

Every refactoring kept the public behaviour. Existing tests were not edited (except where noted), and the full suite passed before and after.

| # | Smell | Before | After | Commit |
|---|---|---|---|---|
| 1 | Long parameter list | `addExpense(groupID:title:total:payer:participants:split:recordedAt:)`: 7 parameters; `recordSettlement(groupID:from:to:amount:method:recordedAt:)`: 6 | `addExpense(_ request: ExpenseRequest)`, `recordSettlement(_ request: SettlementRequest)`: 1 each. The old methods remain as deprecated one-line forwarders | `bb4bf1a`, `b27a8b7` |
| 2 | Long method | `BalanceEngine.calculate(for:expenses:settlements:)`: 46 lines computing four things | 26 lines calling `totalPaid`, `settlementFlows`, `personalShare` and `positions`; the model types moved to `Balances/BalanceModels.swift` | `9bf9735`, `3e261c1` |
| 3 | Duplicated code | `ExpenseService` and `SettlementService` each looked up the group and built a member-id set by hand | `GroupRepository.requireGroup(id:)` and `ExpenseGroup.requireMembers(_:)` in `Domain/GroupMembership.swift` | `881e824` |
| 4 | Divergent change / hidden duplication | Validation lived inside `ExpenseService` and would have been copied for the atomic recorder | `ExpenseRecordBuilder` shared by `ExpenseService` and `GroupExpenseRecorder` | `b53950e` |
| 5 | Misleading name | `DashboardViewModel` had become the whole app's model | Renamed `AppModel` (rename only, tests renamed with it) | `1967a85` |

## 8. Deviations from earlier milestones (justified)

| Earlier design | Final | Reason |
|---|---|---|
| M2 app: one dashboard screen with plain forms | Four tabs, card UI, editing of groups, members and categories, all three split modes in the app | The M2 screen could not create groups or use exact/percentage splits, so FR-03 and FR-06/FR-07 were reachable only from tests. Architecture, services and patterns are unchanged; the M2 app tests still pass (renamed with the model). |
| The user's share saved by a second call (`BudgetService.recordPersonalShare`) | `GroupExpenseRecorder` saves the expense and the share in one write, linked by `PersonalExpense.sharedExpenseID` | Two writes could leave an expense without the share (found by failure injection). |
| `cashChange` covered group money only | It also subtracts personal expenses that are not linked shares | Raised as a known weakness in the M2 hand-over; the link makes double counting impossible. |
| Settlement and member checks done in a separate store call | Done inside one store update | Race found in M2 (Fagan finding FI-01) and fixed test-first. |
| SwiftPM executable only | Plus an Xcode project for iPhone and Mac, built in CI | Needed to run on iOS 16 as planned (risk R-08). |
