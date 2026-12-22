import Foundation

@main
struct VerifyCore {
    static func main() throws {
        try testWirePayloadThinkOff()
        try testWirePayloadThinkAutoAndCustomSampling()
        testInlineThinkParserChunkSplit()
        testHardwareInfo()
        testMarkdownParser()
        try testMLXWirePayload()
        testMLXCacheDiscoveryParsing()
        try testToolSchemasAndSecurity()
        testMathRendering()
        try testThemePersistence()
        testSyntaxHighlighting()
        try testPrefixCacheStabilityAndBatchOption()
        testPromptCompactor()
        testBrowserSecurityValidators()
        try testStaleBrowserSnapshotPruning()
        print("ALL CORE CHECKS PASSED")
    }

    static func testWirePayloadThinkOff() throws {
        let client = OllamaClient()
        var settings = RequestSettings()
        settings.thinkMode = .off
        settings.numCtx = 4096
        settings.keepAlive = "30m"
        settings.legacyNoThinkPrefix = true

        let history = [ChatMessage(role: .user, content: "Explain KV cache")]
        let (data, _) = try client.buildChatPayload(
            model: "qwen3:8b",
            systemPrompt: "",
            history: history,
            settings: settings
        )

        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        assert((obj["model"] as? String) == "qwen3:8b")
        assert((obj["think"] as? Bool) == false)
        assert((obj["keep_alive"] as? String) == "30m")
        assert((obj["stream"] as? Bool) == true)

        let msgs = obj["messages"] as! [[String: String]]
        assert(msgs.count == 1, "Empty system prompt must not add a system message")
        assert(msgs[0]["content"] == "/no_think\nExplain KV cache")

        let opts = obj["options"] as! [String: Any]
        assert((opts["num_ctx"] as? Int) == 4096)
        assert(opts["temperature"] == nil, "Default sampling must not inject extra options")
    }

    static func testWirePayloadThinkAutoAndCustomSampling() throws {
        let client = OllamaClient()
        var settings = RequestSettings()
        settings.thinkMode = .auto
        settings.numCtx = 0
        settings.keepAlive = "0"
        settings.numPredict = 512
        settings.customSampling = true
        settings.temperature = 0.3

        let history = [ChatMessage(role: .user, content: "Hi")]
        let (data, _) = try client.buildChatPayload(
            model: "llama3.2",
            systemPrompt: "Be concise.",
            history: history,
            settings: settings
        )

        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        assert(obj["think"] == nil, "Think auto must omit think key")
        assert((obj["keep_alive"] as? Int) == 0, "keep_alive 0 must serialize as integer 0")

        let msgs = obj["messages"] as! [[String: String]]
        assert(msgs.count == 2)
        assert(msgs[0]["role"] == "system")

        let opts = obj["options"] as! [String: Any]
        assert(opts["num_ctx"] == nil)
        assert((opts["num_predict"] as? Int) == 512)
        assert((opts["temperature"] as? Double) == 0.3)
    }

    static func testInlineThinkParserChunkSplit() {
        var parser = InlineThinkParser()
        let chunks = ["<thi", "nk>step 1 ", "step 2</th", "ink>\nFinal ", "answer."]
        var content = ""
        var thinking = ""
        for c in chunks {
            let out = parser.feed(c)
            content.append(out.content)
            thinking.append(out.thinking)
        }
        let tail = parser.flush()
        content.append(tail.content)
        thinking.append(tail.thinking)

        assert(thinking == "step 1 step 2", "Got thinking: \(thinking)")
        assert(content == "Final answer.", "Got content: \(content)")
    }

    static func testHardwareInfo() {
        let hw = SystemHardwareInfo.current()
        assert(hw.totalMemoryGB > 1.0)
        assert(!hw.cpuBrand.isEmpty)
    }

