import AppKit
import SwiftUI

/// One editable cell in the thresholds grid: a provider × window pair.
struct AlertsGridRow: Equatable, Identifiable {
    let provider: Provider
    let window: UsageWindowKind
    var id: String { AppSettingsData.thresholdKey(provider: provider, window: window) }
}

/// Which threshold cells exist, given the providers the user actually has
/// accounts for. Deliberately ragged: Cursor bills by spend and has no rate
/// window, so it contributes no rows here (it gets the spend section
/// instead), and `modelWeekly` (Fable) is Claude-only.
enum AlertsGridModel {
    static func windows(for provider: Provider) -> [UsageWindowKind] {
        provider.alertWindows
    }

    static func rows(for providers: [Provider]) -> [AlertsGridRow] {
        Provider.allCases
            .filter { providers.contains($0) }
            .flatMap { provider in
                windows(for: provider).map { AlertsGridRow(provider: provider, window: $0) }
            }
    }

    /// Every channel cell that can exist, connected or not — including Cursor's
    /// spend row, which contributes no grid row of its own.
    ///
    /// Callers asking "does this setting govern anything" want the full set
    /// rather than `rows(for:)`: a provider the user has not connected yet
    /// still has stored channels, and gating on the connected list would make
    /// the answer flicker as accounts come and go.
    static var allChannelKeys: [String] {
        rows(for: Provider.allCases).map(\.id) + [AppSettingsData.cursorSpendKey]
    }
}

/// The "Alerts" Settings pane: per provider × window percentage thresholds,
/// plus Cursor's separate dollar-spend ladder. Channel checkboxes
/// (notification vs. Drop) are a phase-2 surface — this screen edits
/// `ThresholdPair`/`SpendThresholds` only.
///
/// Gated on `settings.usageAlertsEnabled`: thresholds configured while alerts
/// are off still take effect the moment they're turned back on in General, so
/// disabling the form (rather than hiding it) keeps that connection visible.
struct AlertsDetailView: View {
    @ObservedObject var settings: AppSettings
    /// The providers the user currently has at least one account for —
    /// determines which sections render (the grid is ragged; see
    /// `AlertsGridModel`).
    let providers: [Provider]
    /// The accounts shown in Settings: a provider section names those that
    /// have their own thresholds, which its rows do not judge.
    var accounts: [AccountRecord] = []
    /// What macOS says about Ration's notifications. Unless allowed, every
    /// Notify checkbox is dimmed — the stored channel settings are left
    /// untouched, so allowing notifications restores them as they were.
    var notificationPermission: NotificationPermission? = nil
    var onAllowNotifications: () -> Void = {}
    /// Where each row's editor registers, so a quit saves a row that still
    /// has focus. `nil` in previews and snapshots.
    var pendingEdits: PendingEditRegistry? = nil
    // A row's draft, not one field and not a whole pair composed here: the
    // changed fields go to the store together and the unchanged one is read
    // there, inside the serialized mutation. Each returns the pair as saved,
    // which the row then shows. See `ThresholdDraftEditor`.
    let onSetThresholds: (FieldEdit<Int>, FieldEdit<Int>, Provider, UsageWindowKind) async throws -> ThresholdPair
    let onSetCursorSpend: (FieldEdit<Int?>, FieldEdit<Int?>) async throws -> SpendThresholds
    let onSetDropEnabled: (Bool, String) async throws -> Void
    let onSetNotificationEnabled: (Bool, String) async throws -> Void
    let onSetResetLeadDays: (Int, Provider) async throws -> Void
    let onError: (Error) -> Void
    /// API spend: one global warning/critical pair for every
    /// organization with a budget. nil — previews, snapshots — hides it.
    var apiSpend: APISpendModel? = nil
    /// The TypeSafe "Low balance" row's threshold (nil: off).
    var onSetLowBalance: (Int?, Provider) async throws -> Void = { _, _ in }

    private var rowsByProvider: [(Provider, [AlertsGridRow])] {
        let rows = AlertsGridModel.rows(for: providers)
        return Provider.allCases.compactMap { provider in
            let providerRows = rows.filter { $0.provider == provider }
            return providerRows.isEmpty ? nil : (provider, providerRows)
        }
    }

    /// The labels of `provider`'s accounts that have their own thresholds,
    /// in the order Settings lists the accounts.
    static func ownThresholdLabels(
        _ accounts: [AccountRecord],
        provider: Provider,
        settings: AppSettingsData
    ) -> [String] {
        accounts
            .filter { $0.provider == provider && settings.hasOwnThresholds(accountID: $0.id, provider: provider) }
            .map(\.label)
    }

