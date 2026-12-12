import Foundation

/// Decides, from what the glasses transcribe all day, what is meant for Claude.
enum WakeWord {
    /// "Claude" and the ways speech recognition mangles it.
    private static let names: Set<String> = ["claude", "claud", "claudes", "clode", "clod", "glaude", "klaud", "cloud"]
    private static let greetings: Set<String> = ["he", "hey", "eh", "ok", "okay", "dis", "salut", "bonjour", "bonsoir", "hi"]

    /// What was asked: "Claude, quelle heure est-il ?" or "Quelle heure est-il, Claude ?".
    /// Empty when only the name was said; nil when the sentence is not for Claude
    /// ("mon ami Claude est parti").
    static func question(in text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        for (i, word) in words.enumerated() {
            let name = plain(word)
            guard names.contains(name) else { continue }
            var before = words[..<i]
            let after = clean(words[(i + 1)...])
            let greeted = before.last.map { greetings.contains(plain($0)) } ?? false
            let startsPhrase = before.isEmpty || greeted || ".?!,".contains(before.last?.last ?? " ")
            // "... dans le cloud" ends many sentences that are not for Claude.
            guard startsPhrase || (after.isEmpty && name != "cloud") else { continue }
            if !after.isEmpty { return after }
            if greeted { before = before.dropLast() }
            return clean(before)
        }
        return nil
    }

    /// Whether the question is about what the user sees. Starting the camera takes seconds,
    /// so other questions go without a photo.
    /// shortcut: a keyword list, let Claude ask for the photo itself if it misses too often.
    static func wantsPhoto(_ question: String) -> Bool {
        let text = " " + question.split { !$0.isLetter }.map { plain(String($0)) }.joined(separator: " ") + " "
        return [" regarde", " vois ", " voit ", " voir ", " devant ", " lis ", " lire ", " photo", " image ", " decri",
                " ecrit ", " tradui", " couleur", " quoi ca ", " que c est ", " look", " see ", " read ", " what s this ",
                " what is this ", " what s that ", " what is that ", " translate "].contains { text.contains($0) }
    }

    /// True when the glasses' microphone picked up Claude's own voice. Short phrases never
    /// count: "oui" is a real answer to "Oui ou non ?".
    static func isEcho(_ heard: String, of spoken: String) -> Bool {
        func words(_ s: String) -> [String] { s.split { !$0.isLetter }.map { plain(String($0)) } }
        let heardWords = words(heard)
        guard heardWords.count >= 3 else { return false }
        let spokenWords = Set(words(spoken))
        return Double(heardWords.filter(spokenWords.contains).count) / Double(heardWords.count) >= 0.6
    }

    private static func plain(_ word: String) -> String {
        word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().filter(\.isLetter)
    }

    private static func clean(_ words: ArraySlice<String>) -> String {
        let text = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;:.!-"))
        return text.contains { $0.isLetter || $0.isNumber } ? text : ""
    }
}