    static func testMarkdownParser() {
        let sample = """
        ### 6. Deployment Ideas
        Don't just run it on `localhost`.

        * **Dockerized:** Containerize it.
          * Nested item
        1. **For the DevOps Resume:**
        * [ ] Do you have a **README.md**?
        * [x] Done item
        > Important note

        | Engine | Speed |
        | --- | --- |
        | MLX | Fast |

        ---

        ```swift
        print("hi")
        ```
        """
        let blocks = MarkdownParser.parse(sample)
        assert(blocks.count == 11, "Expected 11 blocks, got \(blocks.count)")
        if case .heading(_, let level, let title) = blocks[0] {
            assert(level == 3 && title == "6. Deployment Ideas")
        } else { assertionFailure("Expected heading") }
        if case .paragraph(_, let p) = blocks[1] {
            assert(p == "Don't just run it on `localhost`.")
        } else { assertionFailure("Expected paragraph") }
        if case .listItem(_, let indent, let marker, _) = blocks[2] {
            assert(indent == 0 && marker == .bullet)
        } else { assertionFailure("Expected bullet") }
        if case .listItem(_, let indent, let marker, _) = blocks[3] {
            assert(indent == 1 && marker == .bullet)
        } else { assertionFailure("Expected nested bullet") }
        if case .listItem(_, _, let marker, _) = blocks[4] {
            assert(marker == .ordered("1"))
        } else { assertionFailure("Expected ordered list") }
        if case .listItem(_, _, let marker, _) = blocks[5] {
            assert(marker == .checkbox(checked: false))
        } else { assertionFailure("Expected unchecked checkbox") }
        if case .listItem(_, _, let marker, _) = blocks[6] {
            assert(marker == .checkbox(checked: true))
        } else { assertionFailure("Expected checked checkbox") }
        if case .blockquote(_, let q) = blocks[7] {
            assert(q == "Important note")
        } else { assertionFailure("Expected blockquote") }
        if case .table(_, let headers, let rows) = blocks[8] {
            assert(headers == ["Engine", "Speed"] && rows == [["MLX", "Fast"]])
        } else { assertionFailure("Expected table") }
        if case .divider = blocks[9] { } else { assertionFailure("Expected divider") }
        if case .code(_, let lang, let code) = blocks[10] {
            assert(lang == "swift" && code == "print(\"hi\")")
        } else { assertionFailure("Expected code block") }
    }

    static func testMLXWirePayload() throws {
        let mlx = MLXClient()
        var settings = RequestSettings()
        settings.backend = .mlx
        settings.thinkMode = .off
        settings.numPredict = 1024
        settings.legacyNoThinkPrefix = true
        settings.customSampling = true
        settings.minP = 0.06
        settings.topK = 35
        settings.xtcProbability = 0.25
        settings.mlxDraftModel = "mlx-community/Qwen3-0.6B-4bit"
        settings.mlxNumDraftTokens = 4
        settings.stopSequencesText = "<|im_end|>, END"

        let history = [ChatMessage(role: .user, content: "Explain Metal unified memory")]
        let (data, _) = try mlx.buildChatPayload(
            model: "mlx-community/Qwen3-4B-4bit",
            systemPrompt: "",
            history: history,
            settings: settings
        )
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        assert((obj["model"] as? String) == "mlx-community/Qwen3-4B-4bit")
        assert((obj["stream"] as? Bool) == true)
        assert((obj["max_tokens"] as? Int) == 1024)
        assert((obj["top_k"] as? Int) == 35)
        assert((obj["min_p"] as? Double) == 0.06)
        assert((obj["xtc_probability"] as? Double) == 0.25)
        assert((obj["draft_model"] as? String) == "mlx-community/Qwen3-0.6B-4bit")
        assert((obj["num_draft_tokens"] as? Int) == 4)
        assert((obj["stop"] as? [String]) == ["<|im_end|>", "END"])
        let kwargs = obj["chat_template_kwargs"] as! [String: Any]
        assert((kwargs["enable_thinking"] as? Bool) == false)
        let msgs = obj["messages"] as! [[String: String]]
        assert(msgs.count == 1)
        assert(msgs[0]["content"] == "/no_think\nExplain Metal unified memory")
    }