    private var notificationProblem: NotificationAccess.Problem? {
        NotificationAccess.problem(
            alertsEnabled: settings.usageAlertsEnabled,
            permission: notificationPermission
        )
    }

    /// Non-nil while Notify can't deliver: the dimmed boxes' tooltip.
    private var notifyBlockedNote: String? { notificationProblem?.alertsPaneNote }

    var body: some View {
        Form {
            if !settings.usageAlertsEnabled {
                Section {
                    Text("Turn on Usage alerts in General to use these thresholds.")
                        .font(Theme.mono(12))
                        .foregroundStyle(Theme.warn)
                }
            }

            if let notificationProblem {
                Section {
                    HStack(spacing: 10) {
                        Text(notificationProblem.alertsPaneNote)
                            .font(Theme.mono(12))
                            .foregroundStyle(Theme.warn)
                        Spacer()
                        switch notificationProblem {
                        case .blocked:
                            Button(NotificationAccess.openSettingsTitle, action: NotificationSettingsOpener.open)
                        case .needsPermission:
                            Button(NotificationAccess.allowTitle, action: onAllowNotifications)
                                .accessibilityIdentifier("alertsAllowNotificationsButton")
                        }
                    }
                }
            }

            ForEach(rowsByProvider, id: \.0) { provider, providerRows in
                Section(provider.displayName) {
                    ForEach(providerRows) { row in
                        ThresholdFieldsRow(
                            row: row,
                            pair: settings.data.thresholds(provider: row.provider, window: row.window),
                            channels: settings.data.channels(forKey: row.id),
                            notifyBlockedNote: notifyBlockedNote,
                            pendingEdits: pendingEdits,
                            onSetThresholds: onSetThresholds,
                            onSetDropEnabled: onSetDropEnabled,
                            onSetNotificationEnabled: onSetNotificationEnabled,
                            onError: onError
                        )
                        .id(row.id)
                    }

                    if let note = AccountAlertsCopy.ownThresholdsNote(
                        labels: Self.ownThresholdLabels(accounts, provider: provider, settings: settings.data)
                    ) {
                        Text(note)
                            .font(Theme.mono(12))
                            .foregroundStyle(Theme.creamDim)
                            .accessibilityIdentifier("alertsOwnThresholdsNote.\(provider.rawValue)")
                    }

                    if provider != .cursor, settings.data.shows(.resets, for: provider) {
                        ResetCreditsSettingsRow(
                            provider: provider,
                            leadDays: settings.data.resetExpiryLeadDays(provider: provider),
                            channels: settings.data.channels(forKey: AppSettingsData.resetCreditsKey(provider: provider)),
                            notifyBlockedNote: notifyBlockedNote,
                            onSetLeadDays: onSetResetLeadDays,
                            onSetDropEnabled: onSetDropEnabled,
                            onSetNotificationEnabled: onSetNotificationEnabled,
                            onError: onError
                        )
                    }

                    if provider == .claude, settings.data.shows(.credits, for: provider) {
                        UsageCreditsSettingsRow(
                            provider: provider,
                            leadDays: settings.data.resetExpiryLeadDays(provider: provider),
                            channels: settings.data.channels(forKey: AppSettingsData.usageCreditsKey(provider: provider)),
                            notifyBlockedNote: notifyBlockedNote,
                            onSetDropEnabled: onSetDropEnabled,
                            onSetNotificationEnabled: onSetNotificationEnabled,
                            onError: onError
                        )
                    }
                }
            }

            if providers.contains(.cursor) {
                CursorSpendSection(
                    spend: settings.cursorSpend,
                    channels: settings.data.channels(forKey: AppSettingsData.cursorSpendKey),
                    notifyBlockedNote: notifyBlockedNote,
                    pendingEdits: pendingEdits,
                    onSetCursorSpend: onSetCursorSpend,
                    onSetDropEnabled: onSetDropEnabled,
                    onSetNotificationEnabled: onSetNotificationEnabled,
                    onError: onError
                )
            }

            // TypeSafe is an API: its section sits with API budgets.
            if providers.contains(.typeSafe), settings.data.shows(.credits, for: .typeSafe) {
                Section(Provider.typeSafe.displayName) {
                    UsageCreditsSettingsRow(
                        provider: .typeSafe,
                        leadDays: settings.data.resetExpiryLeadDays(provider: .typeSafe),
                        channels: settings.data.channels(forKey: AppSettingsData.usageCreditsKey(provider: .typeSafe)),
                        notifyBlockedNote: notifyBlockedNote,
                        onSetLeadDays: onSetResetLeadDays,
                        onSetDropEnabled: onSetDropEnabled,
                        onSetNotificationEnabled: onSetNotificationEnabled,
                        onError: onError
                    )
                    LowBalanceSettingsRow(
                        provider: .typeSafe,
                        thresholdCents: settings.data.lowBalanceCents(provider: .typeSafe),
                        channels: settings.data.channels(forKey: AppSettingsData.lowBalanceKey(provider: .typeSafe)),
                        notifyBlockedNote: notifyBlockedNote,
                        pendingEdits: pendingEdits,
                        onSetThreshold: onSetLowBalance,
                        onSetDropEnabled: onSetDropEnabled,
                        onSetNotificationEnabled: onSetNotificationEnabled,
                        onError: onError
                    )
                }
            }

            if let apiSpend {
                APIBudgetsAlertsSection(
                    model: apiSpend,
                    channels: settings.data.channels(forKey: AppSettingsData.apiBudgetsKey),
                    notifyBlockedNote: notifyBlockedNote,
                    onSetDropEnabled: onSetDropEnabled,
                    onSetNotificationEnabled: onSetNotificationEnabled,
                    onError: onError
                )
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Theme.ink)
        .disabled(!settings.usageAlertsEnabled)
    }
}

/// Alerts › API budgets: percent of each org's monthly budget.
/// Lives here to share `ChannelToggles`; hidden until an org exists.
private struct APIBudgetsAlertsSection: View {
    @ObservedObject var model: APISpendModel
    let channels: AlertChannels
    let notifyBlockedNote: String?
    let onSetDropEnabled: (Bool, String) async throws -> Void
    let onSetNotificationEnabled: (Bool, String) async throws -> Void
    let onError: (Error) -> Void
    @State private var warningText = ""
    @State private var criticalText = ""
    @FocusState private var focused: Bool

