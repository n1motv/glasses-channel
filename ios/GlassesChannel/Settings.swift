import Foundation
import Security

/// What the user types once: the PC's address and token, plus a few preferences.
/// The token lives in the Keychain; everything else in UserDefaults.
@MainActor
final class Settings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var serverURL: String { didSet { defaults.set(serverURL, forKey: "serverURL") } }
    @Published var token: String { didSet { Keychain.write(token, account: "token") } }
    @Published var brain: Brain { didSet { defaults.set(brain.rawValue, forKey: "brain") } }
    @Published var apiKey: String { didSet { Keychain.write(apiKey, account: "anthropic-api-key") } }
    @Published var model: ClaudeAPI.Model { didSet { defaults.set(model.rawValue, forKey: "model") } }
    @Published var sendPhoto: Bool { didSet { defaults.set(sendPhoto, forKey: "sendPhoto") } }
    @Published var continuousListening: Bool { didSet { defaults.set(continuousListening, forKey: "continuousListening") } }
    /// Listen through the glasses all the time and answer to "Claude, …".
    @Published var handsFree: Bool { didSet { defaults.set(handsFree, forKey: "handsFree") } }
    /// Minutes without a question before the glasses stop listening, to save their battery. 0 = never.
    @Published var standbyMinutes: Int { didSet { defaults.set(standbyMinutes, forKey: "standbyMinutes") } }
    @Published var language: String { didSet { defaults.set(language, forKey: "language") } }
    /// An AVSpeechSynthesisVoice identifier; empty = the best voice installed for `language`.
    @Published var voiceID: String { didSet { defaults.set(voiceID, forKey: "voiceID") } }
    @Published var source: PhotoSource { didSet { defaults.set(source.rawValue, forKey: "source") } }

    struct Language: Identifiable {
        let id: String
        let name: String
    }

    static let languages: [Language] = [
        Language(id: "fr-CA", name: "Français (Canada)"),
        Language(id: "fr-FR", name: "Français (France)"),
        Language(id: "en-CA", name: "English (Canada)"),
        Language(id: "en-US", name: "English (US)"),
    ]

    init() {
        serverURL = defaults.string(forKey: "serverURL") ?? ""
        token = Keychain.read(account: "token") ?? ""
        brain = Brain(rawValue: defaults.string(forKey: "brain") ?? "") ?? .computer
        apiKey = Keychain.read(account: "anthropic-api-key") ?? ""
        model = ClaudeAPI.Model(rawValue: defaults.string(forKey: "model") ?? "") ?? .haiku
        standbyMinutes = defaults.object(forKey: "standbyMinutes") as? Int ?? 15
        sendPhoto = defaults.object(forKey: "sendPhoto") as? Bool ?? true
        continuousListening = defaults.bool(forKey: "continuousListening")
        handsFree = defaults.bool(forKey: "handsFree")
        language = defaults.string(forKey: "language") ?? "fr-CA"
        voiceID = defaults.string(forKey: "voiceID") ?? ""
        source = PhotoSource(rawValue: defaults.string(forKey: "source") ?? "") ?? .glasses
    }

    var url: URL? { Self.parseServerURL(serverURL) }

    /// A wss:// (or ws:// for local tests) URL with a host, or nil.
    nonisolated static func parseServerURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: trimmed), let scheme = u.scheme?.lowercased(), ["wss", "ws"].contains(scheme),
              let host = u.host, !host.isEmpty
        else { return nil }
        return u
    }

    var isComplete: Bool { url != nil && !token.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Claude can be asked something.
    var isReady: Bool {
        switch brain {
        case .computer: return isComplete
        case .api: return !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    static var buildDescription: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let sha = info["GlassesGitSHA"] as? String ?? "?"
        return "\(version) (\(sha))"
    }
}

enum Brain: String, CaseIterable, Identifiable {
    case computer, api
    var id: String { rawValue }
    var label: String { self == .computer ? "Mon ordinateur" : "Clé API (sans ordinateur)" }
}

enum PhotoSource: String, CaseIterable, Identifiable {
    case glasses, phone, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .glasses: return "Lunettes"
        case .phone: return "Téléphone"
        case .none: return "Aucune"
        }
    }
}

enum Keychain {
    private static let service = "glasses-channel"

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
