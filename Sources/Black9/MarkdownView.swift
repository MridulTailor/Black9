import AppKit
import SwiftUI

enum MarkdownBlock: Identifiable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case listItem(id: Int, indent: Int, marker: ListMarker, text: String)
    case blockquote(id: Int, text: String)
    case code(id: Int, language: String, content: String)
    case table(id: Int, headers: [String], rows: [[String]])
    case mathBlock(id: Int, latex: String)
    case divider(id: Int)

    enum ListMarker: Equatable {
        case bullet
        case ordered(String)
        case checkbox(checked: Bool)
    }

    var id: Int {
        switch self {
        case .heading(let id, _, _): return id
        case .paragraph(let id, _): return id
        case .listItem(let id, _, _, _): return id
        case .blockquote(let id, _): return id
        case .code(let id, _, _): return id
        case .table(let id, _, _): return id
        case .mathBlock(let id, _): return id
        case .divider(let id): return id
        }
    }
}

/// Zero-dependency, fast native SwiftUI Markdown renderer (headings, lists, checkboxes,
/// blockquotes, horizontal rules, tables, fenced code blocks, and inline styling).
/// Runs in a single O(N) pass with no WebView or DOM overhead.
struct FastMarkdownView: View {
    let text: String

    private var blocks: [MarkdownBlock] {
        MarkdownParser.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(blocks) { block in
                switch block {
                case .heading(_, let level, let headingText):
                    HeadingBlock(level: level, text: headingText)
                        .padding(.top, level <= 2 ? 6 : 4)
                        .padding(.bottom, 1)

                case .paragraph(_, let prose):
                    InlineMarkdownText(prose)

                case .listItem(_, let indent, let marker, let itemText):
                    ListItemBlock(indent: indent, marker: marker, text: itemText)

                case .blockquote(_, let quoteText):
                    BlockquoteView(text: quoteText)

                case .code(_, let lang, let code):
                    CodeBlockView(language: lang, code: code)
                        .padding(.vertical, 2)

                case .table(_, let headers, let rows):
                    MarkdownTableView(headers: headers, rows: rows)
                        .padding(.vertical, 2)

                case .mathBlock(_, let latex):
                    MathBlockView(latex: latex)
                        .padding(.vertical, 3)

                case .divider:
                    Divider()
                        .padding(.vertical, 4)
                }
            }
        }
    }
}

// MARK: - Parser (internal for unit testing)

