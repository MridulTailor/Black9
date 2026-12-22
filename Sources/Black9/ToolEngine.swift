import Darwin
import Foundation

struct BuiltinToolSpec: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let requiresWorkspace: Bool
    let openAIChema: [String: Any]

    var isBrowserTool: Bool { id.hasPrefix("browser_") }
}

/// Free, open-source, zero-API-key local & web tools with strict SSRF, path-traversal, and size guards.
/// Intentionally excludes shell execution and file-write operations to protect against prompt injection.
enum ToolEngine {
    static let allTools: [BuiltinToolSpec] = [
        BuiltinToolSpec(
            id: "get_current_datetime",
            title: "Date & Time",
            subtitle: "Local clock & timezone (offline)",
            icon: "clock",
            requiresWorkspace: false,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "get_current_datetime",
                    "description": "Get the current local date, time, day of week, and timezone.",
                    "parameters": [
                        "type": "object",
                        "properties": [:],
                        "required": []
                    ]
                ]
            ]
        ),
        BuiltinToolSpec(
            id: "calculate_math",
            title: "Safe Math Evaluator",
            subtitle: "Pure Swift arithmetic & trig (no eval/shell)",
            icon: "function",
            requiresWorkspace: false,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "calculate_math",
                    "description": "Evaluate a mathematical expression safely (supports +, -, *, /, ^, %, parentheses, sqrt, sin, cos, tan, log, ln, abs, round, pi, e).",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "expression": [
                                "type": "string",
                                "description": "Math expression to evaluate, e.g. 'sqrt(144) + 2^8'"
                            ]
                        ],
                        "required": ["expression"]
                    ]
                ]
            ]
        ),
        BuiltinToolSpec(
            id: "wikipedia_search",
            title: "Wikipedia Lookup",
            subtitle: "Free Wikimedia REST & Search API (no key)",
            icon: "book.closed",
            requiresWorkspace: false,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "wikipedia_search",
                    "description": "Search Wikipedia for factual summaries and definitions using the free Wikimedia API.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": [
                                "type": "string",
                                "description": "Topic or question to look up on Wikipedia"
                            ]
                        ],
                        "required": ["query"]
                    ]
                ]
            ]
        ),
        BuiltinToolSpec(
            id: "web_search",
            title: "Open Web Search",
            subtitle: "SearXNG (if set) or DuckDuckGo HTML (no key)",
            icon: "globe",
            requiresWorkspace: false,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "web_search",
                    "description": "Search the public web for up-to-date information using SearXNG or DuckDuckGo.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": [
                                "type": "string",
                                "description": "Search query"
                            ]
                        ],
                        "required": ["query"]
                    ]
                ]
            ]
        ),
        BuiltinToolSpec(
            id: "fetch_webpage",
            title: "Web Page Reader",
            subtitle: "Fetch public HTTP/HTTPS text (SSRF-protected)",
            icon: "doc.text.magnifyingglass",
            requiresWorkspace: false,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "fetch_webpage",
                    "description": "Fetch and extract readable plain text from a public http/https URL (blocks local/private IPs).",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "url": [
                                "type": "string",
                                "description": "Public http:// or https:// URL"
                            ]
                        ],
                        "required": ["url"]
                    ]
                ]
            ]
        ),
        BuiltinToolSpec(
            id: "list_workspace_files",
            title: "List Workspace Files",
            subtitle: "Read-only directory list inside chosen folder",
            icon: "folder",
            requiresWorkspace: true,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "list_workspace_files",
                    "description": "List files and folders inside the user-selected read-only workspace folder.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "subpath": [
                                "type": "string",
                                "description": "Optional relative subdirectory path inside workspace (default '.')"
                            ]
                        ],
                        "required": []
                    ]
                ]
            ]
        ),
        BuiltinToolSpec(
            id: "read_workspace_file",
            title: "Read Workspace File",
            subtitle: "Read-only file inspect (blocks .env/keys/escapes)",
            icon: "doc.plaintext",
            requiresWorkspace: true,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "read_workspace_file",
                    "description": "Read up to 8000 characters of a text file inside the user-selected workspace folder.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "path": [
                                "type": "string",
                                "description": "Relative path of the file inside the workspace"
                            ]
                        ],
                        "required": ["path"]
                    ]
                ]
            ]
        ),
        BuiltinToolSpec(
            id: "browser_open",
            title: "Browser: Open URL",
            subtitle: "Render JS webpage in isolated WebKit (SSRF-guarded)",
            icon: "safari",
            requiresWorkspace: false,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "browser_open",
                    "description": "Open a public http/https webpage in an isolated sandboxed browser, wait for JS rendering, and return numbered interactive element refs ([e1], [e2], ...) plus visible text.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "url": [
                                "type": "string",
                                "description": "Public http:// or https:// URL to open"
                            ]
                        ],
                        "required": ["url"]
                    ]
                ]
            ]
        ),
        BuiltinToolSpec(
            id: "browser_snapshot",
            title: "Browser: Inspect Page",
            subtitle: "Read current DOM refs & visible text",
            icon: "list.bullet.rectangle",
            requiresWorkspace: false,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "browser_snapshot",
                    "description": "Re-read the current sandboxed browser page's numbered interactive elements ([e1], ...) and visible text.",
                    "parameters": [
                        "type": "object",
                        "properties": [:],
                        "required": []
                    ]
                ]
            ]
        ),
        BuiltinToolSpec(
            id: "browser_click",
            title: "Browser: Click Element",
            subtitle: "Click a numbered [eN] button or link",
            icon: "cursorarrow.click",
            requiresWorkspace: false,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "browser_click",
                    "description": "Click an interactive element on the current browser page using its exact ref ID from browser_snapshot (e.g. 'e3').",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "ref": [
                                "type": "string",
                                "description": "Exact element ref ID such as 'e1' or 'e12'"
                            ]
                        ],
                        "required": ["ref"]
                    ]
                ]
            ]
        ),
        BuiltinToolSpec(
            id: "browser_type",
            title: "Browser: Type Text",
            subtitle: "Fill a numbered [eN] input or search field",
            icon: "keyboard",
            requiresWorkspace: false,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "browser_type",
                    "description": "Type text into an input or textarea element identified by its exact ref ID from browser_snapshot (e.g. 'e2').",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "ref": [
                                "type": "string",
                                "description": "Exact input element ref ID such as 'e2'"
                            ],
                            "text": [
                                "type": "string",
                                "description": "Text to enter into the field"
                            ],
                            "submit": [
                                "type": "boolean",
                                "description": "If true, submit/press Enter after typing"
                            ]
                        ],
                        "required": ["ref", "text"]
                    ]
                ]
            ]
        ),
        BuiltinToolSpec(
            id: "browser_scroll",
            title: "Browser: Scroll Page",
            subtitle: "Scroll up, down, top, or bottom",
            icon: "arrow.up.and.down",
            requiresWorkspace: false,
            openAIChema: [
                "type": "function",
                "function": [
                    "name": "browser_scroll",
                    "description": "Scroll the current sandboxed browser page and return an updated snapshot.",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "direction": [
                                "type": "string",
                                "enum": ["down", "up", "top", "bottom"],
                                "description": "Scroll direction"
                            ]
                        ],
                        "required": ["direction"]
                    ]
                ]
            ]
        )
    ]

    static func activeToolSchemas(settings: RequestSettings) -> [[String: Any]] {
        guard settings.toolsEnabled else { return [] }
        let hasWorkspace = !settings.workspaceFolderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return allTools.compactMap { spec in
            guard settings.enabledToolIDs.contains(spec.id) else { return nil }
            if spec.requiresWorkspace && !hasWorkspace { return nil }
            if spec.isBrowserTool && !settings.browserToolsEnabled { return nil }
            return spec.openAIChema
        }
    }

    static func activeToolCount(settings: RequestSettings) -> Int {
        activeToolSchemas(settings: settings).count
    }

    static func execute(
        name: String,
        argumentsJSON: String,
        settings: RequestSettings
    ) async -> String {
        let args = (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8)) as? [String: Any]) ?? [:]

        switch name {
        case "get_current_datetime":
            return runDateTime()

        case "calculate_math":
            let expr = (args["expression"] as? String) ?? ""
            return runMath(expr)

        case "wikipedia_search":
            let q = (args["query"] as? String) ?? ""
            return await runWikipediaSearch(q)

        case "web_search":
            let q = (args["query"] as? String) ?? ""
            return await runWebSearch(q, searxngBase: settings.searxngBaseURL)

        case "fetch_webpage":
            let url = (args["url"] as? String) ?? ""
            return await runFetchWebpage(url)

        case "list_workspace_files":
            let sub = (args["subpath"] as? String) ?? "."
            return runListWorkspace(rootPath: settings.workspaceFolderPath, subpath: sub)

        case "read_workspace_file":
            let path = (args["path"] as? String) ?? ""
            return runReadWorkspaceFile(rootPath: settings.workspaceFolderPath, relativePath: path)

        case "browser_open":
            let url = (args["url"] as? String) ?? ""
            return await BrowserEngine.shared.open(url: url)

        case "browser_snapshot":
            return await BrowserEngine.shared.takeSnapshot()

        case "browser_click":
            let ref = (args["ref"] as? String) ?? ""
            return await BrowserEngine.shared.click(ref: ref)

        case "browser_type":
            let ref = (args["ref"] as? String) ?? ""
            let text = (args["text"] as? String) ?? ""
            let submit = (args["submit"] as? Bool) ?? false
            return await BrowserEngine.shared.type(ref: ref, text: text, submit: submit)

        case "browser_scroll":
            let dir = (args["direction"] as? String) ?? "down"
            return await BrowserEngine.shared.scroll(direction: dir)

        default:
            return "Error: Unknown tool '\(name)'."
        }
    }

    // MARK: - 1. Date & Time

    private static func runDateTime() -> String {
        let now = Date()
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        let fmt = DateFormatter()
        fmt.dateFormat = "EEEE, MMMM d, yyyy 'at' h:mm:ss a zzz"
        fmt.timeZone = .current
        return "Local Time: \(fmt.string(from: now))\nISO-8601: \(iso.string(from: now))\nTimezone: \(TimeZone.current.identifier)"
    }

    // MARK: - 2. Pure Swift Safe Math Evaluator

    static func runMath(_ expression: String) -> String {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 300 else {
            return "Error: Provide a math expression up to 300 characters."
        }
        do {
            var parser = SafeMathParser(trimmed)
            let value = try parser.evaluate()
            if value.isNaN || value.isInfinite {
                return "Error: Result is undefined or infinite."
            }
            if value == value.rounded() && abs(value) < 1e15 {
                return String(format: "%.0f", value)
            }
            return String(format: "%.10g", value)
        } catch {
            return "Error: \(error.localizedDescription)"
        }
    }

    // MARK: - 3. Wikipedia API

    private static func runWikipediaSearch(_ query: String) async -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Error: Empty query." }
        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://en.wikipedia.org/w/api.php?action=query&list=search&format=json&utf8=1&srlimit=4&srsearch=\(encoded)") else {
            return "Error: Invalid query."
        }

        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue("Black9/1.0 (local macOS client)", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await ephemeralSession.data(for: req)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let queryObj = json["query"] as? [String: Any],
                  let results = queryObj["search"] as? [[String: Any]] else {
                return "No Wikipedia results found."
            }
            if results.isEmpty { return "No Wikipedia results for '\(trimmed)'." }

            var lines: [String] = []
            for (idx, item) in results.prefix(4).enumerated() {
                let title = item["title"] as? String ?? ""
                let rawSnippet = item["snippet"] as? String ?? ""
                let cleanSnippet = stripHTML(rawSnippet)
                let slug = title.replacingOccurrences(of: " ", with: "_")
                    .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
                lines.append("\(idx + 1). \(title)\n   \(cleanSnippet)\n   URL: https://en.wikipedia.org/wiki/\(slug)")
            }
            // Fetch REST summary for top hit for richer grounding
            if let topTitle = results.first?["title"] as? String,
               let slug = topTitle.replacingOccurrences(of: " ", with: "_")
                .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
               let summaryURL = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(slug)") {
                var sumReq = URLRequest(url: summaryURL)
                sumReq.timeoutInterval = 8
                sumReq.setValue("Black9/1.0 (local macOS client)", forHTTPHeaderField: "User-Agent")
                if let (sData, _) = try? await ephemeralSession.data(for: sumReq),
                   let sJSON = try? JSONSerialization.jsonObject(with: sData) as? [String: Any],
                   let extract = sJSON["extract"] as? String, !extract.isEmpty {
                    lines.insert("Top Article Summary (\(topTitle)):\n\(String(extract.prefix(1500)))\n", at: 0)
                }
            }
            return lines.joined(separator: "\n")
        } catch {
            return "Wikipedia error: \(error.localizedDescription)"
        }
    }

    // MARK: - 4. Open Web Search (SearXNG or DuckDuckGo HTML)

    private static func runWebSearch(_ query: String, searxngBase: String) async -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Error: Empty query." }

        let searx = searxngBase.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !searx.isEmpty,
           let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: "\(searx)/search?q=\(encoded)&format=json") {
            do {
                var req = URLRequest(url: url)
                req.timeoutInterval = 10
                let (data, _) = try await ephemeralSession.data(for: req)
                if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let results = json["results"] as? [[String: Any]], !results.isEmpty {
                    let formatted = results.prefix(5).enumerated().map { idx, r in
                        let title = r["title"] as? String ?? "Result"
                        let link = r["url"] as? String ?? ""
                        let content = String((r["content"] as? String ?? "").prefix(320))
                        return "\(idx + 1). \(title)\n   \(content)\n   URL: \(link)"
                    }
                    return formatted.joined(separator: "\n")
                }
            } catch {
                // Fall back to DuckDuckGo HTML below
            }
        }

        // Fallback: DuckDuckGo lightweight HTML endpoint (no API key, no JS)
        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://html.duckduckgo.com/html/?q=\(encoded)") else {
            return "Error: Invalid search query."
        }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await ephemeralSession.data(for: req)
            let html = String(data: data, encoding: .utf8) ?? ""
            let parsed = parseDuckDuckGoHTML(html)
            if !parsed.isEmpty {
                return parsed.prefix(5).enumerated().map { idx, item in
                    "\(idx + 1). \(item.title)\n   \(item.snippet)\n   URL: \(item.url)"
                }.joined(separator: "\n")
            }
            return await runWikipediaSearch(trimmed)
        } catch {
            return "Search error: \(error.localizedDescription)"
        }
    }

    // MARK: - 5. SSRF-Protected Webpage Fetcher

    private static func runFetchWebpage(_ rawURL: String) async -> String {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return "Error: Only valid http:// or https:// URLs are allowed."
        }

        if isBlockedHostOrIP(host) {
            return "Blocked: Fetching local, loopback, or private network addresses is disabled for security."
        }

        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 12
            req.setValue("Black9/1.0 (local macOS client)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await ephemeralSession.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return "Error: HTTP \(http.statusCode) from \(host)"
            }
            let raw = String(data: data.prefix(250_000), encoding: .utf8) ?? ""
            let text = stripHTML(raw)
            if text.isEmpty { return "Fetched page had no readable text." }
            return String(text.prefix(6000))
        } catch {
            return "Fetch error: \(error.localizedDescription)"
        }
    }

    static func isBlockedHostOrIP(_ host: String) -> Bool {
        let lower = host.lowercased()
        if lower == "localhost" || lower.hasSuffix(".local") || lower.hasSuffix(".internal") {
            return true
        }
        var hints = addrinfo(
            ai_flags: AI_DEFAULT,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: 0,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(lower, nil, &hints, &res) == 0, let first = res else {
            return isLiteralPrivateIP(lower)
        }
        defer { freeaddrinfo(res) }

        var ptr: UnsafeMutablePointer<addrinfo>? = first
        while let current = ptr {
            if let addr = current.pointee.ai_addr {
                var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, current.pointee.ai_addrlen, &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostBuf)
                    if isLiteralPrivateIP(ip) {
                        return true
                    }
                }
            }
            ptr = current.pointee.ai_next
        }
        return false
    }

    static func isLiteralPrivateIP(_ ip: String) -> Bool {
        let clean = ip.split(separator: "%").first.map(String.init) ?? ip
        if clean == "::1" || clean.hasPrefix("fe80:") || clean.hasPrefix("fc") || clean.hasPrefix("fd") {
            return true
        }
        let parts = clean.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        let (a, b) = (parts[0], parts[1])
        if a == 0 || a == 10 || a == 127 { return true }
        if a == 169 && b == 254 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 100 && (64...127).contains(b) { return true }
        return false
    }

    // MARK: - 6. Workspace-Scoped Read-Only File Tools

    static func resolveSafeWorkspaceURL(rootPath: String, relativePath: String) -> URL? {
        let trimmedRoot = rootPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRoot.isEmpty else { return nil }
        let rootURL = URL(fileURLWithPath: trimmedRoot).resolvingSymlinksInPath().standardizedFileURL
        let cleanRel = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = (cleanRel.isEmpty || cleanRel == ".")
            ? rootURL
            : rootURL.appendingPathComponent(cleanRel).resolvingSymlinksInPath().standardizedFileURL

        let rootStr = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        if candidate.path == rootURL.path || candidate.path.hasPrefix(rootStr) {
            return candidate
        }
        return nil
    }

    private static func isSensitiveFilename(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower == ".env" || lower.hasPrefix(".env.") || lower == ".git" || lower == ".ssh" {
            return true
        }
        let blockedExts = [".pem", ".key", ".p12", ".pfx", ".kdbx"]
        if blockedExts.contains(where: { lower.hasSuffix($0) }) { return true }
        if lower == "id_rsa" || lower == "id_ed25519" { return true }
        return false
    }

    private static func runListWorkspace(rootPath: String, subpath: String) -> String {
        guard let target = resolveSafeWorkspaceURL(rootPath: rootPath, relativePath: subpath) else {
            return "Blocked: Workspace folder is not configured or path escapes the workspace boundary."
        }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: target,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return "Error: Unable to list directory."
        }
        let sorted = items.filter { !isSensitiveFilename($0.lastPathComponent) }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
        if sorted.isEmpty { return "(empty directory)" }

        let lines = sorted.prefix(120).map { url -> String in
            let rv = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if rv?.isDirectory == true {
                return "📁 \(url.lastPathComponent)/"
            }
            let size = rv?.fileSize ?? 0
            return "📄 \(url.lastPathComponent) (\(size) B)"
        }
        return lines.joined(separator: "\n")
    }

    private static func runReadWorkspaceFile(rootPath: String, relativePath: String) -> String {
        guard !relativePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Error: File path is required."
        }
        guard let target = resolveSafeWorkspaceURL(rootPath: rootPath, relativePath: relativePath) else {
            return "Blocked: Workspace folder is not configured or path escapes the workspace boundary."
        }
        if target.pathComponents.contains(where: { isSensitiveFilename($0) }) {
            return "Blocked: Sensitive files (.env, .git, keys) cannot be read by tools."
        }
        guard let data = try? Data(contentsOf: target, options: [.mappedIfSafe]) else {
            return "Error: Cannot read file '\(relativePath)'."
        }
        let slice = data.prefix(32_000)
        if slice.contains(0) {
            return "Error: Binary file cannot be displayed as text."
        }
        guard let text = String(data: slice, encoding: .utf8) else {
            return "Error: File is not valid UTF-8 text."
        }
        if text.count > 8000 {
            return String(text.prefix(8000)) + "\n\n[Truncated at 8,000 characters]"
        }
        return text
    }

    // MARK: - Helpers

    private static let ephemeralSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    private static func stripHTML(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "(?is)<script[^>]*>.*?</script>", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?is)<style[^>]*>.*?</style>", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseDuckDuckGoHTML(_ html: String) -> [(title: String, snippet: String, url: String)] {
        var items: [(String, String, String)] = []
        let pattern = "(?is)<a[^>]*class=\"result__a\"[^>]*href=\"([^\"]+)\"[^>]*>(.*?)</a>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsHTML = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        for m in matches.prefix(6) {
            let rawHref = nsHTML.substring(with: m.range(at: 1))
            let rawTitle = stripHTML(nsHTML.substring(with: m.range(at: 2)))
            let cleanURL = extractDDGTargetURL(rawHref)
            // Find nearby snippet
            let searchStart = m.range.location + m.range.length
            let searchLen = min(900, nsHTML.length - searchStart)
            var snippet = ""
            if searchLen > 0 {
                let tail = nsHTML.substring(with: NSRange(location: searchStart, length: searchLen))
                if let snipRange = tail.range(of: "(?is)<a[^>]*class=\"result__snippet\"[^>]*>(.*?)</a>", options: .regularExpression) {
                    snippet = stripHTML(String(tail[snipRange]))
                }
            }
            if !rawTitle.isEmpty {
                items.append((rawTitle, snippet, cleanURL))
            }
        }
        return items
    }

    private static func extractDDGTargetURL(_ href: String) -> String {
        if let comps = URLComponents(string: href.hasPrefix("//") ? "https:" + href : href),
           let uddg = comps.queryItems?.first(where: { $0.name == "uddg" })?.value {
            return uddg
        }
        return href
    }
}

