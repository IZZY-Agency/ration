import AppKit
import SwiftUI

/// Settings › General › Features: the "Claude plan value" row (spec §4.1).
/// Its switch is the model's state — on means consented and granted — so
/// turning it on opens the consent sheet, and turning it off asks before it
/// deletes what Ration counted.
struct TokenBurnFeatureRow: View {
    @ObservedObject var model: TokenBurnModel
    @State private var consenting = false
    @State private var confirmingForget = false

    var body: some View {
        Toggle(isOn: Binding(
            get: { model.isEnabled },
            set: { on in
                if on { consenting = true } else { confirmingForget = true }
            }
        )) {
            Text(LocalizedStringResource.tokenBurnFeatureTitle)
        }
        .accessibilityIdentifier("featureToggle-claudePlanValue")
        .sheet(isPresented: $consenting) {
            TokenBurnConsentSheet(consent: .claudeCode) { folder in
                consenting = false
                guard let folder else { return }
                Task {
                    // The panel's own access; the model keeps one of its own.
                    defer { folder.stopAccessingSecurityScopedResource() }
                    _ = await model.enable(folder: folder)
                }
            }
        }
        .confirmationDialog(Text(LocalizedStringResource.tokenBurnForgetQuestion), isPresented: $confirmingForget) {
            Button(role: .destructive) {
                Task { _ = await model.stopAndForget() }
            } label: {
                Text(LocalizedStringResource.tokenBurnForget)
            }
        }

        Text(LocalizedStringResource.tokenBurnFeatureSummary)
            .font(Theme.mono(12))
            .foregroundStyle(Theme.creamDim)

        if model.isEnabled {
            TokenBurnStatusView(model: model, onGrantAgain: { consenting = true })
        } else if let problem = model.enableProblem {
            Text(problem == .noSignIn ? LocalizedStringResource.tokenBurnEnableNoSignIn : LocalizedStringResource.tokenBurnEnableFailed)
                .font(Theme.mono(12))
                .foregroundStyle(Theme.warn)
                .accessibilityIdentifier("tokenBurnEnableProblem")
        }
        if model.forgetFailed {
            Text(LocalizedStringResource.tokenBurnForgetFailed)
                .font(Theme.mono(12))
                .foregroundStyle(Theme.crit)
        }
    }
}

/// Settings › Features: the "Codex usage" row, the same way.
struct CodexUsageFeatureRow: View {
    @ObservedObject var model: CodexUsageModel
    @State private var consenting = false
    @State private var confirmingForget = false

    var body: some View {
        Toggle(isOn: Binding(
            get: { model.isEnabled },
            set: { on in
                if on { consenting = true } else { confirmingForget = true }
            }
        )) {
            Text(LocalizedStringResource.codexUsageFeatureTitle)
        }
        .accessibilityIdentifier("featureToggle-codexUsage")
        .sheet(isPresented: $consenting) {
            TokenBurnConsentSheet(consent: .codex) { folder in
                consenting = false
                guard let folder else { return }
                Task {
                    // The panel's own access; the model keeps one of its own.
                    defer { folder.stopAccessingSecurityScopedResource() }
                    _ = await model.enable(folder: folder)
                }
            }
        }
        .confirmationDialog(Text(LocalizedStringResource.tokenBurnForgetQuestion), isPresented: $confirmingForget) {
            Button(role: .destructive) {
                Task { _ = await model.stopAndForget() }
            } label: {
                Text(LocalizedStringResource.tokenBurnForget)
            }
        }

        Text(LocalizedStringResource.codexUsageFeatureSummary)
            .font(Theme.mono(12))
            .foregroundStyle(Theme.creamDim)

        if model.isEnabled {
            TokenBurnStatusView(model: model, onGrantAgain: { consenting = true })
        }
        if let problem = model.enableProblem {
            Text(problem == .noSessions ? LocalizedStringResource.codexUsageEnableNoSessions : LocalizedStringResource.tokenBurnEnableFailed)
                .font(Theme.mono(12))
                .foregroundStyle(Theme.warn)
                .accessibilityIdentifier("codexUsageEnableProblem")
        }
        if model.forgetFailed {
            Text(LocalizedStringResource.tokenBurnForgetFailed)
                .font(Theme.mono(12))
                .foregroundStyle(Theme.crit)
        }
    }
}

