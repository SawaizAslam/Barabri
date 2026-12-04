# Barabri

Barabri is a native Swift app for personal budgeting and splitting group expenses in Pakistani rupees (PKR). It keeps a monthly budget with categories, splits bills between flatmates or friends (equally, by exact amounts or by percentages), works out who owes whom, and records settlements by cash, bank transfer, Easypaisa or JazzCash.

SE423 × SE431 joint project, GIKI, team Ctrl+Alt+Elite: Sawaiz (2023505) and Mehreen (2023312).

## What is in the repository

| Part | Where | What it is |
|---|---|---|
| `BarabriCore` | `Sources/BarabriCore` | The business logic as a Swift package library: budgets, groups, shared expenses, splits, balances, settlements, the dashboard facade and JSON persistence. No UI code. |
| `BarabriApp` | `Sources/BarabriApp` | The SwiftUI app: four tabs (Home, Groups, Budget, Activity), entry sheets and the `AppModel` view model. |
| Xcode project | `App/Barabri.xcodeproj` | Builds the same `BarabriApp` sources as a real iPhone / Mac app (iOS 16, macOS 13). |
| Tests | `Tests/BarabriCoreTests`, `Tests/BarabriAppTests` | 312 XCTest tests (238 core, 74 app) once all M3 pull requests are merged. |
| Docs | `docs/architecture.md`, `docs/storage-schema.md` | Architecture, patterns, concurrency and the file format. |

## Requirements

- macOS 13 or later with Xcode 16 or later (Swift 6 toolchain; the package uses `swift-tools-version: 6.0` and Swift 6 language mode).
- For the iPhone app: an iOS 16+ simulator or device.
- SwiftLint, only to run the lint step locally (`brew install swiftlint`).

## Build and run

```bash
git clone https://github.com/SawaizAslam/Barabri.git
cd Barabri
swift build
```

Run the app on the Mac from the command line:

```bash
swift run BarabriApp
```

Run it on iPhone: open `App/Barabri.xcodeproj` in Xcode, choose the **Barabri** scheme and an iPhone simulator, then press Run. The Xcode canvas previews in `App/Previews.swift` show the app with sample data.

On first launch the app creates a "Monthly budget" of Rs. 50,000 and a "Flatmates" group (Ali, Ahmed, Sara); the user is Ali. Data is saved to `~/Library/Application Support/Barabri/barabri.json` (inside the app container on iPhone). Delete that file to start again.

## Using the app

- **Home:** money left in the budget, spending, cash change, what others owe you and what you owe, quick actions and recent activity.
- **Groups:** create a group, add or remove members, see each person's balance, split a bill, settle up.
- **Budget:** add categories with limits, see spending per category, add a personal expense.
- **Activity:** every expense and settlement, newest first, grouped by day, with filters.

Worked example: in Flatmates, Ali pays Rs. 3,000 for dinner split equally. Home then shows cash change −3,000, spent 1,000 (Ali's own share), 49,000 left and Rs. 2,000 owed to Ali; Ahmed and Sara each owe 1,000.

## Tests, coverage and lint

```bash
swift test
```

```bash
swift test --enable-code-coverage
./scripts/coverage-report.sh
```

`scripts/coverage-report.sh` reads the profile from the previous command, prints an `llvm-cov` report and writes `coverage/coverage-report.txt` and `coverage/coverage.lcov`. It needs `xcrun llvm-cov` (comes with Xcode).

```bash
swiftlint lint
```

The configuration is `.swiftlint.yml` (checks `Sources` and `Tests`).

## Continuous integration

`.github/workflows/ci.yml` runs on every push and pull request (`macos-latest`):

| Job | What it does |
|---|---|
| `test` | `swift test --enable-code-coverage`, coverage report into the job summary and the `coverage-report` artifact, then the concurrency tests 20 more times |
| `lint` | SwiftLint with GitHub annotations; `swiftlint-report` artifact |
| `app-build` | Builds the Xcode project for the iOS Simulator and for macOS (two matrix jobs) without code signing |

`main` is protected: changes arrive through pull requests, and `test` and `lint` must pass.

## Architecture in brief

```
SwiftUI app (BarabriApp)     Views → AppModel (@MainActor) → AppEnvironment (composition root)
Application services         ExpenseService · GroupExpenseRecorder · SettlementService · BudgetService · GroupService · DashboardFacade
Domain                       Money · Expense · SplitStrategy (+3) · SplitStrategyCreator (+3) · BalanceEngine · models · BarabriError
Repository protocols         Expense / Settlement / Budget / Group repositories (+ atomic variants)
Persistence                  JSON*Repository → one JSONFileStore actor → StoreWriter → one JSON file (schema v1)
```

Design patterns: **Strategy** (split algorithms), **Factory Method** (`SplitStrategyCreator` and its three creators) and **Facade** (`DashboardFacade`). Thread safety comes from one `JSONFileStore` actor: every check-then-write runs inside one actor call, so concurrent calls cannot interleave. Details, SOLID notes and the M3 refactorings are in [docs/architecture.md](docs/architecture.md).

## Branches and contributions

- `main` holds reviewed, building code. Work happens on task branches (`feature/*`, `fix/*`, `refactor/*`, `test/*`, `docs/*`, `mehreen/*`) and is merged through pull requests with merge commits (no squash), so the red → green test-first commits stay visible.
- The author does not approve their own pull request.
- Tag `m2-baseline` marks the Milestone 2 build.

| Member | Owns |
|---|---|
| Mehreen | Personal budgeting (`BudgetService`), group management (`GroupService`), dashboard (`DashboardFacade`) |
| Sawaiz | Expense and split engine, balance engine, settlements, persistence, SwiftUI app, CI |

Both members review, test and can explain the whole system. AI assistance is recorded in the team's AI usage log, submitted with each milestone.
