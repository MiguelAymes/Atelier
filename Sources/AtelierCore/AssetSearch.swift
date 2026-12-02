import Foundation

public enum AssetSearch {
    /// A final unfinished term searches substrings. Whitespace completes a
    /// term: `car ` matches the word car and no longer matches cargo.
    public static func matches(_ query: String, in text: String) -> Bool {
        let haystack = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        var term = ""
        func match(_ token: String, complete: Bool) -> Bool {
            let token = token.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            if !complete { return haystack.contains(token) }
            let pattern = #"(?<![\p{L}\p{N}_])"# + NSRegularExpression.escapedPattern(for: token) + #"(?![\p{L}\p{N}_])"#
            return haystack.range(of: pattern, options: .regularExpression) != nil
        }
        for character in query {
            if character.isWhitespace {
                if !term.isEmpty && !match(term, complete: true) { return false }
                term = ""
            } else { term.append(character) }
        }
        return term.isEmpty || match(term, complete: false)
    }
}