    var body: some View {
        if !model.state.orgs.isEmpty {
            Section {
                LabeledContent {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("Warn").font(Theme.mono(12)).foregroundStyle(Theme.creamDim)
                        field($warningText, identifier: "alertWarningField.\(AppSettingsData.apiBudgetsKey)")
                        Text(verbatim: "%").font(Theme.mono(12)).foregroundStyle(Theme.creamDim)
                        Text("Crit").font(Theme.mono(12)).foregroundStyle(Theme.creamDim).padding(.leading, 8)
                        field($criticalText, identifier: "alertCriticalField.\(AppSettingsData.apiBudgetsKey)")
                        Text(verbatim: "%").font(Theme.mono(12)).foregroundStyle(Theme.creamDim)
                        ChannelToggles(
                            channels: channels,
                            notifyBlockedNote: notifyBlockedNote,
                            key: AppSettingsData.apiBudgetsKey,
                            onSetDropEnabled: onSetDropEnabled,
                            onSetNotificationEnabled: onSetNotificationEnabled,
                            onError: onError
                        )
                    }
                } label: {
                    Text(LocalizedStringResource.apiSpendAlertsRow)
                }
            } footer: {
                Text(LocalizedStringResource.apiSpendAlertsNote)
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.creamFaint)
            }
            .task { show(model.state.thresholds) }
            .onChange(of: model.state.thresholds) { _, pair in if !focused { show(pair) } }
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
            .onDisappear { commit() }
        }
    }

    private func field(_ text: Binding<String>, identifier: String) -> some View {
        TextField("", text: text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .frame(width: 44)
            .focused($focused)
            .onSubmit { commit() }
            .accessibilityIdentifier(identifier)
    }

    private func show(_ pair: ThresholdPair) {
        warningText = String(pair.warningPercent)
        criticalText = String(pair.criticalPercent)
    }

    /// Canonicalised by `ThresholdPair.init`; the fields then show what was
    /// stored, never an unsaved value. Unreadable text reverts.
    private func commit() {
        let stored = model.state.thresholds
        let warning = Int(warningText.trimmingCharacters(in: .whitespaces)) ?? stored.warningPercent
        let critical = Int(criticalText.trimmingCharacters(in: .whitespaces)) ?? stored.criticalPercent
        model.setThresholds(ThresholdPair(warningPercent: warning, criticalPercent: critical))
        show(model.state.thresholds)
    }
}