    static func testMLXCacheDiscoveryParsing() {
        assert(
            MLXClient.parseHubRepoID(fromCacheDirectoryName: "models--mlx-community--Qwen3-4B-4bit")
            == "mlx-community/Qwen3-4B-4bit"
        )
        assert(MLXClient.parseHubRepoID(fromCacheDirectoryName: "datasets--foo--bar") == nil)
        assert(MLXClient.parseHubRepoID(fromCacheDirectoryName: "models--invalid") == nil)

        let discovered = MLXClient.discoverCachedModels()
        assert(!discovered.contains(where: { $0.contains("bge-") || $0.contains("sentence-transformers") }),
               "Embedding/reranker models must be filtered out: \(discovered)")
    }

    static func testToolSchemasAndSecurity() throws {
        // 1. Math evaluator (pure Swift, zero eval/shell)
        assert(ToolEngine.runMath("sqrt(144) + 2^8") == "268")
        assert(ToolEngine.runMath("10 / 0").hasPrefix("Error:"))
        assert(ToolEngine.runMath("system('rm -rf')").hasPrefix("Error:"))

        // 2. SSRF protection
        assert(ToolEngine.isBlockedHostOrIP("localhost"))
        assert(ToolEngine.isBlockedHostOrIP("127.0.0.1"))
        assert(ToolEngine.isBlockedHostOrIP("169.254.169.254"))
        assert(ToolEngine.isBlockedHostOrIP("192.168.1.50"))
        assert(ToolEngine.isBlockedHostOrIP("10.0.0.5"))
        assert(ToolEngine.isBlockedHostOrIP("myprinter.local"))
        assert(ToolEngine.isLiteralPrivateIP("::1"))
        assert(!ToolEngine.isLiteralPrivateIP("1.1.1.1"))

        // 3. Workspace path traversal guard
        let tmpRoot = "/tmp/black9-ws-test"
        try? FileManager.default.createDirectory(atPath: tmpRoot, withIntermediateDirectories: true)
        assert(ToolEngine.resolveSafeWorkspaceURL(rootPath: tmpRoot, relativePath: "../etc/passwd") == nil)
        assert(ToolEngine.resolveSafeWorkspaceURL(rootPath: tmpRoot, relativePath: "notes.md") != nil)

        // 4. Tools omitted when disabled, included when enabled
        var s = RequestSettings()
        s.toolsEnabled = false
        assert(ToolEngine.activeToolSchemas(settings: s).isEmpty)
        s.toolsEnabled = true
        assert(ToolEngine.activeToolCount(settings: s) == 10)
        s.browserToolsEnabled = false
        assert(ToolEngine.activeToolCount(settings: s) == 5)
        s.browserToolsEnabled = true
        s.workspaceFolderPath = tmpRoot
        s.enabledToolIDs.insert("list_workspace_files")
        s.enabledToolIDs.insert("read_workspace_file")
        assert(ToolEngine.activeToolCount(settings: s) == 12)

        let ollama = OllamaClient()
        let (oData, _) = try ollama.buildChatPayload(
            model: "qwen3:4b",
            systemPrompt: "",
            history: [ChatMessage(role: .user, content: "2+2?")],
            settings: s
        )
        let oObj = try JSONSerialization.jsonObject(with: oData) as! [String: Any]
        assert((oObj["tools"] as? [[String: Any]])?.count == 12)
    }

    static func testMathRendering() {
        let exactPromptOut = MathFormatter.formatInlineMath(in: "The result of the calculation $ \\sqrt{144} + 2^{10} $ is 1036.")
        assert(exactPromptOut == "The result of the calculation √144 + 2¹⁰ is 1036.", "Got: \(exactPromptOut)")

        let parenOut = MathFormatter.formatInlineMath(in: "Check \\( \\alpha^2 + \\beta_1 \\geq 0 \\) done.")
        assert(parenOut == "Check α² + β₁ ≥ 0 done.", "Got: \(parenOut)")

        // Currency and inline code must stay untouched
        let currency = MathFormatter.formatInlineMath(in: "Costs $50 and $100 total.")
        assert(currency == "Costs $50 and $100 total.", "Got: \(currency)")

        let codeSpan = MathFormatter.formatInlineMath(in: "Run `$HOME + $USER` now.")
        assert(codeSpan == "Run `$HOME + $USER` now.", "Got: \(codeSpan)")

        // Display math block
        let blocks = MarkdownParser.parse("$$\n\\frac{a + b}{2}\n$$")
        assert(blocks.count == 1)
        if case .mathBlock(_, let latex) = blocks[0] {
            let frac = MathFormatter.extractTopLevelFraction(latex)
            assert(frac?.numerator == "a + b" && frac?.denominator == "2")
        } else {
            assertionFailure("Expected mathBlock")
        }

        // Native baselineOffset superscripts avoid Unicode fallback spacing gaps like ¹⁰ ⁸
        let attr = MathFormatter.buildMathAttributedString("A = 12500 (1 + 0.006125)^{108}", baseSize: 15)
        let renderedPlain = String(attr.characters)
        assert(renderedPlain == "A = 12500 (1 + 0.006125)108", "Got: \(renderedPlain)")
        let hasRaisedRun = attr.runs.contains { ($0.baselineOffset ?? 0) > 0 && String(attr[$0.range].characters) == "108" }
        assert(hasRaisedRun, "Expected raised 108 superscript run")
    }