// MARK: - Pure Swift Safe Recursive-Descent Math Parser

private struct SafeMathParser {
    enum MathError: LocalizedError {
        case invalidSyntax(String)
        var errorDescription: String? {
            switch self {
            case .invalidSyntax(let msg): return msg
            }
        }
    }

    private let chars: [Character]
    private var idx: Int = 0

    init(_ input: String) {
        self.chars = Array(input)
    }

    mutating func evaluate() throws -> Double {
        let val = try parseExpression()
        skipSpaces()
        if idx < chars.count {
            throw MathError.invalidSyntax("Unexpected token '\(chars[idx])'")
        }
        return val
    }

    private mutating func skipSpaces() {
        while idx < chars.count && chars[idx].isWhitespace { idx += 1 }
    }

    private mutating func parseExpression() throws -> Double {
        var lhs = try parseTerm()
        while true {
            skipSpaces()
            guard idx < chars.count else { break }
            let op = chars[idx]
            if op == "+" {
                idx += 1
                lhs += try parseTerm()
            } else if op == "-" {
                idx += 1
                lhs -= try parseTerm()
            } else {
                break
            }
        }
        return lhs
    }

    private mutating func parseTerm() throws -> Double {
        var lhs = try parsePower()
        while true {
            skipSpaces()
            guard idx < chars.count else { break }
            let op = chars[idx]
            if op == "*" {
                idx += 1
                lhs *= try parsePower()
            } else if op == "/" {
                idx += 1
                let rhs = try parsePower()
                if rhs == 0 { throw MathError.invalidSyntax("Division by zero") }
                lhs /= rhs
            } else if op == "%" {
                idx += 1
                let rhs = try parsePower()
                if rhs == 0 { throw MathError.invalidSyntax("Modulo by zero") }
                lhs = lhs.truncatingRemainder(dividingBy: rhs)
            } else {
                break
            }
        }
        return lhs
    }