/// One provider × window row: warning/critical percent fields, committed
/// together by a `ThresholdDraftEditor` when focus leaves the row — a
/// per-keystroke write would race the store, which only publishes AFTER a
/// successful save.
///
/// `ThresholdPair.init` canonicalises (critical 2...100, warning
/// 1...critical-1), so a value the user typed can come back changed. Both
/// fields show the pair the store returned, so the UI never shows a value
/// that was not saved.
private struct ThresholdFieldsRow: View {
    let row: AlertsGridRow
    let pair: ThresholdPair
    let channels: AlertChannels
    let notifyBlockedNote: String?
    let onSetDropEnabled: (Bool, String) async throws -> Void
    let onSetNotificationEnabled: (Bool, String) async throws -> Void
    let onError: (Error) -> Void

    @StateObject private var editor: ThresholdDraftEditor<ThresholdPair, Int>

    init(
        row: AlertsGridRow,
        pair: ThresholdPair,
        channels: AlertChannels,
        notifyBlockedNote: String?,
        pendingEdits: PendingEditRegistry?,
        onSetThresholds: @escaping (FieldEdit<Int>, FieldEdit<Int>, Provider, UsageWindowKind) async throws -> ThresholdPair,
        onSetDropEnabled: @escaping (Bool, String) async throws -> Void,
        onSetNotificationEnabled: @escaping (Bool, String) async throws -> Void,
        onError: @escaping (Error) -> Void
    ) {
        self.row = row
        self.pair = pair
        self.channels = channels
        self.notifyBlockedNote = notifyBlockedNote
        self.onSetDropEnabled = onSetDropEnabled
        self.onSetNotificationEnabled = onSetNotificationEnabled
        self.onError = onError
        _editor = StateObject(
            wrappedValue: SettingsEditors.thresholdRow(
                row,
                stored: pair,
                in: pendingEdits,
                save: onSetThresholds,
                onError: onError
            )
        )
    }

    var body: some View {
        ThresholdPercentRow(
            label: SettingsCopy.windowLabel(row.window),
            pair: pair,
            identifier: row.id,
            editor: editor
        ) {
            // Where a crossing is delivered. Both are offered: the panel
            // and the notification are independent surfaces, and turning
            // one off must not imply the other.
            ChannelToggles(
                channels: channels,
                notifyBlockedNote: notifyBlockedNote,
                key: row.id,
                onSetDropEnabled: onSetDropEnabled,
                onSetNotificationEnabled: onSetNotificationEnabled,
                onError: onError
            )
        }
    }
}

/// One window's Warn / Crit fields, with whatever follows them on the row.
/// Shared by the Alerts pane (a provider's pair, then its channel boxes) and
/// an account's own thresholds (the pair alone). The caller owns the editor.
struct ThresholdPercentRow<Trailing: View>: View {
    let label: String
    let pair: ThresholdPair
    /// What the fields' accessibility identifiers end in.
    let identifier: String
    @ObservedObject var editor: ThresholdDraftEditor<ThresholdPair, Int>
    @ViewBuilder let trailing: () -> Trailing

    @FocusState private var focus: ThresholdField?

    var body: some View {
        LabeledContent(label) {
            // First-text-baseline: the numbers sat above the "Warn"/"%" label
            // baseline when the row centred a borderless field.
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                // Fixed: beside a short label the form squeezed the content
                // and drew "Wa…".
                Text("Warn")
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.creamDim)
                    .fixedSize()
                percentField(
                    $editor.warningText,
                    field: .warning,
                    identifier: "alertWarningField.\(identifier)"
                )
                Text(verbatim: "%")
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.creamDim)

                Text("Crit")
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.creamDim)
                    .fixedSize()
                    .padding(.leading, 8)
                percentField(
                    $editor.criticalText,
                    field: .critical,
                    identifier: "alertCriticalField.\(identifier)"
                )
                Text(verbatim: "%")
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.creamDim)

                trailing()
            }
        }
        // A reopened pane may get an editor that outlived the last one.
        .task { editor.storeDidChange(pair) }
        .onChange(of: pair) { _, newValue in
            editor.storeDidChange(newValue)
        }
        .onChange(of: focus) { _, newValue in
            editor.focusChanged(to: newValue)
        }
        // Starts the save; a quit that outruns it is covered by the
        // `PendingEditRegistry` the editor registered with.
        .onDisappear { editor.submit() }
    }

    private func percentField(
        _ text: Binding<String>,
        field: ThresholdField,
        identifier: String
    ) -> some View {
        TextField("", text: text)
            // A visible field: borderless, the number read as plain text.
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .frame(width: 44)
            .modifier(FlaggedFieldMarker(flag: editor.flagged[field]))
            .focused($focus, equals: field)
            .onSubmit {
                focus = nil
                editor.submit()
            }
            .accessibilityIdentifier(identifier)
    }
}