enum MarkdownParser {
    static func parse(_ input: String) -> [MarkdownBlock] {
        guard !input.isEmpty else { return [] }
        let lines = input.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [MarkdownBlock] = []
        var nextID = 0
        var i = 0

        func add(_ block: MarkdownBlock) {
            blocks.append(block)
            nextID += 1
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 1. Fenced code block
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let innerTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    if innerTrimmed.hasPrefix("```") {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                add(.code(id: nextID, language: lang, content: codeLines.joined(separator: "\n")))
                continue
            }

            // 2. Blank line
            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 3. Display Math Block ($$ ... $$ or \[ ... \])
            if trimmed.hasPrefix("$$") || trimmed.hasPrefix("\\[") {
                let isBracket = trimmed.hasPrefix("\\[")
                let openDelim = isBracket ? "\\[" : "$$"
                let closeDelim = isBracket ? "\\]" : "$$"
                let afterOpen = String(trimmed.dropFirst(openDelim.count))

                if let closeRange = afterOpen.range(of: closeDelim), !afterOpen.isEmpty {
                    let inner = String(afterOpen[..<closeRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    add(.mathBlock(id: nextID, latex: inner))
                    i += 1
                    continue
                }

                var mathLines: [String] = []
                if !afterOpen.trimmingCharacters(in: .whitespaces).isEmpty {
                    mathLines.append(afterOpen)
                }
                i += 1
                while i < lines.count {
                    let cur = lines[i]
                    if let closeRange = cur.range(of: closeDelim) {
                        let head = String(cur[..<closeRange.lowerBound])
                        if !head.trimmingCharacters(in: .whitespaces).isEmpty {
                            mathLines.append(head)
                        }
                        i += 1
                        break
                    }
                    mathLines.append(cur)
                    i += 1
                }
                add(.mathBlock(id: nextID, latex: mathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
                continue
            }

            // 4. Horizontal rule (---, ***, ___)
            if isHorizontalRule(trimmed) {
                add(.divider(id: nextID))
                i += 1
                continue
            }

            // 4. ATX Heading (# ... ######)
            if let (level, headingText) = parseHeading(trimmed) {
                add(.heading(id: nextID, level: level, text: headingText))
                i += 1
                continue
            }

            // 5. Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var content = String(t.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    i += 1
                }
                add(.blockquote(id: nextID, text: quoteLines.joined(separator: "\n")))
                continue
            }

            // 6. Markdown Table (header row + |---|---| separator)
            if i + 1 < lines.count,
               trimmed.contains("|"),
               isTableSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                let headers = splitTableRow(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !rowTrimmed.isEmpty, rowTrimmed.contains("|"), !isTableSeparator(rowTrimmed) else { break }
                    rows.append(splitTableRow(rowTrimmed))
                    i += 1
                }
                add(.table(id: nextID, headers: headers, rows: rows))
                continue
            }

            // 7. List Item (bullet, checkbox, or ordered)
            if let (indent, marker, itemText) = parseListItem(line) {
                add(.listItem(id: nextID, indent: indent, marker: marker, text: itemText))
                i += 1
                continue
            }

            // 8. Paragraph (accumulate consecutive plain lines)
            var paraLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let nextLine = lines[i]
                let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty ||
                    nextTrimmed.hasPrefix("```") ||
                    nextTrimmed.hasPrefix("$$") ||
                    nextTrimmed.hasPrefix("\\[") ||
                    nextTrimmed.hasPrefix(">") ||
                    isHorizontalRule(nextTrimmed) ||
                    parseHeading(nextTrimmed) != nil ||
                    parseListItem(nextLine) != nil {
                    break
                }
                if i + 1 < lines.count,
                   nextTrimmed.contains("|"),
                   isTableSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                    break
                }
                paraLines.append(nextTrimmed)
                i += 1
            }
            add(.paragraph(id: nextID, text: paraLines.joined(separator: " ")))
        }