    private mutating func parsePower() throws -> Double {
        let base = try parseUnary()
        skipSpaces()
        if idx < chars.count && chars[idx] == "^" {
            idx += 1
            let exp = try parsePower()
            return pow(base, exp)
        }
        return base
    }

    private mutating func parseUnary() throws -> Double {
        skipSpaces()
        if idx < chars.count && chars[idx] == "-" {
            idx += 1
            return -(try parseUnary())
        }
        if idx < chars.count && chars[idx] == "+" {
            idx += 1
            return try parseUnary()
        }
        return try parsePrimary()
    }

    private mutating func parsePrimary() throws -> Double {
        skipSpaces()
        guard idx < chars.count else {
            throw MathError.invalidSyntax("Unexpected end of expression")
        }

        if chars[idx] == "(" {
            idx += 1
            let val = try parseExpression()
            skipSpaces()
            guard idx < chars.count && chars[idx] == ")" else {
                throw MathError.invalidSyntax("Missing closing parenthesis")
            }
            idx += 1
            return val
        }

        if chars[idx].isNumber || chars[idx] == "." {
            let start = idx
            while idx < chars.count && (chars[idx].isNumber || chars[idx] == ".") {
                idx += 1
            }
            let str = String(chars[start..<idx])
            guard let num = Double(str) else {
                throw MathError.invalidSyntax("Invalid number '\(str)'")
            }
            return num
        }

        if chars[idx].isLetter {
            let start = idx
            while idx < chars.count && (chars[idx].isLetter || chars[idx].isNumber) {
                idx += 1
            }
            let ident = String(chars[start..<idx]).lowercased()
            skipSpaces()
            if idx < chars.count && chars[idx] == "(" {
                idx += 1
                let arg = try parseExpression()
                skipSpaces()
                guard idx < chars.count && chars[idx] == ")" else {
                    throw MathError.invalidSyntax("Missing ')' after \(ident)")
                }
                idx += 1
                switch ident {
                case "sqrt": return sqrt(arg)
                case "sin": return sin(arg)
                case "cos": return cos(arg)
                case "tan": return tan(arg)
                case "log", "log10": return log10(arg)
                case "ln": return log(arg)
                case "abs": return abs(arg)
                case "round": return arg.rounded()
                case "floor": return floor(arg)
                case "ceil": return ceil(arg)
                default: throw MathError.invalidSyntax("Unknown function '\(ident)'")
                }
            } else {
                switch ident {
                case "pi": return Double.pi
                case "e": return M_E
                default: throw MathError.invalidSyntax("Unknown identifier '\(ident)'")
                }
            }
        }

        throw MathError.invalidSyntax("Unexpected character '\(chars[idx])'")
    }
}