/// Marks a threshold field whose text would not be saved as shown (see
/// `ThresholdDraftEditor.flagged`): a red border, and for VoiceOver a hint
/// saying why. The hint is empty — nothing is announced — while the field is
/// not flagged. The modifiers stay in place either way, so the field keeps
/// its identity (and focus) as the flag comes and goes.
struct FlaggedFieldMarker: ViewModifier {
    let flag: ThresholdFieldFlag?

    func body(content: Content) -> some View {
        let note: String = ThresholdFieldFlag.accessibilityNote(flag) ?? ""
        content
            .overlay { FlaggedFieldBorder(isFlagged: flag != nil) }
            .accessibilityHint(Text(verbatim: note))
    }
}

private struct FlaggedFieldBorder: View {
    let isFlagged: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 5)
            .strokeBorder(Theme.crit, lineWidth: 1.5)
            .opacity(isFlagged ? 1 : 0)
            .allowsHitTesting(false)
    }
}

/// Copy for the reset-expiry stepper, pulled out so it is testable.
enum ResetExpiryCopy {
    /// "Expiry warning: 1 day" / "… N days". The old "Warn N days before
    /// expiry" truncated to "Warn 1 day before exp…" beside the stepper and
    /// channel toggles at the +2 pt type. Pluralized per language.
    static func stepperLabel(leadDays: Int, locale: Locale = .current) -> String {
        LocalizedStringResource.alertsExpiryWarning(leadDays).string(in: locale)
    }
}

/// "Resets" row: channels for the reset alerts plus how early to warn before
/// a reset expires.
private struct ResetCreditsSettingsRow: View {
    let provider: Provider
    let leadDays: Int
    let channels: AlertChannels
    let notifyBlockedNote: String?
    let onSetLeadDays: (Int, Provider) async throws -> Void
    let onSetDropEnabled: (Bool, String) async throws -> Void
    let onSetNotificationEnabled: (Bool, String) async throws -> Void
    let onError: (Error) -> Void

    var body: some View {
        LabeledContent("Resets") {
            HStack(spacing: 4) {
                Stepper(
                    ResetExpiryCopy.stepperLabel(leadDays: leadDays),
                    value: Binding(
                        get: { leadDays },
                        set: { value in Task { do { try await onSetLeadDays(value, provider) } catch { onError(error) } } }
                    ),
                    in: AppSettingsData.resetExpiryLeadDaysRange
                )
                .font(Theme.mono(12))
                .accessibilityIdentifier("resetLeadDaysStepper.\(provider.rawValue)")
                ChannelToggles(
                    channels: channels,
                    notifyBlockedNote: notifyBlockedNote,
                    key: AppSettingsData.resetCreditsKey(provider: provider),
                    onSetDropEnabled: onSetDropEnabled,
                    onSetNotificationEnabled: onSetNotificationEnabled,
                    onError: onError
                )
            }
        }
    }
}

/// "Usage credits" row (Claude): channels for the expiry warning. Its lead
/// time is the Resets row's, shown here rather than given a second stepper.
private struct UsageCreditsSettingsRow: View {
    let provider: Provider
    let leadDays: Int
    let channels: AlertChannels
    let notifyBlockedNote: String?
    /// Set when the provider has no Resets row whose lead time this row
    /// would share (TypeSafe): the row then carries the stepper itself.
    var onSetLeadDays: ((Int, Provider) async throws -> Void)? = nil
    let onSetDropEnabled: (Bool, String) async throws -> Void
    let onSetNotificationEnabled: (Bool, String) async throws -> Void
    let onError: (Error) -> Void

    var body: some View {
        LabeledContent {
            HStack(spacing: 4) {
                if let onSetLeadDays {
                    Stepper(
                        ResetExpiryCopy.stepperLabel(leadDays: leadDays),
                        value: Binding(
                            get: { leadDays },
                            set: { value in Task { do { try await onSetLeadDays(value, provider) } catch { onError(error) } } }
                        ),
                        in: AppSettingsData.resetExpiryLeadDaysRange
                    )
                    .font(Theme.mono(12))
                    .accessibilityIdentifier("usageCreditsLeadDaysStepper.\(provider.rawValue)")
                } else {
                    Text(UsageCreditsAlertsCopy.leadNote(leadDays: leadDays))
                        .font(Theme.mono(12))
                        .foregroundStyle(Theme.creamDim)
                        .lineLimit(1)
                }
                ChannelToggles(
                    channels: channels,
                    notifyBlockedNote: notifyBlockedNote,
                    key: AppSettingsData.usageCreditsKey(provider: provider),
                    onSetDropEnabled: onSetDropEnabled,
                    onSetNotificationEnabled: onSetNotificationEnabled,
                    onError: onError
                )
            }
        } label: {
            Text(UsageCreditsAlertsCopy.title())
        }
    }
}