        return blocks
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let noSpaces = trimmed.replacingOccurrences(of: " ", with: "")
        guard noSpaces.count >= 3 else { return false }
        return noSpaces.allSatisfy({ $0 == "-" }) ||
               noSpaces.allSatisfy({ $0 == "*" }) ||
               noSpaces.allSatisfy({ $0 == "_" })
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let title = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
        return (hashes, title)
    }

    private static func parseListItem(_ line: String) -> (Int, MarkdownBlock.ListMarker, String)? {
        var leadingSpaces = 0
        for ch in line {
            if ch == " " { leadingSpaces += 1 }
            else if ch == "\t" { leadingSpaces += 2 }
            else { break }
        }
        let indentLevel = leadingSpaces / 2
        let trimmed = String(line.drop(while: { $0 == " " || $0 == "\t" }))

        // Bullet list: "* ", "- ", "+ "
        if let first = trimmed.first, (first == "*" || first == "-" || first == "+"),
           trimmed.dropFirst().first == " " {
            let body = String(trimmed.dropFirst(2))
            if body.hasPrefix("[ ] ") {
                return (indentLevel, .checkbox(checked: false), String(body.dropFirst(4)))
            } else if body.hasPrefix("[x] ") || body.hasPrefix("[X] ") {
                return (indentLevel, .checkbox(checked: true), String(body.dropFirst(4)))
            }
            return (indentLevel, .bullet, body)
        }

        // Ordered list: "1. ", "12. "
        if let dotIndex = trimmed.firstIndex(of: ".") {
            let prefix = trimmed[..<dotIndex]
            if !prefix.isEmpty, prefix.allSatisfy(\.isNumber) {
                let afterDot = trimmed.index(after: dotIndex)
                if afterDot < trimmed.endIndex, trimmed[afterDot] == " " {
                    let bodyStart = trimmed.index(after: afterDot)
                    return (indentLevel, .ordered(String(prefix)), String(trimmed[bodyStart...]))
                }
            }
        }

        return nil
    }

    private static func isTableSeparator(_ trimmed: String) -> Bool {
        guard trimmed.contains("|"), trimmed.contains("-") else { return false }
        let stripped = trimmed.replacingOccurrences(of: "|", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: " ", with: "")
        return stripped.isEmpty
    }

    private static func splitTableRow(_ trimmed: String) -> [String] {
        var s = trimmed
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

// MARK: - Native LaTeX Math Renderer (Zero WebView)

enum MathFormatter {
    private static let symbolMap: [(String, String)] = [
        ("\\rightarrow", "→"), ("\\leftarrow", "←"), ("\\leftrightarrow", "↔"),
        ("\\Rightarrow", "⇒"), ("\\Leftarrow", "⇐"), ("\\Leftrightarrow", "⇔"),
        ("\\mapsto", "↦"), ("\\approx", "≈"), ("\\equiv", "≡"),
        ("\\neq", "≠"), ("\\ne", "≠"), ("\\leq", "≤"), ("\\le", "≤"),
        ("\\geq", "≥"), ("\\ge", "≥"), ("\\times", "×"), ("\\cdot", "·"),
        ("\\div", "÷"), ("\\pm", "±"), ("\\mp", "∓"), ("\\infty", "∞"),
        ("\\partial", "∂"), ("\\nabla", "∇"), ("\\sum", "∑"), ("\\prod", "∏"),
        ("\\int", "∫"), ("\\oint", "∮"), ("\\forall", "∀"), ("\\exists", "∃"),
        ("\\in", "∈"), ("\\notin", "∉"), ("\\subset", "⊂"), ("\\subseteq", "⊆"),
        ("\\cup", "∪"), ("\\cap", "∩"), ("\\land", "∧"), ("\\lor", "∨"),
        ("\\neg", "¬"), ("\\degree", "°"), ("\\circ", "∘"), ("\\ldots", "…"),
        ("\\cdots", "⋯"), ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"),
        ("\\delta", "δ"), ("\\epsilon", "ε"), ("\\varepsilon", "ε"), ("\\zeta", "ζ"),
        ("\\eta", "η"), ("\\theta", "θ"), ("\\iota", "ι"), ("\\kappa", "κ"),
        ("\\lambda", "λ"), ("\\mu", "μ"), ("\\nu", "ν"), ("\\xi", "ξ"),
        ("\\pi", "π"), ("\\rho", "ρ"), ("\\sigma", "σ"), ("\\tau", "τ"),
        ("\\upsilon", "υ"), ("\\phi", "φ"), ("\\varphi", "φ"), ("\\chi", "χ"),
        ("\\psi", "ψ"), ("\\omega", "ω"), ("\\Gamma", "Γ"), ("\\Delta", "Δ"),
        ("\\Theta", "Θ"), ("\\Lambda", "Λ"), ("\\Xi", "Ξ"), ("\\Pi", "Π"),
        ("\\Sigma", "Σ"), ("\\Phi", "Φ"), ("\\Psi", "Ψ"), ("\\Omega", "Ω"),
        ("\\quad", "  "), ("\\qquad", "    "), ("\\,", " "), ("\\;", " "), ("\\!", ""),
        ("\\%", "%"), ("\\$", "$"), ("\\left", ""), ("\\right", "")
    ]

    private static let superscriptChars: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
        "n": "ⁿ", "i": "ⁱ", "x": "ˣ", "y": "ʸ"
    ]

    private static let subscriptChars: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ",
        "n": "ₙ", "m": "ₘ", "x": "ₓ"
    ]

    /// Replaces `$...$` and `\(...\)` inline math outside backtick code spans with clean Unicode math.
    static func formatInlineMath(in text: String) -> String {
        guard text.contains("$") || text.contains("\\(") else { return text }
        let chars = Array(text)
        var out = ""
        var i = 0
        var inInlineCode = false

        while i < chars.count {
            if chars[i] == "`" {
                inInlineCode.toggle()
                out.append(chars[i])
                i += 1
                continue
            }

            if !inInlineCode {
                // \( ... \)
                if i + 1 < chars.count && chars[i] == "\\" && chars[i + 1] == "(" {
                    if let end = findClosing(chars, from: i + 2, token: ["\\", ")"]) {
                        let inner = String(chars[(i + 2)..<end])
                        out.append(latexToReadable(inner))
                        i = end + 2
                        continue
                    }
                }

                // $$ ... $$ inline
                if i + 1 < chars.count && chars[i] == "$" && chars[i + 1] == "$" {
                    if let end = findClosing(chars, from: i + 2, token: ["$", "$"]) {
                        let inner = String(chars[(i + 2)..<end])
                        out.append(latexToReadable(inner))
                        i = end + 2
                        continue
                    }
                }

                // $ ... $
                if chars[i] == "$" {
                    if let end = findNextUnescapedDollar(chars, from: i + 1) {
                        let inner = String(chars[(i + 1)..<end])
                        if looksLikeMath(inner) {
                            out.append(latexToReadable(inner))
                            i = end + 1
                            continue
                        }
                    }
                }
            }

            out.append(chars[i])
            i += 1
        }
        return out
    }

    /// Converts a raw LaTeX expression to an AttributedString using native baselineOffset
    /// for superscripts/subscripts (avoids macOS font-fallback spacing gaps like `¹⁰ ⁸`).
    static func buildMathAttributedString(
        _ raw: String,
        baseSize: CGFloat = 14,
        design: Font.Design = .serif
    ) -> AttributedString {
        let normalized = normalizeLatexKeepScriptMarkers(raw)
        return renderScriptsAttributed(normalized, baseSize: baseSize, design: design)
    }

    static func normalizeLatexKeepScriptMarkers(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        for cmd in ["\\text", "\\mathrm", "\\mathbf", "\\mathit", "\\operatorname"] {
            s = replaceSingleArgCommand(s, command: cmd) { $0 }
        }

        s = replaceSingleArgCommand(s, command: "\\sqrt") { inner in
            let trimmed = inner.trimmingCharacters(in: .whitespaces)
            let isSimple = trimmed.allSatisfy { $0.isLetter || $0.isNumber }
            return isSimple ? "√\(trimmed)" : "√(\(trimmed))"
        }

        s = replaceFrac(s)

        for (cmd, uni) in symbolMap.sorted(by: { $0.0.count > $1.0.count }) {
            s = s.replacingOccurrences(of: cmd, with: uni)
        }

        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func renderScriptsAttributed(
        _ input: String,
        baseSize: CGFloat,
        design: Font.Design
    ) -> AttributedString {
        let chars = Array(input)
        var result = AttributedString()
        var plainBuffer = ""
        let baseFont = Font.system(size: baseSize, design: design)
        let scriptFont = Font.system(size: max(9, (baseSize * 0.72).rounded()), design: design)

        func flushPlain() {
            guard !plainBuffer.isEmpty else { return }
            var seg = AttributedString(plainBuffer)
            seg.font = baseFont
            result.append(seg)
            plainBuffer.removeAll(keepingCapacity: true)
        }

        var i = 0
        while i < chars.count {
            let c = chars[i]
            if (c == "^" || c == "_") && i + 1 < chars.count {
                let isSuper = (c == "^")
                let offset: CGFloat = isSuper ? baseSize * 0.34 : -baseSize * 0.20

                if chars[i + 1] == "{", let (group, endIdx) = readBraceGroup(chars, at: i + 1) {
                    flushPlain()
                    let cleaned = group.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
                    var seg = AttributedString(cleaned)
                    seg.font = scriptFont
                    seg.baselineOffset = offset
                    result.append(seg)
                    i = endIdx
                    continue
                } else if chars[i + 1].isLetter || chars[i + 1].isNumber {
                    // Single token (or consecutive digits for ^108 without braces)
                    flushPlain()
                    var endIdx = i + 2
                    if chars[i + 1].isNumber {
                        while endIdx < chars.count && chars[endIdx].isNumber {
                            endIdx += 1
                        }
                    }
                    let token = String(chars[(i + 1)..<endIdx])
                    var seg = AttributedString(token)
                    seg.font = scriptFont
                    seg.baselineOffset = offset
                    result.append(seg)
                    i = endIdx
                    continue
                }
            } else if c == "{" || c == "}" {
                i += 1
                continue
            }
            plainBuffer.append(c)
            i += 1
        }
        flushPlain()
        return result
    }

    /// Splits prose into markdown chunks and inline math chunks so math renders with native baselineOffset.
    static func splitInlineMathSegments(in text: String) -> [(isMath: Bool, text: String)] {
        guard text.contains("$") || text.contains("\\(") else { return [(false, text)] }
        let chars = Array(text)
        var segments: [(Bool, String)] = []
        var buffer = ""
        var i = 0
        var inInlineCode = false

        func flushProse() {
            if !buffer.isEmpty {
                segments.append((false, buffer))
                buffer.removeAll(keepingCapacity: true)
            }
        }

        while i < chars.count {
            if chars[i] == "`" {
                inInlineCode.toggle()
                buffer.append(chars[i])
                i += 1
                continue
            }

            if !inInlineCode {
                if i + 1 < chars.count && chars[i] == "\\" && chars[i + 1] == "(" {
                    if let end = findClosing(chars, from: i + 2, token: ["\\", ")"]) {
                        flushProse()
                        segments.append((true, String(chars[(i + 2)..<end])))
                        i = end + 2
                        continue
                    }
                }

                if i + 1 < chars.count && chars[i] == "$" && chars[i + 1] == "$" {
                    if let end = findClosing(chars, from: i + 2, token: ["$", "$"]) {
                        flushProse()
                        segments.append((true, String(chars[(i + 2)..<end])))
                        i = end + 2
                        continue
                    }
                }

                if chars[i] == "$" {
                    if let end = findNextUnescapedDollar(chars, from: i + 1) {
                        let inner = String(chars[(i + 1)..<end])
                        if looksLikeMath(inner) {
                            flushProse()
                            segments.append((true, inner))
                            i = end + 1
                            continue
                        }
                    }
                }
            }

            buffer.append(chars[i])
            i += 1
        }
        flushProse()
        return segments
    }

    static func latexToReadable(_ raw: String) -> String {
        var s = normalizeLatexKeepScriptMarkers(raw)

        // Superscripts & subscripts (^{10}, ^2, _{i})
        s = applyScripts(s, trigger: "^", map: superscriptChars, fallbackPrefix: "^")
        s = applyScripts(s, trigger: "_", map: subscriptChars, fallbackPrefix: "_")

        // Clean leftover braces & excessive spaces
        s = s.replacingOccurrences(of: "{", with: "")
            .replacingOccurrences(of: "}", with: "")
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits a top-level `\frac{num}{den}` if the entire expression is a single fraction (for stacked display).
    static func extractTopLevelFraction(_ raw: String) -> (numerator: String, denominator: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("\\frac") else { return nil }
        let chars = Array(trimmed)
        var idx = "\\frac".count
        while idx < chars.count && chars[idx].isWhitespace { idx += 1 }
        guard let (num, nextIdx) = readBraceGroup(chars, at: idx) else { return nil }
        var idx2 = nextIdx
        while idx2 < chars.count && chars[idx2].isWhitespace { idx2 += 1 }
        guard let (den, endIdx) = readBraceGroup(chars, at: idx2), endIdx == chars.count else { return nil }
        return (num, den)
    }

    private static func looksLikeMath(_ inner: String) -> Bool {
        let t = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        // Guard against currency ranges like "$50 and $100"
        if let first = t.first, first.isNumber,
           !t.contains("\\"), !t.contains("^"), !t.contains("_"), !t.contains("=") {
            if t.rangeOfCharacter(from: .letters) != nil {
                return false
            }
        }
        return t.contains("\\") || t.contains("^") || t.contains("_") ||
               t.contains("{") || t.contains("=") || t.contains("+") ||
               t.contains("*") || t.contains("/") || t.count <= 12
    }

    private static func findClosing(_ chars: [Character], from start: Int, token: [Character]) -> Int? {
        var i = start
        while i + token.count <= chars.count {
            if Array(chars[i..<(i + token.count)]) == token {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func findNextUnescapedDollar(_ chars: [Character], from start: Int) -> Int? {
        var i = start
        while i < chars.count {
            if chars[i] == "$" && (i == 0 || chars[i - 1] != "\\") {
                return i
            }
            if chars[i] == "\n" { return nil }
            i += 1
        }
        return nil
    }

    private static func readBraceGroup(_ chars: [Character], at start: Int) -> (String, Int)? {
        guard start < chars.count, chars[start] == "{" else { return nil }
        var depth = 0
        var i = start
        var body = ""
        while i < chars.count {
            let c = chars[i]
            if c == "{" {
                if depth > 0 { body.append(c) }
                depth += 1
            } else if c == "}" {
                depth -= 1
                if depth == 0 {
                    return (body, i + 1)
                }
                body.append(c)
            } else {
                body.append(c)
            }
            i += 1
        }
        return nil
    }

    private static func replaceSingleArgCommand(_ input: String, command: String, transform: (String) -> String) -> String {
        var s = input
        while let range = s.range(of: command) {
            let afterIdx = s.distance(from: s.startIndex, to: range.upperBound)
            let chars = Array(s)
            var idx = afterIdx
            while idx < chars.count && chars[idx].isWhitespace { idx += 1 }
            guard let (arg, endIdx) = readBraceGroup(chars, at: idx) else { break }
            let prefix = String(chars[..<s.distance(from: s.startIndex, to: range.lowerBound)])
            let suffix = String(chars[endIdx...])
            s = prefix + transform(arg) + suffix
        }
        return s
    }

    private static func replaceFrac(_ input: String) -> String {
        var s = input
        while let range = s.range(of: "\\frac") {
            let chars = Array(s)
            var idx = s.distance(from: s.startIndex, to: range.upperBound)
            while idx < chars.count && chars[idx].isWhitespace { idx += 1 }
            guard let (num, nextIdx) = readBraceGroup(chars, at: idx) else { break }
            var idx2 = nextIdx
            while idx2 < chars.count && chars[idx2].isWhitespace { idx2 += 1 }
            guard let (den, endIdx) = readBraceGroup(chars, at: idx2) else { break }
            let n = num.contains(" ") ? "(\(num))" : num
            let d = den.contains(" ") ? "(\(den))" : den
            let prefix = String(chars[..<s.distance(from: s.startIndex, to: range.lowerBound)])
            let suffix = String(chars[endIdx...])
            s = prefix + "\(n)/\(d)" + suffix
        }
        return s
    }

    private static func applyScripts(_ input: String, trigger: Character, map: [Character: Character], fallbackPrefix: String) -> String {
        let chars = Array(input)
        var out = ""
        var i = 0
        while i < chars.count {
            if chars[i] == trigger && i + 1 < chars.count {
                if chars[i + 1] == "{", let (group, endIdx) = readBraceGroup(chars, at: i + 1) {
                    let mapped = group.compactMap { map[$0] }
                    if mapped.count == group.count && !group.isEmpty {
                        out.append(contentsOf: mapped)
                    } else {
                        out.append(fallbackPrefix)
                        out.append(group.count > 1 ? "(\(group))" : group)
                    }
                    i = endIdx
                    continue
                } else if let mappedChar = map[chars[i + 1]] {
                    out.append(mappedChar)
                    i += 2
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }
}

// MARK: - Block Views

private struct InlineMarkdownText: View {
    let text: String
    var font: Font = .system(size: 13.5)
    var baseSize: CGFloat = 13.5

    init(_ text: String, font: Font = .system(size: 13.5), baseSize: CGFloat = 13.5) {
        self.text = text
        self.font = font
        self.baseSize = baseSize
    }

    private var combinedAttributed: AttributedString {
        let segments = MathFormatter.splitInlineMathSegments(in: text)
        var out = AttributedString()
        for seg in segments {
            if seg.isMath {
                out.append(MathFormatter.buildMathAttributedString(seg.text, baseSize: baseSize, design: .serif))
            } else if let attr = try? AttributedString(
                markdown: seg.text,
                options: AttributedString.MarkdownParsingOptions(
                    interpretedSyntax: .inlineOnlyPreservingWhitespace
                )
            ) {
                var styled = attr
                // Apply base font only where markdown didn't set monospace/code
                for run in styled.runs where run.font == nil {
                    styled[run.range].font = font
                }
                out.append(styled)
            } else {
                var plain = AttributedString(seg.text)
                plain.font = font
                out.append(plain)
            }
        }
        return out
    }

    var body: some View {
        Text(combinedAttributed)
            .textSelection(.enabled)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct HeadingBlock: View {
    let level: Int
    let text: String

    private var size: CGFloat {
        switch level {
        case 1: return 20
        case 2: return 17
        case 3: return 15
        default: return 13.5
        }
    }

    private var font: Font {
        .system(size: size, weight: level <= 2 ? .bold : .semibold)
    }

    var body: some View {
        InlineMarkdownText(text, font: font, baseSize: size)
    }
}

private struct MathBlockView: View {
    let latex: String

    var body: some View {
        Group {
            if let frac = MathFormatter.extractTopLevelFraction(latex) {
                VStack(spacing: 3) {
                    Text(MathFormatter.buildMathAttributedString(frac.numerator, baseSize: 15, design: .serif))
                    Rectangle()
                        .fill(Color.primary.opacity(0.65))
                        .frame(height: 1)
                        .frame(maxWidth: 260)
                    Text(MathFormatter.buildMathAttributedString(frac.denominator, baseSize: 15, design: .serif))
                }
            } else {
                Text(MathFormatter.buildMathAttributedString(latex, baseSize: 15, design: .serif))
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct ListItemBlock: View {
    let indent: Int
    let marker: MarkdownBlock.ListMarker
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            switch marker {
            case .bullet:
                Text(indent > 0 ? "◦" : "•")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, alignment: .center)
            case .ordered(let number):
                Text("\(number).")
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 18, alignment: .trailing)
            case .checkbox(let checked):
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12.5))
                    .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                    .frame(width: 16, alignment: .center)
            }

            InlineMarkdownText(text)
        }
        .padding(.leading, CGFloat(min(indent, 4)) * 16)
    }
}

private struct BlockquoteView: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.accentColor.opacity(0.6))
                .frame(width: 3)

            InlineMarkdownText(text)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(Color.primary.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

private struct MarkdownTableView: View {
    let headers: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        InlineMarkdownText(header, font: .system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.07))
                    }
                }

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                    GridRow {
                        ForEach(0..<headers.count, id: \.self) { colIdx in
                            let cell = colIdx < row.count ? row[colIdx] : ""
                            InlineMarkdownText(cell, font: .system(size: 12.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(rowIdx % 2 == 1 ? Color.primary.opacity(0.025) : Color.clear)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
            )
        }
    }
}

enum CodeSyntaxHighlighter {
    private static let keywords: Set<String> = [
        "actor", "and", "as", "async", "await", "break", "case", "catch", "class",
        "const", "continue", "def", "default", "defer", "do", "elif", "else", "enum",
        "export", "extension", "false", "fileprivate", "final", "for", "from", "func",
        "function", "guard", "if", "impl", "import", "in", "init", "interface", "internal",
        "is", "lambda", "let", "match", "mut", "nil", "none", "None", "not", "null", "or",
        "override", "private", "protocol", "pub", "public", "raise", "repeat", "return",
        "self", "Self", "static", "struct", "super", "switch", "throw", "throws", "true",
        "True", "False", "try", "type", "typealias", "undefined", "var", "where", "while",
        "with", "yield", "SELECT", "FROM", "WHERE", "INSERT", "INTO", "UPDATE", "DELETE"
    ]

    private static let hashCommentLanguages: Set<String> = [
        "py", "python", "sh", "bash", "zsh", "shell", "yaml", "yml", "toml", "rb", "ruby", "r", "conf"
    ]

    /// Single-pass O(n) lightweight syntax colorizer that preserves exact source text.
    static func highlight(code: String, language: String) -> AttributedString {
        var result = AttributedString(code)
        guard !code.isEmpty else { return result }

        let lang = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowHashComments = hashCommentLanguages.contains(lang) || lang.isEmpty
        var idx = code.startIndex

        func apply(_ color: Color, from start: String.Index, to end: String.Index) {
            guard start < end,
                  let attrStart = AttributedString.Index(start, within: result),
                  let attrEnd = AttributedString.Index(end, within: result),
                  attrStart < attrEnd else { return }
            result[attrStart..<attrEnd].foregroundColor = color
        }

        while idx < code.endIndex {
            let ch = code[idx]

            // Line comments: // ... or # ...
            if ch == "/", code.index(after: idx) < code.endIndex, code[code.index(after: idx)] == "/" {
                let end = code[idx...].firstIndex(of: "\n") ?? code.endIndex
                apply(.secondary, from: idx, to: end)
                idx = end
                continue
            }
            if ch == "#", allowHashComments {
                let end = code[idx...].firstIndex(of: "\n") ?? code.endIndex
                apply(.secondary, from: idx, to: end)
                idx = end
                continue
            }

            // Block comments: /* ... */
            if ch == "/", code.index(after: idx) < code.endIndex, code[code.index(after: idx)] == "*" {
                let searchFrom = code.index(idx, offsetBy: 2)
                let end: String.Index
                if let closeRange = code[searchFrom...].range(of: "*/") {
                    end = closeRange.upperBound
                } else {
                    end = code.endIndex
                }
                apply(.secondary, from: idx, to: end)
                idx = end
                continue
            }

            // String literals: "..." or '...'
            if ch == "\"" || ch == "'" {
                let quote = ch
                var cur = code.index(after: idx)
                var escaped = false
                while cur < code.endIndex {
                    let c = code[cur]
                    cur = code.index(after: cur)
                    if escaped {
                        escaped = false
                    } else if c == "\\" {
                        escaped = true
                    } else if c == quote || c == "\n" {
                        break
                    }
                }
                apply(.orange, from: idx, to: cur)
                idx = cur
                continue
            }

            // Numbers
            if ch.isNumber {
                var cur = code.index(after: idx)
                while cur < code.endIndex {
                    let c = code[cur]
                    if c.isNumber || c == "." || c == "_" || c == "x" || c == "X" || ("a"..."f").contains(c) || ("A"..."F").contains(c) {
                        cur = code.index(after: cur)
                    } else {
                        break
                    }
                }
                apply(.cyan, from: idx, to: cur)
                idx = cur
                continue
            }

            // Identifiers & keywords
            if ch.isLetter || ch == "_" || ch == "@" {
                var cur = code.index(after: idx)
                while cur < code.endIndex {
                    let c = code[cur]
                    if c.isLetter || c.isNumber || c == "_" {
                        cur = code.index(after: cur)
                    } else {
                        break
                    }
                }
                let word = String(code[idx..<cur])
                if ch == "@" || keywords.contains(word) {
                    apply(.pink, from: idx, to: cur)
                } else if let first = word.first, first.isUppercase {
                    apply(.teal, from: idx, to: cur)
                }
                idx = cur
                continue
            }

            idx = code.index(after: idx)
        }

        return result
    }
}

private struct CodeBlockView: View {
    let language: String
    let code: String
    @State private var copied = false
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(copied ? .green : .secondary)
                .opacity(isHovered || copied ? 1 : 0.25)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.055))

            ScrollView(.horizontal, showsIndicators: true) {
                Text(CodeSyntaxHighlighter.highlight(code: code, language: language))
                    .font(.system(size: 12.5, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.1), lineWidth: 1)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
    }
}
