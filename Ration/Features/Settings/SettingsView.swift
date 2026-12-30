import Combine
import SwiftUI

struct SettingsView: View {
    /// The sidebar's ideal width plus the 450 pt of detail pane the window
    /// had before the sidebar grew for the +2 pt type (660 − 210).
    static let minimumWindowWidth: CGFloat = 720

    @ObservedObject var model: AppModel
    @ObservedObject var launchAtLogin: LaunchAtLoginController
    /// Passed through to `GeneralDetailView` (which observes it) as an init
    /// parameter, like every other dependency here — no EnvironmentObject, so
    /// a missing injection is a compile error rather than a runtime crash.
    let appearance: AppearanceController
    @ObservedObject var history: UsageHistoryStore
    let onAddAccount: () -> Void
    let onOpenSignIn: (UUID) -> Void
    let onOpenSetupGuide: () -> Void
    /// A pane asked for from outside the window (the popover header's STALE
    /// click). nil — the SwiftUI scene, snapshots — opens on General.
    var selectionRequest: SettingsSelectionRequest? = nil
    /// The account banner's "Refresh now". nil refreshes through the model
    /// directly; `MenuBarController` passes its own refresh path.
    var onRefreshNow: (() -> Void)? = nil
    /// API spend's orgs, detail pane and budget alerts. nil — snapshots,
    /// tests — shows none of them.
    var apiSpend: APISpendModel? = nil
    /// Claude Code switching's pane.
    var claudeCode: ClaudeCodeModel? = nil
    /// Codex switching's pane.
    var codex: CodexModel? = nil
    /// Opens with the Add API Account sheet up (tests).
    var startsAddingAPIAccount = false

    @State private var selection: SettingsSelection?
    /// The serial of the last `selectionRequest` applied, so each request
    /// moves the selection exactly once.
    @State private var appliedRequestSerial = 0
    @State private var accountToRemove: AccountRecord?
    /// `AppSettings` is its own `ObservableObject`, which `model` never
    /// republishes — mirrored here so a switch flipped in General redraws the
    /// sidebar's IN USE pills and the account pane at once.
    @State private var features: FeatureSwitches = .allOn
    /// Mirrored like `features`: the account pane's per-provider sections.
    @State private var providerShow: ProviderShow = .allOn
    @State private var errorMessage: String?
    @State private var addingAPIAccount = false
    /// API orgs for Display › Rings, kept in step with every change (order
    /// included), since `apiSpend` itself is not observed here.
    @State private var apiOrgRecords: [APIOrgRecord] = []

    /// Computed from the non-paused subset only: a paused account can have
    /// recent history for up to the lookback window, and must not be able to
    /// hold the provider's single IN USE marker and deprive the genuinely
    /// active account of it. Paused accounts still appear in the sidebar list
    /// (`model.presentations`, unfiltered) — only this detection input is
    /// restricted.
    private var activeUsage: [UUID: ActiveUsage] {
        // In-use detection off → no IN USE pill in the sidebar or account pane.
        guard features.inUse else { return [:] }
        return ActiveUsageMap.compute(
            accounts: AccountVisibility.visible(model.accounts),
            history: history,
            now: .now
        )
    }