/// "Low balance  Below [5] USD  ☑ Notify ☑ Drop": a prepaid balance's alert
/// threshold in dollars. Empty is off — the alert is opt-in. Committed when
/// focus leaves the field, on Return or when the pane closes, through a
/// `LowBalanceDraftEditor` a quit also saves; unreadable text reverts to
/// what is stored.
private struct LowBalanceSettingsRow: View {
    let provider: Provider
    let thresholdCents: Int?
    let channels: AlertChannels
    let notifyBlockedNote: String?
    let onSetDropEnabled: (Bool, String) async throws -> Void
    let onSetNotificationEnabled: (Bool, String) async throws -> Void
    let onError: (Error) -> Void
    @StateObject private var editor: LowBalanceDraftEditor
    @FocusState private var focused: Bool

    init(
        provider: Provider,
        thresholdCents: Int?,
        channels: AlertChannels,
        notifyBlockedNote: String?,
        pendingEdits: PendingEditRegistry?,
        onSetThreshold: @escaping (Int?, Provider) async throws -> Void,
        onSetDropEnabled: @escaping (Bool, String) async throws -> Void,
        onSetNotificationEnabled: @escaping (Bool, String) async throws -> Void,
        onError: @escaping (Error) -> Void
    ) {
        self.provider = provider
        self.thresholdCents = thresholdCents
        self.channels = channels
        self.notifyBlockedNote = notifyBlockedNote
        self.onSetDropEnabled = onSetDropEnabled
        self.onSetNotificationEnabled = onSetNotificationEnabled
        self.onError = onError
        _editor = StateObject(wrappedValue: LowBalanceDraftEditor.editor(
            provider: provider,
            stored: thresholdCents,
            in: pendingEdits,
            save: { try await onSetThreshold($0, provider) },
            onError: onError
        ))
    }

    var body: some View {
        LabeledContent {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(LowBalanceAlertsCopy.below())
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.creamDim)
                TextField("", text: $editor.text, prompt: Text(LowBalanceAlertsCopy.offPrompt()))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .focused($focused)
                    .onSubmit { editor.submit() }
                    .accessibilityLabel(Text(LowBalanceAlertsCopy.fieldLabel()))
                    .accessibilityIdentifier("lowBalanceField.\(provider.rawValue)")
                // The currency code reads the same in every language; a "$"
                // goes before the amount in English and after it in French.
                Text(verbatim: "USD").font(Theme.mono(12)).foregroundStyle(Theme.creamDim)
                ChannelToggles(
                    channels: channels,
                    notifyBlockedNote: notifyBlockedNote,
                    key: AppSettingsData.lowBalanceKey(provider: provider),
                    onSetDropEnabled: onSetDropEnabled,
                    onSetNotificationEnabled: onSetNotificationEnabled,
                    onError: onError
                )
            }
        } label: {
            Text(LowBalanceAlertsCopy.title())
        }
        // A reopened pane may get an editor that outlived the last one.
        .task { editor.storeDidChange(thresholdCents) }
        .onChange(of: thresholdCents) { _, cents in editor.storeDidChange(cents) }
        .onChange(of: focused) { _, isFocused in if !isFocused { editor.submit() } }
        .onDisappear { editor.submit() }
    }
}

enum LowBalanceAlertsCopy {
    static func title(locale: Locale = .current) -> String {
        LocalizedStringResource.alertsRowLowBalance.string(in: locale)
    }

    static func below(locale: Locale = .current) -> String {
        LocalizedStringResource.alertsLowBalanceBelow.string(in: locale)
    }

    static func offPrompt(locale: Locale = .current) -> String {
        LocalizedStringResource.alertsLowBalanceOff.string(in: locale)
    }

    static func fieldLabel(locale: Locale = .current) -> String {
        LocalizedStringResource.alertsLowBalanceFieldLabel.string(in: locale)
    }
}

enum UsageCreditsAlertsCopy {
    static func title(locale: Locale = .current) -> String {
        LocalizedStringResource.alertsRowUsageCredits.string(in: locale)
    }

