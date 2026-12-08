import SwiftUI

/// Copy for an account's own thresholds, pulled out so it is testable.
enum AccountAlertsCopy {
    /// Under the account's switch: whose thresholds judge it.
    static func note(ownThresholds: Bool, provider: Provider, locale: Locale = .current) -> String {
        let name: String = provider.displayName
        let resource: LocalizedStringResource = ownThresholds
            ? "These replace \(name)’s thresholds in Alerts for this account. Notify and Drop stay per provider."
            : "This account follows \(name)’s thresholds in Alerts."
        return resource.string(in: locale)
    }

    /// In a provider's Alerts section: the accounts its rows do not judge.
    /// nil when every account follows the provider.
    static func ownThresholdsNote(labels: [String], locale: Locale = .current) -> String? {
        guard !labels.isEmpty else { return nil }
        let list: String = labels.formatted(.list(type: .and).locale(LocalizedCopy.shippedLocale(for: locale)))
        let resource: LocalizedStringResource = "Accounts with their own thresholds: \(list)"
        return resource.string(in: locale)
    }
}

/// Settings › an account › Alerts: the account's own warning and critical
/// thresholds, which replace its provider's for this one account.
///
/// Observes the settings itself — `SettingsView` is not redrawn by a
/// settings change — so the switch and the rows follow the store.
struct AccountAlertsSection: View {
    @ObservedObject var settings: AppSettings
    let account: AccountRecord
    var pendingEdits: PendingEditRegistry? = nil
    let onSetOwnThresholds: (Bool) -> Void
    let onSetThresholds: SettingsEditors.AccountThresholdsSave
    let onError: (Error) -> Void

    private var hasOwnThresholds: Bool {
        settings.data.hasOwnThresholds(accountID: account.id, provider: account.provider)
    }

    var body: some View {
        Section {
            Toggle(
                "Own thresholds for this account",
                isOn: Binding(
                    get: { hasOwnThresholds },
                    set: { onSetOwnThresholds($0) }
                )
            )
            .accessibilityIdentifier("ownThresholdsToggle")
            .disabled(!settings.usageAlertsEnabled)

            if hasOwnThresholds {
                // The turn of the switch these rows belong to; part of their
                // identity, so a new turn never reuses a row and its editor.
                let cycle: Int = settings.ownThresholdsCycle(accountID: account.id)
                ForEach(account.provider.alertWindows, id: \.self) { window in
                    AccountThresholdRow(
                        account: account,
                        window: window,
                        cycle: cycle,
                        pair: settings.data.thresholds(for: account, window: window),
                        pendingEdits: pendingEdits,
                        onSetThresholds: onSetThresholds,
                        onError: onError
                    )
                    .id("\(window.rawValue).\(cycle)")
                    // Like the Alerts pane: its rows are not edited while
                    // Usage alerts is off, and the note below says why.
                    .disabled(!settings.usageAlertsEnabled)
                }
            }

            Text(AccountAlertsCopy.note(ownThresholds: hasOwnThresholds, provider: account.provider))
                .font(Theme.mono(12))
                .foregroundStyle(Theme.creamDim)
                .accessibilityIdentifier("ownThresholdsNote")

            if !settings.usageAlertsEnabled {
                Text("Turn on Usage alerts in General to use these thresholds.")
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.warn)
            }
        } header: {
            Text(LocalizedStringResource.settingsSidebarAlerts)
        }
    }
}

private struct AccountThresholdRow: View {
    let window: UsageWindowKind
    let pair: ThresholdPair

    @StateObject private var editor: ThresholdDraftEditor<ThresholdPair, Int>

    init(
        account: AccountRecord,
        window: UsageWindowKind,
        cycle: Int,
        pair: ThresholdPair,
        pendingEdits: PendingEditRegistry?,
        onSetThresholds: @escaping SettingsEditors.AccountThresholdsSave,
        onError: @escaping (Error) -> Void
    ) {
        self.window = window
        self.pair = pair
        _editor = StateObject(
            wrappedValue: SettingsEditors.accountThresholdRow(
                accountID: account.id,
                provider: account.provider,
                window: window,
                cycle: cycle,
                stored: pair,
                in: pendingEdits,
                save: onSetThresholds,
                onError: onError
            )
        )
    }

    var body: some View {
        ThresholdPercentRow(
            label: SettingsCopy.windowLabel(window),
            pair: pair,
            identifier: "account.\(window.rawValue)",
            editor: editor
        ) {
            EmptyView()
        }
    }
}