    var body: some View {
        NavigationSplitView {
            SettingsSidebar(
                presentations: AccountVisibility.offered(model.presentations),
                activeUsage: activeUsage,
                selection: $selection,
                canReorder: !model.settings.sortByWeeklyReset,
                onMove: move,
                onAddAccount: onAddAccount,
                apiSpend: apiSpend,
                onAddAPIAccount: { addingAPIAccount = true },
                onMoveMerged: moveMerged
            )
            .navigationSplitViewColumnWidth(
                min: SettingsSidebar.minColumnWidth,
                ideal: SettingsSidebar.idealColumnWidth,
                max: SettingsSidebar.maxColumnWidth
            )
        } detail: {
            detail
                .overlay(alignment: .bottom) { errorBanner }
                .overlay(alignment: .top) {
                    if let apiSpend { APIPendingKeyBanner(model: apiSpend) }
                }
        }
        .tint(Theme.gold)
        .background(Theme.ink)
        .frame(minWidth: Self.minimumWindowWidth, minHeight: 470)
        .task {
            ensureSelection()
            if startsAddingAPIAccount { addingAPIAccount = true }
        }
        .onReceive(requestedSelections) { request in
            applySelectionRequest(request)
        }
        .onReceive(model.settings.featuresPublisher) { features = $0 }
        .onReceive(model.settings.providerShowPublisher) { providerShow = $0 }
        // Anchored here, outside the sidebar List: a sheet inside the List is
        // torn down and rebuilt on every row change (the add inserts one).
        .sheet(isPresented: $addingAPIAccount) {
            if let apiSpend {
                AddAPIOrgSheet(model: apiSpend, onSignIn: beginSignIn) { addingAPIAccount = false }
            }
        }
        .onChange(of: model.accounts.map(\.id)) { _, _ in ensureSelection() }
        .onReceive(apiOrgRecordsPublisher) { apiOrgRecords = $0 }
        .onReceive(apiOrgIDs) { ids in
            // `$state` fires on willSet: use the published IDs, not a re-read.
            selection = SettingsSelection.normalized(selection, accounts: offeredAccounts, apiOrgIDs: ids)
        }
        .alert(
            "Remove account?",
            isPresented: Binding(
                get: { accountToRemove != nil },
                set: { if !$0 { accountToRemove = nil } }
            ),
            presenting: accountToRemove
        ) { account in
            Button("Remove \(account.label)", role: .destructive) {
                perform(request: {
                    let task = try model.requestRemoveAccount(id: account.id)
                    return Task { try await task.value; accountToRemove = nil }
                })
            }
            Button("Cancel", role: .cancel) { accountToRemove = nil }
        } message: { _ in
            Text("This removes its saved limits and isolated browser session from this Mac.")
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case let .apiOrg(id):
            if let apiSpend {
                APIOrgDetailView(model: apiSpend, orgID: id)
                    .id(id)
            }
        case let .account(id):
            if let presentation = AccountVisibility.offered(model.presentations).first(where: { $0.account.id == id }) {
                AccountDetailView(
                    presentation: presentation,
                    activeUsage: activeUsage[id],
                    features: features,
                    providerShow: providerShow,
                    attentionContext: model.presentations,
                    tokenBurn: model.tokenBurn,
                    usageCreditsLeadDays: model.settings.data.resetExpiryLeadDays(provider: presentation.account.provider),
                    alerts: AccountAlertsInput(
                        settings: model.settings,
                        onSetOwnThresholds: { enabled in
                            model.requestSetOwnThresholds(enabled, accountID: id) { error in
                                errorMessage = error.localizedDescription
                            }
                        },
                        onSetThresholds: SettingsEditors.accountThresholdsSave(model),
                        onError: { errorMessage = $0.localizedDescription }
                    ),
                    // Awaited so `LabelAutosave` can serialize saves, retry a
                    // busy account and keep a failed edit. It does not clear
                    // the banner per attempt: busy retries would wipe other
                    // actions' errors every second. It reports `nil` once a
                    // save succeeds after its own error.
                    onRename: { label in
                        try await model.renameAccount(id: id, label: label)
                    },
                    onRenameError: { errorMessage = $0?.localizedDescription },
                    pendingEdits: model.pendingEdits,
                    onReauthenticate: { beginReauthentication(id) },
                    onRefreshNow: { refreshNow() },
                    onRemove: { accountToRemove = presentation.account },
                    onSetAutoStart: { enabled in
                        perform(request: { try model.requestSetAutoStart(accountID: id, enabled: enabled) })
                    },
                    onSetBillingRenewalDay: { day in
                        perform(request: { try model.requestSetBillingRenewalDay(accountID: id, day: day) })
                    },
                    onSetPlan: { plan in
                        perform(request: { try model.requestSetPlan(accountID: id, plan: plan) })
                    },
                    onSetPaused: { paused in
                        perform(request: { try model.requestSetPaused(accountID: id, paused: paused) })
                    },
                    onDebugSend: {
                        #if DEBUG
                        Task { await model.debugSendKeepAlive(accountID: id) }
                        #endif
                    }
                )
                .id(id)
            } else {
                placeholder
            }
        case .warmUp:
            WarmUpDetailView(
                settings: model.settings,
                // Warm-up switched off globally → nothing warms up, so quiet
                // hours suppress no warm-up either.
                autoStartEnabledCount: features.warmUp
                    ? AutoStartPolicy.effectiveAutoStartCount(model.accounts)
                    : 0,
                pendingEdits: model.pendingEdits,
                // Awaited (not `perform`-and-forget) so the pane can tell a
                // successful save from a failed one and keep the edit.
                onSetQuietHours: { cells in
                    errorMessage = nil
                    try await model.setQuietHours(cells)
                },
                onAddHoliday: { holiday in
                    errorMessage = nil
                    try await model.addHoliday(holiday)
                },
                onSetHolidayLabel: { id, label in
                    errorMessage = nil
                    try await SettingsEditors.holidayLabelSave(model)(id, label)
                },
                onSetHolidayStart: { id, start in
                    errorMessage = nil
                    try await model.setHolidayStart(id: id, start)
                },
                onSetHolidayEnd: { id, end in
                    errorMessage = nil
                    try await model.setHolidayEnd(id: id, end)
                },
                onRemoveHoliday: { id in
                    errorMessage = nil
                    try await model.removeHoliday(id: id)
                },
                onError: { errorMessage = $0.localizedDescription }
            )
        case .general:
            GeneralDetailView(
                launchAtLogin: launchAtLogin,
                appearance: appearance,
                settings: model.settings,
                notificationPermission: model.notificationPermission,
                onSetUsageAlertsEnabled: { enabled in
                    perform(request: { model.requestSetUsageAlerts(enabled) })
                },
                onSetRedactNotifications: { enabled in
                    perform { try await model.setRedactNotifications(enabled) }
                },
                onOpenSetupGuide: onOpenSetupGuide,
                onAllowNotifications: { model.requestNotificationPermission() }
            )
        case .display:
            DisplayDetailView(
                settings: model.settings,
                // The sidebar's order (sorted when Sort by soonest reset is on).
                accounts: model.presentations.map(\.account).filter(\.provider.isOffered),
                apiOrgs: apiOrgRecords,
                onSetPopoverLayout: { layout in
                    perform { try await model.setPopoverLayout(layout) }
                },
                onSetSortByWeeklyReset: { enabled in
                    perform { try await model.setSortByWeeklyReset(enabled) }
                },
                onSetShowInUseInMenuBar: { enabled in
                    perform { try await model.setShowInUseInMenuBar(enabled) }
                },
                onSetMenuBarWindow: { provider, kind in
                    perform { try await model.setMenuBarWindow(kind, for: provider) }
                },
                onSetMenuBarDisplaysRemaining: { enabled in
                    perform { try await model.setMenuBarDisplaysRemaining(enabled) }
                },
                onSetRingBarEnabled: { enabled in
                    perform { try await model.setRingBarEnabled(enabled) }
                },
                onSetRingBarStyle: { style in
                    perform { try await model.setRingBarStyle(style) }
                },
                onSetRingBarEdge: { edge in
                    perform { try await model.setRingBarEdge(edge) }
                },
                onSetRingBarHidesAtEdge: { enabled in
                    perform { try await model.setRingBarHidesAtEdge(enabled) }
                },
                onSetRingBarScale: { scale in
                    perform { try await model.setRingBarScale(scale) }
                },
                onSetShows: { surface, id, shown in
                    perform { try await model.setShows(surface, id: id, shown) }
                },
                onSetFoldsAccountsNotInUse: { enabled in
                    perform { try await model.setPopoverFoldsAccountsNotInUse(enabled) }
                }
            )
        case .features:
            FeaturesDetailView(
                settings: model.settings,
                onSetFeature: { feature, enabled in
                    perform { try await model.setFeature(feature, enabled: enabled) }
                },
                onSetProviderShow: { item, provider, enabled in
                    perform { try await model.setShows(item, for: provider, enabled) }
                },
                tokenBurn: model.tokenBurn,
                codexUsage: model.codexUsage
            )
        case .claudeCode:
            if let claudeCode {
                ClaudeCodeDetailView(model: claudeCode)
            }
        case .codex:
            if let codex {
                CodexDetailView(model: codex)
            }
        case .alerts:
            AlertsDetailView(
                settings: model.settings,
                providers: offeredAccounts.map(\.provider),
                accounts: offeredAccounts,
                notificationPermission: model.notificationPermission,
                onAllowNotifications: { model.requestNotificationPermission() },
                pendingEdits: model.pendingEdits,
                onSetThresholds: SettingsEditors.thresholdsSave(model),
                onSetCursorSpend: SettingsEditors.cursorSpendSave(model),
                onSetDropEnabled: { enabled, key in
                    try await model.setDropEnabled(enabled, forKey: key)
                },
                onSetNotificationEnabled: { enabled, key in
                    try await model.setNotificationEnabled(enabled, forKey: key)
                },
                onSetResetLeadDays: { days, provider in
                    try await model.setResetExpiryLeadDays(days, provider: provider)
                },
                onError: { errorMessage = $0.localizedDescription },
                apiSpend: apiSpend,
                onSetLowBalance: { cents, provider in
                    try await model.setLowBalanceCents(cents, provider: provider)
                }
            )
        case nil:
            placeholder
        }
    }