    /// "Expiry warning: 1 day, as for resets".
    static func leadNote(leadDays: Int, locale: Locale = .current) -> String {
        LocalizedStringResource.alertsUsageCreditsLeadNote(ResetExpiryCopy.stepperLabel(leadDays: leadDays, locale: locale)).string(in: locale)
    }
}

/// Pure dollar-string <-> cents conversion for the Cursor spend fields,
/// pulled out of `CursorSpendSection` (mirroring `CursorSpendRow.text`) so
/// the overflow guard below is unit-testable without hosting a SwiftUI view.
///
/// Both directions follow the app language's decimal separator (ruling R3):
/// "12.34" in English, "12,34" in French and Ukrainian. The number locale is
/// built from the language alone, like `UsageFormatters.usd`, so the region
/// never changes it (English stays "12.34" on an en_DE Mac, as in 1.3.0).
enum CursorSpendFieldParsing {
    static func dollarsText(fromCents cents: Int?, locale: Locale = .current) -> String {
        guard let cents else { return "" }
        let amount: Decimal = Decimal(cents) / 100
        let style = Decimal.FormatStyle(locale: numberLocale(for: locale))
            .precision(.fractionLength(2))
            .grouping(.never)
        return amount.formatted(style)
    }

    /// The language-only locale whose decimal separator the field uses.
    static func numberLocale(for locale: Locale) -> Locale {
        let shipped: Locale = LocalizedCopy.shippedLocale(for: locale)
        let languageCode: String = shipped.language.languageCode?.identifier ?? "en"
        return Locale(identifier: languageCode)
    }

    /// A Cursor bill in the hundreds of thousands of dollars is already
    /// absurd; this exists only to keep a pasted huge/garbled figure from
    /// reaching the `Int` conversion below, not to model a real ceiling.
    static let maxDollars: Double = 1_000_000

    /// Tri-state parse: outer `nil` means the text couldn't be read as a
    /// sane dollar figure at all (revert, don't submit — a typo or a pasted
    /// huge number must not silently turn a tier off, and must not reach the
    /// `Int` conversion at all: a finite `Double` at or beyond roughly 9.2e16
    /// overflows `Int` and TRAPS `Int(...)` rather than throwing, so the
    /// range check below has to run BEFORE the conversion, not after).
    /// `.some(nil)` means the field was left blank, which IS the deliberate
    /// way to turn a tier off.
    ///
    /// A plain "." is always accepted; the language's own decimal separator
    /// ("," in French and Ukrainian) is read as one. Nothing else is guessed:
    /// a grouped figure ("1,234.50") is invalid rather than misread.
    static func parsedCents(_ text: String, locale: Locale = .current) -> Int?? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .some(nil) }
        let separator: String = numberLocale(for: locale).decimalSeparator ?? "."
        var normalized: String = trimmed
        if separator != ".", !trimmed.contains(".") {
            normalized = trimmed.replacingOccurrences(of: separator, with: ".")
        }
        guard
            let dollars = Double(normalized),
            dollars.isFinite,
            dollars >= 0,
            dollars < maxDollars
        else { return nil }
        return .some(Int((dollars * 100).rounded()))
    }
}

/// Cursor's spend ladder: dollars, not percent — Cursor bills usage-based
/// spend with no denominator (see `AlertThresholds.swift`), so there is
/// nothing to divide by. No default warning/critical value exists either;
/// empty means that tier is off, and this view must never invent a figure.
/// The Cursor spend fields' frame width.
enum CursorSpendFieldLayout {
    /// 70 pt holds the box and its trailing "off" title in English. A longer
    /// translation ("aucun", "вимк.") widens the frame by the difference
    /// instead of wrapping the word under a shrunken box.
    static func width(locale: Locale = .current) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        func measured(_ text: String) -> CGFloat {
            ceil((text as NSString).size(withAttributes: [.font: font]).width)
        }
        let english: CGFloat = measured("off")
        let local: CGFloat = measured(LocalizedStringResource("off").string(in: locale))
        return 70 + max(0, local - english)
    }
}

private struct CursorSpendSection: View {
    let spend: SpendThresholds
    // One draft for both fields, same reasoning as `ThresholdFieldsRow`: the
    // section commits when focus leaves it, and shows what the store returned.
    let channels: AlertChannels
    let notifyBlockedNote: String?
    let onSetDropEnabled: (Bool, String) async throws -> Void
    let onSetNotificationEnabled: (Bool, String) async throws -> Void
    let onError: (Error) -> Void

    @StateObject private var editor: ThresholdDraftEditor<SpendThresholds, Int?>
    @FocusState private var focus: ThresholdField?

