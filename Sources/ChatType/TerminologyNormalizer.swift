import Foundation
import NaturalLanguage

private final class EnglishTermVocabulary: @unchecked Sendable {
    static let shared = EnglishTermVocabulary()
    private let lock = NSLock()
    private var loaded = false
    private var embedding: NLEmbedding?

    func contains(_ word: String) -> Bool? {
        lock.withLock {
            if !loaded {
                embedding = NLEmbedding.wordEmbedding(for: .english)
                loaded = true
            }
            return embedding?.contains(word.folding(options: [.caseInsensitive, .diacriticInsensitive],
                locale: Locale(identifier: "en_US_POSIX")))
        }
    }
}

struct NormalizationResult: Sendable, Equatable {
    let text: String
    let applied: Bool
    let exactReplacementCount: Int
    let fuzzyReplacementCount: Int
}

private struct ExactRule {
    let canonical: String
    let regex: NSRegularExpression
    let sortKey: Int
    let priority: Int
    let preserveMixedCaseFromLowercaseCanonical: Bool
    var protectLiterals = false
}

private struct FuzzyRule {
    let canonical: String
    let referenceSkeletons: [String]
    let preserveMixedCaseFromLowercaseCanonical: Bool
}

private struct FuzzyCandidate {
    let canonical: String
    let distance: Int
    let similarity: Double
    let preserveMixedCaseFromLowercaseCanonical: Bool
}

private struct FuzzyPassResult {
    let text: String
    let replacementCount: Int
}

private struct IndexedTerminologyEntry: Sendable {
    let entry: TerminologyEntry
    let exactKeys: [String]
    let fuzzySkeletons: [String]
}

private struct TerminologyCandidateIndex: Sendable {
    let storageIdentity: UInt
    let sourceEntries: [TerminologyEntry]
    let terms: [IndexedTerminologyEntry]
}

/// Cheap necessary-condition gate in front of `String.contains(_:)` for terminology keys.
///
/// `String.contains(_:)` matches a contiguous run of `Character` (extended grapheme cluster)
/// values under Swift's canonical equivalence, so a positive match implies that every
/// `Character` of `key` is present in `textKey` under that same equality. `Set<Character>` uses
/// exactly that equality/hash pair, so a character-set miss can only occur where the substring
/// search would have failed as well. The gate therefore never suppresses a key that the
/// original containment check would have accepted, and it never decides a match on its own:
/// every candidate that passes the gate still runs the original `contains` call.
///
/// Empty keys carry no information, so they always fall through to the original check, which
/// keeps both original predicate shapes (`textKey.contains(key)` and
/// `!key.isEmpty && textKey.contains(key)`) exactly reproducible.
struct EntryKeyMatchGate {
    private let textKey: String
    private let textCharacters: Set<Character>
    private let textCharacterCount: Int

    init(textKey: String) {
        self.textKey = textKey
        self.textCharacters = Set(textKey)
        self.textCharacterCount = textKey.count
    }

    /// Equivalent to `textKey.contains(key)`.
    func matchesKey(_ key: String) -> Bool {
        guard !provesAbsent(key) else {
            return false
        }
        return textKey.contains(key)
    }

    /// Equivalent to `!key.isEmpty && textKey.contains(key)`.
    func matchesNonEmptyKey(_ key: String) -> Bool {
        guard !key.isEmpty else {
            return false
        }
        return matchesKey(key)
    }

    /// Returns `true` only when `key` cannot occur in `textKey` as a contiguous character run.
    private func provesAbsent(_ key: String) -> Bool {
        guard !key.isEmpty else {
            return false
        }

        var keyCharacterCount = 0
        for character in key {
            keyCharacterCount += 1
            guard textCharacters.contains(character) else {
                return true
            }
        }

        return keyCharacterCount > textCharacterCount
    }
}

private final class TerminologyCandidateIndexCache: @unchecked Sendable {
    static let shared = TerminologyCandidateIndexCache()

    private let lock = NSLock()
    private var cached: TerminologyCandidateIndex?