/// What is granted and how far counting got.
struct TokenBurnStatusView<Model: UsageCounting>: View {
    @ObservedObject var model: Model
    let onGrantAgain: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch model.phase {
            case .counting(let done, let total):
                Text(LocalizedStringResource.tokenBurnCounting(done, total))
                    .foregroundStyle(Theme.creamDim)
            case .grantLost:
                Text(LocalizedStringResource.tokenBurnGrantLost)
                    .foregroundStyle(Theme.warn)
                Button(action: onGrantAgain) { Text(LocalizedStringResource.tokenBurnGrantAgain) }
                    .accessibilityIdentifier("tokenBurnGrantAgain")
            case .failed:
                Text(model is CodexUsageModel ? LocalizedStringResource.codexUsageFailed : LocalizedStringResource.tokenBurnFailed)
                    .foregroundStyle(Theme.crit)
            case .ready, .off:
                EmptyView()
            }
            if let folderName = model.folderName {
                Text(LocalizedStringResource.tokenBurnFolder(folderName))
                    .foregroundStyle(Theme.creamDim)
            }
            if let countedThrough = model.countedThrough {
                Text(LocalizedStringResource.tokenBurnCountedThrough(countedThrough.formatted(date: .abbreviated, time: .shortened)))
                    .foregroundStyle(Theme.creamDim)
            }
            let unreadable = model.lastReport?.filesUnreadable ?? 0
            let malformed = model.summary?.malformedLines ?? 0
            let oversized = model.summary?.oversizedLines ?? 0
            if unreadable + malformed + oversized > 0 {
                Text(LocalizedStringResource.tokenBurnSkipped(unreadable, malformed, oversized))
                    .foregroundStyle(Theme.creamDim)
            }
            if let older = model.summary?.olderLogs, older > 0 {
                Text(LocalizedStringResource.codexUsageOlderLogs(older))
                    .foregroundStyle(Theme.warn)
            }
        }
        .font(Theme.mono(12))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tokenBurnStatus")
    }
}

/// Spec §4.1 and §10: what Ration opens, keeps and never keeps, before any
/// file is touched; then the folder picker. `onDone(nil)` on cancel.
struct TokenBurnConsentSheet: View {
    /// Whose logs, and so what the sheet says and where the panel opens.
    enum Consent {
        case claudeCode, codex

        var title: LocalizedStringResource {
            switch self {
            case .claudeCode: .tokenBurnConsentTitle
            case .codex: .codexUsageConsentTitle
            }
        }

        var paragraphs: [LocalizedStringResource] {
            switch self {
            case .claudeCode:
                [.tokenBurnConsentReads, .tokenBurnConsentKeeps, .tokenBurnConsentNever, .tokenBurnConsentSignInFile, .tokenBurnConsentLocal]
            case .codex:
                [.codexUsageConsentReads, .codexUsageConsentKeeps, .tokenBurnConsentNever, .tokenBurnConsentLocal]
            }
        }

        var panelMessage: LocalizedStringResource {
            switch self {
            case .claudeCode: .tokenBurnPanelMessage
            case .codex: .codexUsagePanelMessage
            }
        }

        /// The folder the open panel starts in.
        var folder: URL {
            let home = ClaudeCodeConfigFile.userHome
            return switch self {
            case .claudeCode: home.appending(path: ".claude/projects", directoryHint: .isDirectory)
            case .codex: home.appending(path: ".codex", directoryHint: .isDirectory)
            }
        }
    }

    let consent: Consent
    let onDone: (URL?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(consent.title)
                .font(Theme.display(17, .semibold))
            ForEach(Array(consent.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(Theme.mono(12))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button { onDone(nil) } label: { Text(LocalizedStringResource.tokenBurnConsentCancel) }
                    .keyboardShortcut(.cancelAction)
                Button { onDone(Self.chooseFolder(for: consent)) } label: { Text(LocalizedStringResource.tokenBurnConsentChoose) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("tokenBurnConsentChoose")
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    /// The open panel, pre-pointed at the tool's own folder.
    @MainActor
    static func chooseFolder(for consent: Consent) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = consent.folder
        panel.message = String(localized: consent.panelMessage)
        panel.prompt = String(localized: LocalizedStringResource.tokenBurnPanelPrompt)
        return panel.runModal() == .OK ? panel.url : nil
    }
}
