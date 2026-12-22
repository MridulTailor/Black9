import Foundation

enum PromptPreparationMode: String, CaseIterable, Codable, Identifiable {
    case smartExtract = "smartExtract"
    case compact = "compact"
    case full = "full"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .smartExtract: return "Smart Extract"
        case .compact: return "Compact"
        case .full: return "Full"
        }
    }

    var hint: String {
        switch self {
        case .smartExtract: return "Compacts noise + BM25 selects the most relevant sections (~1.8K tok budget)"
        case .compact: return "Strips ANSI codes, repeated lines, and blank gaps losslessly"
        case .full: return "Sends the exact pasted text untouched"
        }
    }
}

/// Zero-dependency, sub-3ms text compactor & BM25 extractive filter for huge copy-pasted inputs.
enum PromptCompactor {
    private static let defaultBudgetChars = 7_200 // ~1,800 tokens for fast prefill on Apple Silicon
    private static let targetChunkChars = 950

    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "what", "from", "are", "was", "were",
        "have", "has", "had", "how", "why", "who", "when", "where", "which", "can", "could",
        "would", "should", "will", "you", "your", "into", "about", "please", "read", "text",
        "explain", "tell", "give", "find", "show", "make", "does", "did", "not", "but", "all",
        "any", "use", "using", "based", "here", "there", "then", "than", "also", "only"
    ]

    static func prepare(
        pastedText: String,
        query: String,
        mode: PromptPreparationMode,
        maxBudgetChars: Int = defaultBudgetChars
    ) -> String {
        switch mode {
        case .full:
            return pastedText
        case .compact:
            return compactText(pastedText)
        case .smartExtract:
            return extractRelevantChunks(from: pastedText, query: query, maxBudgetChars: maxBudgetChars)
        }
    }

    static func composePrompt(
        pastedText: String,
        userQuestion: String,
        mode: PromptPreparationMode
    ) -> String {
        let trimmedQ = userQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPaste = pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPaste.isEmpty else { return trimmedQ }

        let prepared = prepare(pastedText: trimmedPaste, query: trimmedQ, mode: mode)
        if trimmedQ.isEmpty {
            return prepared
        }
        return "\(trimmedQ)\n\n<pasted_context>\n\(prepared)\n</pasted_context>"
    }

    static func formatSizeAndTokens(_ text: String) -> String {
        let bytes = text.utf8.count
        let estTokens = max(1, text.count / 4)
        let sizeStr: String
        if bytes >= 1_000_000 {
            sizeStr = String(format: "%.1f MB", Double(bytes) / 1_000_000.0)
        } else if bytes >= 1_000 {
            sizeStr = String(format: "%.1f KB", Double(bytes) / 1_000.0)
        } else {
            sizeStr = "\(bytes) B"
        }

        let tokStr: String
        if estTokens >= 1_000 {
            tokStr = String(format: "~%.1fK tok", Double(estTokens) / 1_000.0)
        } else {
            tokStr = "~\(estTokens) tok"
        }
        return "\(sizeStr) · \(tokStr)"
    }

    /// Strips ANSI escape sequences, normalizes line endings, trims trailing whitespace,
    /// collapses excess blank lines, and folds consecutive identical lines.
    static func compactText(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        let cleaned = stripANSIEscapes(raw).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = cleaned.split(separator: "\n", omittingEmptySubsequences: false)

        var output: [String] = []
        output.reserveCapacity(min(lines.count, 4096))

        var blankRun = 0
        var lastNonEmpty: String? = nil
        var repeatCount = 0

        func flushRepeats() {
            if repeatCount > 0, let prev = lastNonEmpty {
                output.append("\(prev)  [repeated \(repeatCount)x]")
                repeatCount = 0
            }
        }

        for rawLine in lines {
            let line = trimTrailingWhitespace(rawLine)
            if line.isEmpty {
                flushRepeats()
                lastNonEmpty = nil
                blankRun += 1
                if blankRun <= 1 {
                    output.append("")
                }
            } else {
                blankRun = 0
                if let prev = lastNonEmpty, prev == line {
                    repeatCount += 1
                } else {
                    flushRepeats()
                    output.append(line)
                    lastNonEmpty = line
                }
            }
        }
        flushRepeats()

        return output.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits compacted text into paragraph/line chunks and picks top-scoring chunks via BM25,
    /// preserving original order and opening context.
    static func extractRelevantChunks(
        from raw: String,
        query: String,
        maxBudgetChars: Int = defaultBudgetChars
    ) -> String {
        let compacted = compactText(raw)
        guard compacted.count > maxBudgetChars else { return compacted }

        let chunks = chunkText(compacted, targetChars: targetChunkChars)
        guard chunks.count > 1 else {
            return String(compacted.prefix(maxBudgetChars))
        }

        let queryTerms = tokenize(query, filterStopWords: true)
        var selectedIndices = Set<Int>([0])
        var usedChars = chunks[0].count

        if !queryTerms.isEmpty {
            let scores = scoreBM25(chunks: chunks, queryTerms: queryTerms)
            let ranked = (1..<chunks.count).sorted { a, b in
                if scores[a] == scores[b] { return a < b }
                return scores[a] > scores[b]
            }

            if let top = ranked.first, scores[top] > 0 {
                for idx in ranked where scores[idx] > 0 {
                    let nextCost = usedChars + chunks[idx].count + 40
                    if nextCost <= maxBudgetChars {
                        selectedIndices.insert(idx)
                        usedChars = nextCost
                    }
                }
            }
        }

        // If query is empty/generic (e.g. "summarize") or had 0 lexical hits, sample evenly across document
        if selectedIndices.count == 1 && chunks.count > 1 {
            let step = max(1, chunks.count / max(2, maxBudgetChars / targetChunkChars))
            var idx = step
            while idx < chunks.count {
                let nextCost = usedChars + chunks[idx].count + 40
                if nextCost <= maxBudgetChars {
                    selectedIndices.insert(idx)
                    usedChars = nextCost
                }
                idx += step
            }
            if !selectedIndices.contains(chunks.count - 1) && usedChars + chunks[chunks.count - 1].count + 40 <= maxBudgetChars + 400 {
                selectedIndices.insert(chunks.count - 1)
            }
        }

        let ordered = selectedIndices.sorted()
        var parts: [String] = []
        var prevIdx: Int? = nil
        for idx in ordered {
            if let prev = prevIdx, idx > prev + 1 {
                parts.append("[... \(idx - prev - 1) omitted section(s) ...]")
            }
            parts.append(chunks[idx])
            prevIdx = idx
        }
        if let last = ordered.last, last < chunks.count - 1 {
            parts.append("[... \(chunks.count - 1 - last) trailing section(s) omitted ...]")
        }
        return parts.joined(separator: "\n\n")
    }

    // MARK: - Helpers

    private static func stripANSIEscapes(_ text: String) -> String {
        guard text.contains("\u{1B}") else { return text }
        var result = String()
        result.reserveCapacity(text.count)
        var i = text.startIndex
        while i < text.endIndex {
            let ch = text[i]
            if ch == "\u{1B}" {
                let next = text.index(after: i)
                if next < text.endIndex, text[next] == "[" {
                    var cur = text.index(after: next)
                    while cur < text.endIndex {
                        let byte = text[cur].asciiValue ?? 0
                        cur = text.index(after: cur)
                        if (0x40...0x7E).contains(byte) { break }
                    }
                    i = cur
                    continue
                }
            }
            result.append(ch)
            i = text.index(after: i)
        }
        return result
    }

    private static func trimTrailingWhitespace(_ slice: Substring) -> String {
        var end = slice.endIndex
        while end > slice.startIndex {
            let prev = slice.index(before: end)
            let ch = slice[prev]
            if ch == " " || ch == "\t" {
                end = prev
            } else {
                break
            }
        }
        return String(slice[..<end])
    }

    private static func chunkText(_ text: String, targetChars: Int) -> [String] {
        let paragraphs = text.components(separatedBy: "\n\n")
        var chunks: [String] = []
        var current = ""

        func flushCurrent() {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { chunks.append(trimmed) }
            current = ""
        }

        for para in paragraphs {
            if para.count > targetChars * 2 {
                flushCurrent()
                let lines = para.split(separator: "\n", omittingEmptySubsequences: false)
                for line in lines {
                    if current.count + line.count + 1 > targetChars && !current.isEmpty {
                        flushCurrent()
                    }
                    current.append(current.isEmpty ? String(line) : "\n" + String(line))
                }
                flushCurrent()
                continue
            }

            if current.count + para.count + 2 > targetChars && !current.isEmpty {
                flushCurrent()
            }
            current.append(current.isEmpty ? para : "\n\n" + para)
        }
        flushCurrent()
        return chunks
    }

    private static func tokenize(_ text: String, filterStopWords: Bool) -> [String] {
        var tokens: [String] = []
        var word = ""
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber || ch == "_" {
                word.append(ch)
            } else if !word.isEmpty {
                if word.count >= 2 && (!filterStopWords || !stopWords.contains(word)) {
                    tokens.append(word)
                }
                word = ""
            }
        }
        if !word.isEmpty && word.count >= 2 && (!filterStopWords || !stopWords.contains(word)) {
            tokens.append(word)
        }
        return tokens
    }

    private static func scoreBM25(chunks: [String], queryTerms: [String]) -> [Double] {
        let k1 = 1.5
        let b = 0.75
        let uniqueQuery = Array(Set(queryTerms))
        let n = Double(chunks.count)

        var chunkTFs: [[String: Int]] = []
        var chunkLengths: [Double] = []
        var docFreq: [String: Int] = [:]

        chunkTFs.reserveCapacity(chunks.count)
        chunkLengths.reserveCapacity(chunks.count)

        var totalLen = 0.0
        for chunk in chunks {
            let toks = tokenize(chunk, filterStopWords: false)
            chunkLengths.append(Double(toks.count))
            totalLen += Double(toks.count)
            var tf: [String: Int] = [:]
            for t in toks { tf[t, default: 0] += 1 }
            for q in uniqueQuery where tf[q] != nil {
                docFreq[q, default: 0] += 1
            }
            chunkTFs.append(tf)
        }

        let avgLen = max(1.0, totalLen / max(1.0, n))
        var scores = [Double](repeating: 0.0, count: chunks.count)

        for i in 0..<chunks.count {
            let dl = chunkLengths[i]
            let tfMap = chunkTFs[i]
            var s = 0.0
            for q in uniqueQuery {
                guard let tf = tfMap[q], let df = docFreq[q], tf > 0 else { continue }
                let idf = log(1.0 + (n - Double(df) + 0.5) / (Double(df) + 0.5))
                let tfD = Double(tf)
                let denom = tfD + k1 * (1.0 - b + b * (dl / avgLen))
                s += idf * ((tfD * (k1 + 1.0)) / denom)
            }
            scores[i] = s
        }
        return scores
    }
}