    func index(
        for entries: [TerminologyEntry],
        build: () -> TerminologyCandidateIndex
    ) -> TerminologyCandidateIndex {
        let storageIdentity = entries.withUnsafeBufferPointer { buffer in
            buffer.baseAddress.map { UInt(bitPattern: $0) } ?? 0
        }
        lock.lock()
        defer { lock.unlock() }

        if let cached,
           cached.storageIdentity == storageIdentity,
           cached.sourceEntries.count == entries.count {
            return cached
        }

        let index = build()
        cached = index
        return index
    }
}

private extension Character {
    var isASCIIAlphanumeric: Bool {
        unicodeScalars.count == 1
            && unicodeScalars.allSatisfy {
                $0.isASCII && CharacterSet.alphanumerics.contains($0)
            }
    }
}

struct TerminologyNormalizer: TranscriptNormalizing {
    var isKnownEnglishWord: @Sendable (String) -> Bool? = { EnglishTermVocabulary.shared.contains($0) }
    func normalize(
        text: String,
        importedEntries: [TerminologyEntry],
        hintTerms: [String]
    ) -> NormalizationResult {
        let artifactStrippedText = stripKnownTrailingArtifacts(from: text)
        let simplifiedText = simplifiedChineseText(from: artifactStrippedText)
        var output = simplifiedText
        var applied = artifactStrippedText != text || simplifiedText != artifactStrippedText

        let correctionPass = applyCorrections(text: output, entries: importedEntries)
        output = correctionPass.text
        applied = applied || correctionPass.exactReplacementCount > 0
        let correctionReplacementKeys = protectedCorrectionReplacementKeys(from: importedEntries)

        let candidateIndex = terminologyCandidateIndex(for: importedEntries)
        let exactMatchKey = looseMatchKey(for: output)
        let exactMatchGate = EntryKeyMatchGate(textKey: exactMatchKey)
        let exactCandidates = exactCandidates(
            textKey: exactMatchKey,
            gate: exactMatchGate,
            index: candidateIndex
        )
        let relevantHintTerms = exactHintCandidates(in: hintTerms, gate: exactMatchGate)

        let exactPass = applyExactRules(
            to: output,
            rules: exactRules(
                importedEntries: exactCandidates,
                hintTerms: relevantHintTerms
            ),
            protectedCanonicalKeys: correctionReplacementKeys
        )
        output = exactPass.text
        applied = applied || exactPass.replacementCount > 0

        let fuzzyCandidates = fuzzyCandidates(in: output, index: candidateIndex)
        let fuzzyPass = applyFuzzyRules(
            to: output,
            rules: fuzzyRules(from: fuzzyCandidates),
            protectedCanonicalKeys: correctionReplacementKeys,
            protectedAcronymRanges: acronymRanges(in: output, entries: exactCandidates)
        )
        output = fuzzyPass.text
        applied = applied || fuzzyPass.replacementCount > 0

        let punctuatedText = fullWidthPunctuationText(from: output)
        applied = applied || punctuatedText != output
        output = punctuatedText

        return NormalizationResult(
            text: output,
            applied: applied,
            exactReplacementCount: correctionPass.exactReplacementCount + exactPass.replacementCount,
            fuzzyReplacementCount: fuzzyPass.replacementCount
        )
    }

