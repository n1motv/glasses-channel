import AppIntents

/// "Dis Siri, demande à Glasses Channel" (or a Shortcut the user names "Claude"): Siri asks
/// for the question through the glasses, the app sends it to the PC with a glasses photo, and
/// Siri says Claude's reply. Works with the phone locked in a pocket.
struct AskClaudeIntent: AppIntent {
    static let title: LocalizedStringResource = "Demander à Claude"
    static let description = IntentDescription("Pose une question à Claude Code sur ton ordinateur, avec une photo prise par les lunettes.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Question", requestValueDialog: IntentDialog("Quelle est ta question ?"))
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let answer = await Assistant.shared.askFromSiri(question)
        return .result(dialog: "\(answer)")
    }
}

/// Hands-free listening goes to sleep to save the glasses' battery; this starts it again.
struct WakeClaudeIntent: AppIntent {
    static let title: LocalizedStringResource = "Réveiller Claude"
    static let description = IntentDescription("Relance l'écoute mains libres des lunettes après une mise en veille.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(await Assistant.shared.wakeFromSiri())")
    }
}

struct GlassesShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskClaudeIntent(),
            phrases: [
                "Demande à \(.applicationName)",
                "Pose une question à \(.applicationName)",
            ],
            shortTitle: "Demander à Claude",
            systemImageName: "eyeglasses"
        )
        AppShortcut(
            intent: WakeClaudeIntent(),
            phrases: ["Réveille \(.applicationName)"],
            shortTitle: "Réveiller Claude",
            systemImageName: "ear"
        )
    }
}
