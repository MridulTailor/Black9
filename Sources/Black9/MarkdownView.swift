import AppKit
import SwiftUI

enum MarkdownBlock: Identifiable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case listItem(id: Int, indent: Int, marker: ListMarker, text: String)
    case blockquote(id: Int, text: String)
    case code(id: Int, language: String, content: String)
    case table(id: Int, headers: [String], rows: [[String]])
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

            // 3. Horizontal rule (---, ***, ___)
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

// MARK: - Block Views

private struct InlineMarkdownText: View {
    let text: String
    var font: Font = .system(size: 13.5)

    init(_ text: String, font: Font = .system(size: 13.5)) {
        self.text = text
        self.font = font
    }

    var body: some View {
        if let attr = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            Text(attr)
                .font(font)
                .textSelection(.enabled)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(text)
                .font(font)
                .textSelection(.enabled)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct HeadingBlock: View {
    let level: Int
    let text: String

    private var font: Font {
        switch level {
        case 1: return .system(size: 20, weight: .bold)
        case 2: return .system(size: 17, weight: .bold)
        case 3: return .system(size: 15, weight: .semibold)
        default: return .system(size: 13.5, weight: .semibold)
        }
    }

    var body: some View {
        InlineMarkdownText(text, font: font)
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

private struct CodeBlockView: View {
    let language: String
    let code: String
    @State private var copied = false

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
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.06))

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.1), lineWidth: 1)
        )
    }
}