    /// Accounts of providers switched on in this build (`Provider.isOffered`):
    /// a switched-off provider's account keeps its data but is not listed.
    private var offeredAccounts: [AccountRecord] { model.accounts.filter(\.provider.isOffered) }

    @ViewBuilder
    private var placeholder: some View {
        if offeredAccounts.isEmpty {
            ContentUnavailableView {
                Label("No accounts", systemImage: "person.crop.circle.badge.plus")
            } description: {
                Text("Add an account to see real limits.")
            } actions: {
                Button("Add Account", action: onAddAccount)
            }
            .background(Theme.ink)
        } else {
            ContentUnavailableView(
                "Select an account",
                systemImage: "sidebar.left"
            )
            .background(Theme.ink)
        }
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let errorMessage {
            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                .font(Theme.mono(12))
                .foregroundStyle(Theme.crit)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel)
        }
    }

    private func ensureSelection() {
        selection = SettingsSelection.normalized(selection, accounts: offeredAccounts, apiOrgIDs: currentAPIOrgIDs)
    }

    private var currentAPIOrgIDs: [UUID] { apiSpend?.state.orgs.map(\.id) ?? [] }

    /// Every change to the API orgs (`$state` emits the new value).
    private var apiOrgRecordsPublisher: AnyPublisher<[APIOrgRecord], Never> {
        guard let apiSpend else { return Empty<[APIOrgRecord], Never>().eraseToAnyPublisher() }
        return apiSpend.$state.map(\.orgs).removeDuplicates().eraseToAnyPublisher()
    }

    /// Re-normalizes when an org is added or removed (a removed org's pane
    /// falls back like a removed account's).
    private var apiOrgIDs: AnyPublisher<[UUID], Never> {
        guard let apiSpend else { return Empty<[UUID], Never>().eraseToAnyPublisher() }
        return apiSpend.$state.map { $0.orgs.map(\.id) }.removeDuplicates().eraseToAnyPublisher()
    }

    /// Every request `selectionRequest` publishes; nothing without one.
    private var requestedSelections: AnyPublisher<SettingsSelectionRequest.Request?, Never> {
        guard let selectionRequest else {
            return Empty<SettingsSelectionRequest.Request?, Never>().eraseToAnyPublisher()
        }
        return selectionRequest.$latest.eraseToAnyPublisher()
    }

    private func applySelectionRequest(_ request: SettingsSelectionRequest.Request?) {
        let resolved = SettingsSelectionRequest.resolve(
            request,
            appliedSerial: appliedRequestSerial,
            accounts: offeredAccounts,
            apiOrgIDs: currentAPIOrgIDs
        )
        guard let resolved else { return }
        appliedRequestSerial = resolved.serial
        selection = resolved.selection
        // After this delivery: it comes from inside the publisher's `willSet`.
        Task { selectionRequest?.consume(resolved.serial) }
    }

    private func refreshNow() {
        if let onRefreshNow {
            onRefreshNow()
            return
        }
        Task {
            await model.refreshAll(reason: .manual)
        }
    }

    /// A drag in the one subscription + API list: the interleaving (and the
    /// API accounts' order) saves with the API state; a changed subscription
    /// order goes to the account store, which owns it.
    private func moveMerged(before: [SidebarAccountOrder.Item], after: [SidebarAccountOrder.Item]) {
        apiSpend?.setSidebarOrder(after)
        if let move = SidebarAccountOrder.subscriptionMove(
            before: before, after: after, store: model.accounts.map(\.id),
            apiAccounts: Set(model.accounts.filter(\.provider.isAPIAccount).map(\.id))
        ) {
            perform { try await model.moveAccount(id: move.id, to: move.index) }
        }
    }

    private func move(from offsets: IndexSet, to destination: Int) {
        guard let source = offsets.first else { return }
        let accounts = model.accounts
        guard source < accounts.count else { return }
        let target = destination > source ? destination - 1 : destination
        let id = accounts[source].id
        perform { try await model.moveAccount(id: id, to: target) }
    }

    /// Add API Account's TypeSafe step: a new account through the sign-in
    /// window, as Add Account starts one for a subscription.
    private func beginSignIn(_ provider: Provider) {
        do {
            let sessionID = try model.beginSignIn(provider: provider)
            onOpenSignIn(sessionID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func beginReauthentication(_ accountID: UUID) {
        do {
            let sessionID = try model.beginReauthentication(accountID: accountID)
            onOpenSignIn(sessionID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        errorMessage = nil
        Task {
            do {
                try await operation()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Runs a synchronous intent-claiming request in the caller's (MainActor,
    /// non-async) context — i.e. within the SwiftUI action, BEFORE any Task —
    /// then awaits the already-started Task it returns only to surface errors.
    /// The claim is therefore recorded at the tap, visible to concurrently
    /// suspended background logic, instead of whenever an unstructured Task is
    /// scheduled.
    private func perform(request: () throws -> Task<Void, Error>) {
        errorMessage = nil
        let task: Task<Void, Error>
        do {
            task = try request()
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        Task {
            do { try await task.value } catch { errorMessage = error.localizedDescription }
        }
    }
}
