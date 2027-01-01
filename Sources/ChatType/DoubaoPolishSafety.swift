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

    // Keep the entire clause, including its subject and object. A shared
    // adverb or verb prefix is not evidence that the same action was allowed.
    private static func anchors(_ text: String) -> [String] {
        let ends: Set<Character> = ["，", ",", "。", "；", ";", "！", "!", "？", "?", "\n", "\r", "\r\n"]
        let modal = /不可以|不允许|不应当|不必须|不能|不得|不许|不要|禁止|请勿|无需|严禁|必须|应当|可以|允许/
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