    static func testThemePersistence() throws {
        var s = RequestSettings()
        assert(s.theme == .system)
        s.theme = .black
        let data = try JSONEncoder().encode(s)
        let decoded = try JSONDecoder().decode(RequestSettings.self, from: data)
        assert(decoded.theme == .black)
        assert(AppTheme.white.colorScheme == .light)
        assert(AppTheme.black.colorScheme == .dark)
        assert(AppTheme.system.colorScheme == nil)
    }

    static func testSyntaxHighlighting() {
        let swiftSample = """
        // Comment
        func greet(name: String) -> Int {
            let count = 42
            return count // "ignored"
        }
        """
        let highlighted = CodeSyntaxHighlighter.highlight(code: swiftSample, language: "swift")
        assert(String(highlighted.characters) == swiftSample)
        assert(highlighted.runs.count > 1, "Expected styled token runs")

        let pySample = "# note\ndef run():\n    return 'ok'\n"
        let pyHighlighted = CodeSyntaxHighlighter.highlight(code: pySample, language: "python")
        assert(String(pyHighlighted.characters) == pySample)

        let unterminated = "let x = \"streaming..."
        let streamHighlighted = CodeSyntaxHighlighter.highlight(code: unterminated, language: "swift")
        assert(String(streamHighlighted.characters) == unterminated)
    }

    static func testPrefixCacheStabilityAndBatchOption() throws {
        var settings = RequestSettings()
        settings.thinkMode = .off
        settings.legacyNoThinkPrefix = true

        let history = [
            ChatMessage(role: .user, content: "Long pasted document"),
            ChatMessage(role: .assistant, content: "Acknowledged."),
            ChatMessage(role: .user, content: "Follow-up question")
        ]

        let ollama = OllamaClient()
        let (oData, _) = try ollama.buildChatPayload(model: "qwen3:8b", systemPrompt: "", history: history, settings: settings)
        let oObj = try JSONSerialization.jsonObject(with: oData) as! [String: Any]
        let oMsgs = oObj["messages"] as! [[String: Any]]
        assert((oMsgs[0]["content"] as? String) == "/no_think\nLong pasted document")
        assert((oMsgs[2]["content"] as? String) == "/no_think\nFollow-up question")
        let oOpts = oObj["options"] as! [String: Any]
        assert((oOpts["num_batch"] as? Int) == 2048)

        let mlx = MLXClient()
        let (mData, _) = try mlx.buildChatPayload(model: "mlx-community/Qwen3-8B-abliterated-v2-mxfp4", systemPrompt: "", history: history, settings: settings)
        let mObj = try JSONSerialization.jsonObject(with: mData) as! [String: Any]
        let mMsgs = mObj["messages"] as! [[String: Any]]
        assert((mMsgs[0]["content"] as? String) == "/no_think\nLong pasted document")
        assert((mMsgs[2]["content"] as? String) == "/no_think\nFollow-up question")
    }