    init(
        spend: SpendThresholds,
        channels: AlertChannels,
        notifyBlockedNote: String?,
        pendingEdits: PendingEditRegistry?,
        onSetCursorSpend: @escaping (FieldEdit<Int?>, FieldEdit<Int?>) async throws -> SpendThresholds,
        onSetDropEnabled: @escaping (Bool, String) async throws -> Void,
        onSetNotificationEnabled: @escaping (Bool, String) async throws -> Void,
        onError: @escaping (Error) -> Void
    ) {
        self.spend = spend
        self.channels = channels
        self.notifyBlockedNote = notifyBlockedNote
        self.onSetDropEnabled = onSetDropEnabled
        self.onSetNotificationEnabled = onSetNotificationEnabled
        self.onError = onError
        _editor = StateObject(
            wrappedValue: SettingsEditors.cursorSpend(
                stored: spend,
                in: pendingEdits,
                save: onSetCursorSpend,
                onError: onError
            )
        )
    }

    var body: some View {
        Section(SettingsSectionTitle.cursorSpend) {
            LabeledContent("Warning") {
                dollarField($editor.warningText, field: .warning, identifier: "cursorSpendWarningField")
            }
            LabeledContent("Critical") {
                dollarField($editor.criticalText, field: .critical, identifier: "cursorSpendCriticalField")
            }
            LabeledContent("Deliver to") {
                ChannelToggles(
                    channels: channels,
                    notifyBlockedNote: notifyBlockedNote,
                    key: AppSettingsData.cursorSpendKey,
                    onSetDropEnabled: onSetDropEnabled,
                    onSetNotificationEnabled: onSetNotificationEnabled,
                    onError: onError
                )
            }
            Text("Cursor bills by usage-based spend, not a rate window. Leave these empty for no spend alerts.")
                .font(Theme.mono(12))
                .foregroundStyle(Theme.creamDim)
        }
        // A reopened pane may get an editor that outlived the last one.
        .task { editor.storeDidChange(spend) }
        .onChange(of: spend) { _, newValue in
            editor.storeDidChange(newValue)
        }
        .onChange(of: focus) { _, newValue in
            editor.focusChanged(to: newValue)
        }
        .onDisappear { editor.submit() }
    }

    private func dollarField(
        _ text: Binding<String>,
        field: ThresholdField,
        identifier: String
    ) -> some View {
        TextField("off", text: text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .frame(width: CursorSpendFieldLayout.width())
            .modifier(FlaggedFieldMarker(flag: editor.flagged[field]))
            .focused($focus, equals: field)
            .onSubmit {
                focus = nil
                editor.submit()
            }
            .accessibilityIdentifier(identifier)
    }
}

/// The two delivery checkboxes shared by every threshold row and by Cursor's
/// spend section.
///
/// Field-level commits, like the percent fields: `notification` and `drop` are
/// two fields of ONE stored value, so each checkbox submits only its own flag
/// and the setter reads the sibling inside its serialized mutation.
private struct ChannelToggles: View {
    let channels: AlertChannels
    /// Non-nil while notifications can't be delivered (blocked, or never
    /// asked) — the reason, shown as the tooltip. The Notify box is then
    /// disabled and dimmed but keeps showing the STORED choice, which is
    /// never rewritten here.
    let notifyBlockedNote: String?
    let key: String
    let onSetDropEnabled: (Bool, String) async throws -> Void
    let onSetNotificationEnabled: (Bool, String) async throws -> Void
    let onError: (Error) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Notify", isOn: Binding(
                get: { channels.notification },
                set: { submit($0, using: onSetNotificationEnabled) }
            ))
            .accessibilityIdentifier("alertNotifyToggle.\(key)")
            .help(notifyBlockedNote ?? SettingsCopy.notifyHelp())
            .disabled(notifyBlockedNote != nil)
            .opacity(notifyBlockedNote != nil ? 0.45 : 1)

            Toggle("Drop", isOn: Binding(
                get: { channels.drop },
                set: { submit($0, using: onSetDropEnabled) }
            ))
            .accessibilityIdentifier("alertDropToggle.\(key)")
            .help("Show this in the menu-bar drop")
        }
        .toggleStyle(.checkbox)
        .font(Theme.mono(12))
        .padding(.leading, 10)
    }

    private func submit(
        _ enabled: Bool,
        using set: @escaping (Bool, String) async throws -> Void
    ) {
        Task {
            do {
                try await set(enabled, key)
            } catch {
                onError(error)
            }
        }
    }
}
