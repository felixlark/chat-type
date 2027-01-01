import Foundation
import NaturalLanguage

/// A narrow local safeguard, not a semantic correctness classifier. The service
/// sometimes inserts a clause break in “不要删除历史录音”. Keep ASR unchanged
/// instead of accepting a newly detached negated predicate. Do not invent the
/// missing sentence boundaries or send the material to another provider.
enum DoubaoPolishSafety {
    static func protectionReason(original: String, rewritten: String) -> String? {
        guard original != rewritten else { return nil }
        if hasDetachedNegatedPredicate(original: original, rewritten: rewritten) {
            return "豆包整理拆开了否定动作与后文，已保留识别原文。"
        }
        // Avoid turning a description into a new permission, obligation or
        // prohibition. Do not guess which homophone the speaker intended.
        if anchors(original) != anchors(rewritten) {
            return "豆包整理改动了否定、许可或要求，已保留识别原文。"
        }
        return nil
    }

    // A full fallback also discards unrelated spelling corrections. Restore
    // protected clauses verbatim. Outside them keep only an isolated Han
    // substitution that joins previously split tokens into a single word.
    // Ambiguous clause alignment, changed actions or numbers fall back intact.
    static func preservingIndependentSpelling(original: String, rewritten: String) -> String? {
        guard !hasDetachedNegatedPredicate(original: original, rewritten: rewritten),
              anchors(original) != anchors(rewritten) else { return nil }
        let source = original.split(omittingEmptySubsequences: false, whereSeparator: { ends.contains($0) })
        let output = rewritten.split(omittingEmptySubsequences: false, whereSeparator: { ends.contains($0) })
        guard source.count == output.count else { return nil }
        var accepted = ""
        var cursor = original.startIndex
        var restored = false
        for (a, b) in zip(source, output) where a != b {
            if b.contains(modal) {
                // An exact insertion, never a moved or rewritten permission.
                guard !a.contains(modal), let addition = b.firstMatch(of: modal),
                      b[..<addition.range.lowerBound] + b[addition.range.upperBound...] == a else { return nil }
                restored = true
            } else {
                guard !a.contains(modal), !a.isEmpty else { return nil }
                // A service can prepend filler in a third, otherwise identical
                // clause. Ignore that entire change, keeping the original.
                if b.hasSuffix(a) { continue }
                guard isWordRepair(String(a), String(b)) else { return nil }
                accepted += original[cursor..<a.startIndex] + b
                cursor = a.endIndex
            }
        }
        guard restored, cursor != original.startIndex else { return nil }
        accepted += original[cursor...]
        guard protectionReason(original: original, rewritten: accepted) == nil else { return nil }
        return accepted
    }

    private static func isWordRepair(_ a: String, _ b: String) -> Bool {
        guard a.count == b.count else { return false }
        let changes = zip(a.indices, b.indices).filter { a[$0] != b[$1] }
        guard changes.count == 1, let (i, j) = changes.first else { return false }
        for c in [a[i], b[j]] {
            guard c.isLetter, !c.isNumber, c.wholeNumberValue == nil,
                  !"不没勿无非别否未禁准许应能须可必得".contains(c),
                  String(c).wholeMatch(of: /\p{Han}/) != nil else { return false }
        }
        // Token boundaries alone would let unrelated actions through.
        // Require the same syllable, allowing an aspirated initial.
        func syllable(_ c: Character) -> String? {
            String(c).applyingTransform(.mandarinToLatin, reverse: false)?
                .applyingTransform(.stripDiacritics, reverse: false)
        }
        guard let x = syllable(a[i]), let y = syllable(b[j]),
              let first = x.first, let second = y.first,
              x.dropFirst() == y.dropFirst(),
              first == second || ["bp", "dt", "gk", "jq", "zc"].contains(where: {
                  $0.contains(first) && $0.contains(second)
              }) else { return false }
        let words = NLTokenizer(unit: .word)
        words.setLanguage(.simplifiedChinese)
        words.string = a
        let prior = words.tokenRange(at: i)
        words.string = b
        let revised = words.tokenRange(at: j)
        return a[prior].count == 1 && b[revised].count > a[prior].count
    }

    private static let ends: Set<Character> = ["，", ",", "。", "；", ";", "！", "!", "？", "?", "\n", "\r", "\r\n"]
    private static var modal: Regex<Substring> {
        /不可以|不允许|不应当|不必须|不能|不得|不许|不要|禁止|请勿|无需|严禁|必须|应当|可以|允许/
    }

    // Keep the entire clause, including its subject and object. A shared
    // adverb or verb prefix is not evidence that the same action was allowed.
    private static func anchors(_ text: String) -> [String] {
        return text.split(whereSeparator: { ends.contains($0) }).compactMap { clause in
            let words = String(clause.filter { !$0.isWhitespace && !$0.isPunctuation })
            return words.contains(modal) ? words : nil
        }
    }

    static func hasDetachedNegatedPredicate(original: String, rewritten: String) -> Bool {
        let negations: Set<String> = ["不要", "不能", "不得", "禁止", "不许", "请勿", "勿"]
        let breaks: Set<Character> = ["。", "；", ";", "！", "!", "？", "?", "\n", "\r"]
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = original
        tagger.setLanguage(.simplifiedChinese, range: original.startIndex..<original.endIndex)
        var tokens: [(String, NLTag?, Range<String.Index>)] = []
        tagger.enumerateTags(in: original.startIndex..<original.endIndex, unit: .word,
                             scheme: .lexicalClass, options: [.omitWhitespace]) { tag, range in
            tokens.append((String(original[range]), tag, range)); return true
        }
        for i in tokens.indices.dropLast() where negations.contains(tokens[i].0) && tokens[i + 1].1 == .verb {
            let end = tokens[i + 1].2.upperBound
            guard end < original.endIndex else { continue }
            let following = original[end...].drop(while: { $0.isWhitespace && !breaks.contains($0) })
            guard let first = following.first, !first.isPunctuation, !breaks.contains(first) else { continue }
            let predicate = String(original[tokens[i].2.lowerBound..<end])
            var search = rewritten.startIndex..<rewritten.endIndex
            while let found = rewritten.range(of: predicate, range: search) {
                let tail = rewritten[found.upperBound...].drop(while: { $0.isWhitespace && !breaks.contains($0) })
                if let first = tail.first, breaks.contains(first) { return true }
                search = found.upperBound..<rewritten.endIndex
            }
        }
        return false
    }
}