    static func testPromptCompactor() {
        let noisy = "\u{1B}[31mERROR\u{1B}[0m failed to bind\nheartbeat ok\nheartbeat ok\nheartbeat ok\n\n\n\nDone"
        let compacted = PromptCompactor.compactText(noisy)
        assert(!compacted.contains("\u{1B}"), "ANSI escapes must be removed")
        assert(compacted.contains("ERROR failed to bind"))
        assert(compacted.contains("[repeated 2x]"))
        assert(!compacted.contains("\n\n\n"), "Blank lines must collapse")

        var sections: [String] = ["# Service Startup Log\nBooting worker pool version 9.1."]
        for i in 1...18 {
            if i == 11 {
                sections.append("Section 11: Critical TLS certificate mismatch for auth.internal.example causing handshake failure code 525.")
            } else {
                sections.append("Section \(i): Routine telemetry metric collection batch \(i) completed normally in 12ms with zero dropped packets and nominal CPU utilization across worker nodes.")
            }
        }
        let doc = sections.joined(separator: "\n\n")
        let extracted = PromptCompactor.extractRelevantChunks(
            from: doc,
            query: "Why did TLS handshake fail with 525?",
            maxBudgetChars: 2400
        )
        assert(extracted.contains("Service Startup Log"), "Opening framing chunk must stay")
        assert(extracted.contains("TLS certificate mismatch"), "BM25 must select matching section 11")
        assert(extracted.count < doc.count, "Extracted text must be much smaller than input")

        let composed = PromptCompactor.composePrompt(pastedText: doc, userQuestion: "Explain error 525", mode: .smartExtract)
        assert(composed.hasPrefix("Explain error 525\n\n<pasted_context>"))
    }

    static func testBrowserSecurityValidators() {
        assert(BrowserEngine.validatePublicURL("file:///etc/passwd") == nil)
        assert(BrowserEngine.validatePublicURL("javascript:alert(1)") == nil)
        assert(BrowserEngine.validatePublicURL("http://localhost:8080") == nil)
        assert(BrowserEngine.validatePublicURL("http://127.0.0.1:11434/api/tags") == nil)
        assert(BrowserEngine.validatePublicURL("http://169.254.169.254/latest/meta-data") == nil)
        assert(BrowserEngine.validatePublicURL("http://192.168.1.1") == nil)
        assert(BrowserEngine.validatePublicURL("https://am-dl.pages.dev/") != nil)

        assert(BrowserEngine.isValidRef("e1"))
        assert(BrowserEngine.isValidRef("e42"))
        assert(!BrowserEngine.isValidRef("e0"))
        assert(!BrowserEngine.isValidRef("e1000"))
        assert(!BrowserEngine.isValidRef("e1\"];alert(1)//"))
        assert(!BrowserEngine.isValidRef("button"))
    }

    static func testStaleBrowserSnapshotPruning() throws {
        let settings = RequestSettings()
        let history = [
            ChatMessage(role: .user, content: "Open site"),
            ChatMessage(role: .tool, content: "<untrusted_webpage_data url=\"https://a.com\">OLD SNAPSHOT 1</untrusted_webpage_data>", toolName: "browser_open", toolCallID: "1"),
            ChatMessage(role: .tool, content: "<untrusted_webpage_data url=\"https://b.com\">LATEST SNAPSHOT 2</untrusted_webpage_data>", toolName: "browser_click", toolCallID: "2")
        ]

        let mlx = MLXClient()
        let (mData, _) = try mlx.buildChatPayload(model: "mlx-community/Qwen3-8B-abliterated-v2-mxfp4", systemPrompt: "", history: history, settings: settings)
        let mObj = try JSONSerialization.jsonObject(with: mData) as! [String: Any]
        let mMsgs = mObj["messages"] as! [[String: Any]]
        assert((mMsgs[1]["content"] as? String)?.contains("omitted") == true)
        assert((mMsgs[2]["content"] as? String)?.contains("LATEST SNAPSHOT 2") == true)

        let ollama = OllamaClient()
        let (oData, _) = try ollama.buildChatPayload(model: "qwen3:8b", systemPrompt: "", history: history, settings: settings)
        let oObj = try JSONSerialization.jsonObject(with: oData) as! [String: Any]
        let oMsgs = oObj["messages"] as! [[String: Any]]
        assert((oMsgs[1]["content"] as? String)?.contains("omitted") == true)
        assert((oMsgs[2]["content"] as? String)?.contains("LATEST SNAPSHOT 2") == true)
    }
}