    /// Match against the original text, longest first. Generated output is never rematched.
    func applyCorrections(text: String, entries: [TerminologyEntry]) -> NormalizationResult {
        let protected = protectedLiteralRanges(in: text)
        var candidates: [(range: NSRange, value: String, order: Int)] = []
        for (order, rule) in correctionRules(from: entries).enumerated() {
            for match in rule.regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard !protected.contains(where: { NSIntersectionRange($0, match.range).length > 0 }),
                      let range = Range(match.range, in: text), String(text[range]) != rule.canonical else { continue }
                candidates.append((match.range, rule.canonical, order))
            }
        }
        candidates.sort {
            if $0.range.length != $1.range.length { return $0.range.length > $1.range.length }
            return $0.order < $1.order
        }
        var accepted: [(range: NSRange, value: String, order: Int)] = []
        for candidate in candidates where !accepted.contains(where: { NSIntersectionRange($0.range, candidate.range).length > 0 }) {
            accepted.append(candidate)
        }
        var output = text
        for candidate in accepted.sorted(by: { $0.range.location > $1.range.location }) {
            if let range = Range(candidate.range, in: output) { output.replaceSubrange(range, with: candidate.value) }
        }
        return NormalizationResult(text: output, applied: output != text,
            exactReplacementCount: accepted.count, fuzzyReplacementCount: 0)
    }

    private func applyExactRules(
        to text: String,
        rules: [ExactRule],
        protectedCanonicalKeys: Set<String> = []
    ) -> (text: String, replacementCount: Int) {
        var output = text
        var replacementCount = 0

        for rule in rules.sorted(by: { lhs, rhs in
            if lhs.sortKey != rhs.sortKey {
                return lhs.sortKey > rhs.sortKey
            }
            return lhs.priority > rhs.priority
        }) {
            let matches = rule.regex.matches(
                in: output,
                options: [],
                range: NSRange(output.startIndex..., in: output)
            )

            guard !matches.isEmpty else { continue }
            let protectedRanges = rule.protectLiterals ? protectedLiteralRanges(in: output) : []
            for match in matches.reversed() {
                guard !protectedRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 }),
                      let range = Range(match.range, in: output) else {
                    continue
                }

                let matchedText = String(output[range])
                guard !protectedCanonicalKeys.contains(canonicalKey(for: matchedText)) else {
                    continue
                }
                guard matchedText != rule.canonical else {
                    continue
                }
                guard !rule.preserveMixedCaseFromLowercaseCanonical
                    || !wouldDowncaseMixedCaseLatin(matchedText, to: rule.canonical) else {
                    continue
                }

                output.replaceSubrange(range, with: rule.canonical)
                replacementCount += 1
            }
        }

        return (output, replacementCount)
    }

    private func applyFuzzyRules(
        to text: String,
        rules: [FuzzyRule],
        protectedCanonicalKeys: Set<String> = [],
        protectedAcronymRanges: [NSRange] = []
    ) -> FuzzyPassResult {
        guard !rules.isEmpty else {
            return FuzzyPassResult(text: text, replacementCount: 0)
        }

        let protectedRanges = protectedLiteralRanges(in: text)
        guard
            let regex = try? NSRegularExpression(
                pattern: #"(?<![\p{Latin}0-9])([\p{Latin}0-9]+(?:[ ._-]+[\p{Latin}0-9]+){0,2})(?![\p{Latin}0-9])"#,
                options: []
            )
        else {
            return FuzzyPassResult(text: text, replacementCount: 0)
        }

        let matches = regex.matches(
            in: text,
            options: [],
            range: NSRange(text.startIndex..., in: text)
        )

        var output = text
        var replacementCount = 0

        for match in matches.reversed() {
            let candidateRange = match.range(at: 1)
            guard
                candidateRange.location != NSNotFound,
                !protectedRanges.contains(where: { NSIntersectionRange($0, candidateRange).length > 0 }),
                let range = Range(candidateRange, in: output)
            else {
                continue
            }

            let candidate = String(output[range])
            guard !protectedCanonicalKeys.contains(canonicalKey(for: candidate)) else {
                continue
            }
            guard let winner = bestFuzzyMatch(for: candidate, rules: rules) else {
                continue
            }
            if winner.distance > 0 {
                guard !protectedAcronymRanges.contains(where: { NSIntersectionRange($0, candidateRange).length > 0 }) else { continue }
                let words = candidate.components(separatedBy: CharacterSet(charactersIn: " ._-"))
                    .filter { !$0.isEmpty }
                let known = words.map(isKnownEnglishWord)
                // A missing local vocabulary narrows guessing; exact aliases and formatting still work.
                guard !known.contains(where: { $0 == nil }), !known.allSatisfy({ $0 == true }) else { continue }
            }
            guard candidate != winner.canonical else {
                continue
            }
            guard !winner.preserveMixedCaseFromLowercaseCanonical
                || !wouldDowncaseMixedCaseLatin(candidate, to: winner.canonical) else {
                continue
            }

            output.replaceSubrange(range, with: winner.canonical)
            replacementCount += 1
        }

        return FuzzyPassResult(text: output, replacementCount: replacementCount)
    }

    private func acronymRanges(in text: String, entries: [TerminologyEntry]) -> [NSRange] {
        entries.flatMap { entry -> [NSRange] in
            let term = entry.canonical
            guard (2...6).contains(term.count),
                  term.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }),
                  term.utf8.contains(where: { (65...90).contains($0) }),
                  let regex = try? NSRegularExpression(pattern: exactPattern(for: term), options: .caseInsensitive)
            else { return [] }
            return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map(\.range)
        }
    }

    private func bestFuzzyMatch(
        for candidate: String,
        rules: [FuzzyRule]
    ) -> FuzzyCandidate? {
        let candidateSkeleton = collapsedLatinSkeleton(for: candidate)
        guard candidateSkeleton.count >= 5 else {
            return nil
        }

        var bestCandidates: [FuzzyCandidate] = []

        for rule in rules {
            var bestForCanonical: FuzzyCandidate?

            for reference in rule.referenceSkeletons {
                guard abs(candidateSkeleton.count - reference.count) <= 4 else {
                    continue
                }
                let distance = damerauLevenshteinDistance(
                    Array(candidateSkeleton),
                    Array(reference)
                )
                let maxLength = max(candidateSkeleton.count, reference.count)
                guard maxLength > 0 else {
                    continue
                }

                let similarity = 1 - (Double(distance) / Double(maxLength))
                guard isAcceptedFuzzyMatch(
                    candidateSkeleton: candidateSkeleton,
                    referenceSkeleton: reference,
                    distance: distance,
                    similarity: similarity
                ) else {
                    continue
                }

                let candidateScore = FuzzyCandidate(
                    canonical: rule.canonical,
                    distance: distance,
                    similarity: similarity,
                    preserveMixedCaseFromLowercaseCanonical: rule.preserveMixedCaseFromLowercaseCanonical
                )

                if let currentBest = bestForCanonical {
                    if isBetter(candidateScore, than: currentBest) {
                        bestForCanonical = candidateScore
                    }
                } else {
                    bestForCanonical = candidateScore
                }
            }

            if let bestForCanonical {
                bestCandidates.append(bestForCanonical)
            }
        }

        let ordered = bestCandidates.sorted(by: isBetter(_:than:))
        guard let first = ordered.first else {
            return nil
        }

        if let second = ordered.dropFirst().first, !hasClearWinner(first, over: second) {
            return nil
        }

        return first
    }

    private func terminologyCandidateIndex(for entries: [TerminologyEntry]) -> TerminologyCandidateIndex {
        return TerminologyCandidateIndexCache.shared.index(
            for: entries
        ) {
            let storageIdentity = entries.withUnsafeBufferPointer { buffer in
                buffer.baseAddress.map { UInt(bitPattern: $0) } ?? 0
            }
            return TerminologyCandidateIndex(
                storageIdentity: storageIdentity,
                sourceEntries: entries,
                terms: entries
                    .filter { $0.type == .term }
                    .map { entry in
                        let terms = normalizedTerms(from: [entry.canonical] + entry.aliases)
                        return IndexedTerminologyEntry(
                            entry: entry,
                            exactKeys: Array(Set(terms.map(looseMatchKey(for:)))).filter { !$0.isEmpty },
                            fuzzySkeletons: Array(
                                Set(
                                    terms
                                        .filter { containsLatinLetters($0) }
                                        .filter { !shouldSkipFuzzyReference($0) }
                                        .map(collapsedLatinSkeleton(for:))
                                        .filter { !$0.isEmpty }
                                )
                            )
                        )
                    }
            )
        }
    }

    private func exactCandidates(
        in text: String,
        index: TerminologyCandidateIndex
    ) -> [TerminologyEntry] {
        let textKey = looseMatchKey(for: text)
        return exactCandidates(
            textKey: textKey,
            gate: EntryKeyMatchGate(textKey: textKey),
            index: index
        )
    }

    private func exactHintCandidates(in text: String, hintTerms: [String]) -> [String] {
        let textKey = looseMatchKey(for: text)
        return exactHintCandidates(in: hintTerms, gate: EntryKeyMatchGate(textKey: textKey))
    }

    private func exactCandidates(
        textKey: String,
        gate: EntryKeyMatchGate,
        index: TerminologyCandidateIndex
    ) -> [TerminologyEntry] {
        guard !textKey.isEmpty else {
            return []
        }
        return index.terms.compactMap { indexed in
            indexed.exactKeys.contains(where: gate.matchesKey) ? indexed.entry : nil
        }
    }

    private func exactHintCandidates(in hintTerms: [String], gate: EntryKeyMatchGate) -> [String] {
        normalizedTerms(from: hintTerms).filter { term in
            gate.matchesNonEmptyKey(looseMatchKey(for: term))
        }
    }

    private func fuzzyCandidates(
        in text: String,
        index: TerminologyCandidateIndex
    ) -> [TerminologyEntry] {
        let candidateLengths = fuzzyCandidateSkeletons(in: text).map(\.count)
        guard !candidateLengths.isEmpty else {
            return []
        }

        return index.terms.compactMap { indexed in
            indexed.fuzzySkeletons.contains { reference in
                candidateLengths.contains { abs($0 - reference.count) <= 4 }
            } ? indexed.entry : nil
        }
    }

    private func fuzzyCandidateSkeletons(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?<![\p{Latin}0-9])([\p{Latin}0-9]+(?:[ ._-]+[\p{Latin}0-9]+){0,2})(?![\p{Latin}0-9])"#,
            options: []
        ) else {
            return []
        }

        return regex.matches(
            in: text,
            options: [],
            range: NSRange(text.startIndex..., in: text)
        ).compactMap { match in
            guard let range = Range(match.range(at: 1), in: text) else {
                return nil
            }
            let skeleton = collapsedLatinSkeleton(for: String(text[range]))
            return skeleton.count >= 5 ? skeleton : nil
        }
    }

    private func isAcceptedFuzzyMatch(
        candidateSkeleton: String,
        referenceSkeleton: String,
        distance: Int,
        similarity: Double
    ) -> Bool {
        switch candidateSkeleton.count {
        case 0..<5:
            return false
        case 5...8:
            if similarity >= 0.72 {
                return distance <= 2
            }
        default:
            if similarity >= 0.72 {
                return distance <= 3
            }
        }

        return distance <= 4
            && similarity >= 0.60
            && candidateSkeleton.first == referenceSkeleton.first
            && commonSuffixLength(candidateSkeleton, referenceSkeleton) >= 5
    }

    private func isBetter(_ lhs: FuzzyCandidate, than rhs: FuzzyCandidate) -> Bool {
        if lhs.similarity != rhs.similarity {
            return lhs.similarity > rhs.similarity
        }
        if lhs.distance != rhs.distance {
            return lhs.distance < rhs.distance
        }
        return lhs.canonical.localizedCaseInsensitiveCompare(rhs.canonical) == .orderedAscending
    }

    private func hasClearWinner(
        _ first: FuzzyCandidate,
        over second: FuzzyCandidate
    ) -> Bool {
        if first.distance + 1 < second.distance {
            return true
        }

        return first.similarity - second.similarity >= 0.08
    }

    private func exactRules(
        importedEntries: [TerminologyEntry],
        hintTerms: [String]
    ) -> [ExactRule] {
        var rules: [ExactRule] = []

        for entry in importedEntries where entry.type == .term {
            rules.append(contentsOf: exactRules(for: entry, priority: 100))
        }

        for term in normalizedTerms(from: hintTerms) {
            if let regex = try? NSRegularExpression(
                pattern: exactPattern(for: term),
                options: [.caseInsensitive]
            ) {
                rules.append(
                    ExactRule(
                        canonical: term,
                        regex: regex,
                        sortKey: collapsedLatinSkeleton(for: term).count,
                        priority: 0,
                        preserveMixedCaseFromLowercaseCanonical: false
                    )
                )
            }
        }

        return rules
    }

    private func correctionRules(from entries: [TerminologyEntry]) -> [ExactRule] {
        entries
            .filter { $0.type == .correction }
            .flatMap { entry -> [ExactRule] in
                let replacement = entry.replacement ?? ""
                return normalizedTerms(from: [entry.original] + entry.aliases).compactMap { term in
                    guard let regex = try? NSRegularExpression(
                        pattern: correctionPattern(for: term),
                        options: [.caseInsensitive]
                    ) else {
                        return nil
                    }

                    return ExactRule(
                        canonical: replacement,
                        regex: regex,
                        sortKey: collapsedLatinSkeleton(for: term).count,
                        priority: 1_000,
                        preserveMixedCaseFromLowercaseCanonical: false,
                        protectLiterals: true
                    )
                }
            }
    }

    private func exactRules(
        for entry: TerminologyEntry,
        priority: Int
    ) -> [ExactRule] {
        var seen = Set<String>()
        var rules: [ExactRule] = []

        for term in normalizedTerms(from: [entry.canonical] + entry.aliases) {
            let key = term.lowercased()
            guard !seen.contains(key) else {
                continue
            }
            seen.insert(key)

            guard let regex = try? NSRegularExpression(
                pattern: exactPattern(for: term),
                options: [.caseInsensitive]
            ) else {
                continue
            }

            rules.append(
                ExactRule(
                    canonical: entry.canonical,
                    regex: regex,
                    sortKey: collapsedLatinSkeleton(for: term).count,
                    priority: priority,
                    preserveMixedCaseFromLowercaseCanonical: false
                )
            )
        }

        return rules
    }

    private func fuzzyRules(from entries: [TerminologyEntry]) -> [FuzzyRule] {
        entries
            .filter { $0.type == .term }
            .compactMap { entry in
            let references = normalizedTerms(from: [entry.canonical] + entry.aliases)
                .filter { containsLatinLetters($0) }
                .filter { !shouldSkipFuzzyReference($0) }
                .map(collapsedLatinSkeleton(for:))
                .filter { !$0.isEmpty }

            guard !references.isEmpty else {
                return nil
            }

            return FuzzyRule(
                canonical: entry.canonical,
                referenceSkeletons: Array(Set(references)).sorted(),
                preserveMixedCaseFromLowercaseCanonical: true
            )
        }
    }

    private func protectedCorrectionReplacementKeys(from entries: [TerminologyEntry]) -> Set<String> {
        Set(
            entries
                .filter { $0.type == .correction }
                .compactMap { entry in
                    let replacement = (entry.replacement ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return replacement.isEmpty ? nil : canonicalKey(for: replacement)
                }
        )
    }

    private func canonicalKey(for text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func shouldSkipFuzzyReference(_ term: String) -> Bool {
        let skeleton = collapsedLatinSkeleton(for: term)
        guard !skeleton.isEmpty else {
            return true
        }

        if containsHanCharacters(term), containsLatinLetters(term) {
            return true
        }

        if skeleton.count < 5, isPureLowercaseLatin(term) {
            return true
        }

        return false
    }

    private func exactPattern(for term: String) -> String {
        guard containsLatinLetters(term) else {
            return flexibleLiteralPattern(for: term)
        }

        let tokens = term
            .split(whereSeparator: { $0.isWhitespace || "._-".contains($0) })
            .map(String.init)
            .filter { !$0.isEmpty }

        let corePattern: String
        if tokens.count > 1 {
            corePattern = tokens
                .map { NSRegularExpression.escapedPattern(for: $0) }
                .joined(separator: #"(?:[\s._-]+)"#)
        } else if containsHanCharacters(term) {
            corePattern = mixedScriptLiteralPattern(for: term)
        } else {
            corePattern = NSRegularExpression.escapedPattern(for: term)
        }

        return #"(?<![A-Za-z0-9])\#(corePattern)(?![A-Za-z0-9])"#
    }

    private func correctionPattern(for term: String) -> String {
        let literal = NSRegularExpression.escapedPattern(for: term)
        let left = term.first?.isASCIIAlphanumeric == true ? #"(?<![A-Za-z0-9_])"# : ""
        let right = term.last?.isASCIIAlphanumeric == true ? #"(?![A-Za-z0-9_])"# : ""
        return left + literal + right
    }

    private func mixedScriptLiteralPattern(for term: String) -> String {
        let characters = Array(term)
        var pattern = ""

        for index in characters.indices {
            let character = characters[index]
            pattern += NSRegularExpression.escapedPattern(for: String(character))

            let nextIndex = characters.index(after: index)
            guard nextIndex < characters.endIndex else {
                continue
            }

            if allowsSeparatorBetweenMixedScripts(character, characters[nextIndex]) {
                pattern += #"(?:[\s._-]*)"#
            }
        }

        return pattern
    }

    private func allowsSeparatorBetweenMixedScripts(_ lhs: Character, _ rhs: Character) -> Bool {
        let lhsText = String(lhs)
        let rhsText = String(rhs)
        let lhsIsHan = containsHanCharacters(lhsText)
        let rhsIsHan = containsHanCharacters(rhsText)

        return (lhsIsHan && rhs.isASCIIAlphanumeric) || (lhs.isASCIIAlphanumeric && rhsIsHan)
    }

    private func flexibleLiteralPattern(for term: String) -> String {
        var pattern = ""
        for character in term {
            if character.isWhitespace {
                pattern += #"\s+"#
            } else {
                pattern += NSRegularExpression.escapedPattern(for: String(character))
            }
        }
        return pattern
    }

    private func protectedLiteralRanges(in text: String) -> [NSRange] {
        let patterns = [
            #"(?s)```.*?```|`[^`\n]*`"#,
            #"https?://[^\s,，。.!！?？;；:：\)\）\]\】]+"#,
            #"\b[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}\b"#,
            #"(?<![:/])(?:~|/)[^\s,，。.!！?？;；:：\)\）\]\】]+"#,
            #"(?<!\S)--?[A-Za-z0-9][A-Za-z0-9-]*"#,
            #"\bv?\d+(?:\.\d+){1,}\b"#,
            #"\b[A-Za-z0-9][A-Za-z0-9._-]*\.[A-Za-z0-9][A-Za-z0-9._-]*\b"#,
        ]

        let fullRange = NSRange(text.startIndex..., in: text)
        return patterns.flatMap { pattern -> [NSRange] in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
                return []
            }
            return regex.matches(in: text, options: [], range: fullRange).map(\.range)
        }
    }

    private func fullWidthPunctuationText(from text: String) -> String {
        guard containsHanCharacters(text) else {
            return text
        }

        let protectedRanges = protectedLiteralRanges(in: text)
        let characters = Array(text)
        var output = ""
        var utf16Offset = 0

        for index in characters.indices {
            let character = characters[index]
            let length = String(character).utf16.count
            defer { utf16Offset += length }

            guard !isProtected(offset: utf16Offset, in: protectedRanges) else {
                output.append(character)
                continue
            }

            output.append(
                fullWidthPunctuation(
                    for: character,
                    previous: index > characters.startIndex ? characters[characters.index(before: index)] : nil,
                    next: index < characters.index(before: characters.endIndex) ? characters[characters.index(after: index)] : nil
                ) ?? String(character)
            )
        }

        return output
    }

    private func fullWidthPunctuation(
        for character: Character,
        previous: Character?,
        next: Character?
    ) -> String? {
        switch character {
        case ",":
            if previous?.isNumber == true, next?.isNumber == true {
                return nil
            }
            return "，"
        case ".":
            if previous?.isASCIIAlphanumeric == true, next?.isASCIIAlphanumeric == true {
                return nil
            }
            return "。"
        case "?":
            return "？"
        case "!":
            return "！"
        case ":":
            if previous?.isNumber == true, next?.isNumber == true {
                return nil
            }
            return "："
        case ";":
            return "；"
        case "(":
            return "（"
        case ")":
            return "）"
        case "[":
            return "【"
        case "]":
            return "】"
        default:
            return nil
        }
    }

    private func isProtected(offset: Int, in ranges: [NSRange]) -> Bool {
        ranges.contains { range in
            NSLocationInRange(offset, range)
        }
    }

    private func simplifiedChineseText(from text: String) -> String {
        let mutableText = NSMutableString(string: text)
        let didTransform = CFStringTransform(
            mutableText,
            nil,
            "Traditional-Simplified" as CFString,
            false
        )

        guard didTransform else {
            return text
        }

        return mutableText as String
    }

    private func stripKnownTrailingArtifacts(from text: String) -> String {
        let trailingBoundaryNoise = "[\\s\u{200B}\u{200C}\u{200D}\u{FEFF}\u{2060}]*"
        let patterns = [
            "\\s*Ask Codex anything\\. @ to use plugins or use files\(trailingBoundaryNoise)$",
            "\\s*Ask Codex anything(?:\\.\\s*@ to use plugins or use files|,\\s*@ add files,\\s*/ for commands,\\s*\\$ for skills)?\(trailingBoundaryNoise)$",
            "\\s*Ask for follow-up changes(?:\\s+or(?:\\s+use)?\\s+@\\s+to\\s+tag\\s+an\\s+agent)?\(trailingBoundaryNoise)$",
        ]

        var output = text
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                continue
            }

            let fullRange = NSRange(output.startIndex..., in: output)
            output = regex.stringByReplacingMatches(
                in: output,
                options: [],
                range: fullRange,
                withTemplate: ""
            )
        }

        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizedTerms(from terms: [String]) -> [String] {
        terms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func containsLatinLetters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            scalar.isASCII && CharacterSet.letters.contains(scalar)
        }
    }

    private func containsHanCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(Int(scalar.value))
                || (0x3400...0x4DBF).contains(Int(scalar.value))
        }
    }

    private func collapsedLatinSkeleton(for text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let filteredScalars = folded.lowercased().unicodeScalars.filter { scalar in
            scalar.isASCII && CharacterSet.alphanumerics.contains(scalar)
        }
        return String(String.UnicodeScalarView(filteredScalars))
    }

    private func looseMatchKey(for text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let filteredScalars = folded.lowercased().unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && scalar != "."
                && scalar != "_"
                && scalar != "-"
        }
        return String(String.UnicodeScalarView(filteredScalars))
    }

    private func isPureLowercaseLatin(_ text: String) -> Bool {
        let latinLetters = text.unicodeScalars.filter {
            $0.isASCII && CharacterSet.letters.contains($0)
        }
        guard !latinLetters.isEmpty else {
            return false
        }

        return latinLetters.allSatisfy { CharacterSet.lowercaseLetters.contains($0) }
    }

    private func wouldDowncaseMixedCaseLatin(_ matchedText: String, to canonical: String) -> Bool {
        guard isPureLowercaseLatin(canonical) else {
            return false
        }

        return matchedText.unicodeScalars.contains {
            $0.isASCII && CharacterSet.uppercaseLetters.contains($0)
        }
    }

    private func damerauLevenshteinDistance(
        _ lhs: [Character],
        _ rhs: [Character]
    ) -> Int {
        guard !lhs.isEmpty else { return rhs.count }
        guard !rhs.isEmpty else { return lhs.count }

        var matrix = Array(
            repeating: Array(repeating: 0, count: rhs.count + 1),
            count: lhs.count + 1
        )

        for i in 0...lhs.count {
            matrix[i][0] = i
        }
        for j in 0...rhs.count {
            matrix[0][j] = j
        }

        for i in 1...lhs.count {
            for j in 1...rhs.count {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                matrix[i][j] = min(
                    matrix[i - 1][j] + 1,
                    matrix[i][j - 1] + 1,
                    matrix[i - 1][j - 1] + cost
                )

                if i > 1,
                   j > 1,
                   lhs[i - 1] == rhs[j - 2],
                   lhs[i - 2] == rhs[j - 1] {
                    matrix[i][j] = min(matrix[i][j], matrix[i - 2][j - 2] + 1)
                }
            }
        }

        return matrix[lhs.count][rhs.count]
    }

    private func commonSuffixLength(
        _ lhs: String,
        _ rhs: String
    ) -> Int {
        let lhsCharacters = Array(lhs)
        let rhsCharacters = Array(rhs)
        var count = 0
        var lhsIndex = lhsCharacters.count - 1
        var rhsIndex = rhsCharacters.count - 1

        while lhsIndex >= 0,
              rhsIndex >= 0,
              lhsCharacters[lhsIndex] == rhsCharacters[rhsIndex] {
            count += 1
            lhsIndex -= 1
            rhsIndex -= 1
        }

        return count
    }
}
