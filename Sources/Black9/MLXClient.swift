import Foundation

enum MLXError: LocalizedError {
    case invalidURL(String)
    case httpError(Int, String)
    case serverUnreachable(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Invalid MLX server URL: \(url)"
        case .httpError(let code, let body):
            return "MLX server returned HTTP \(code): \(body)"
        case .serverUnreachable(let msg):
            return "Cannot reach MLX server (\(msg)). Start it with Scripts/start_mlx_server.sh."
        }
    }
}

/// Zero-bloat native client for Apple's `mlx_lm.server` OpenAI-compatible SSE endpoints.
/// Connects directly to `127.0.0.1:8080`, supports dynamic `mlx-community/*` model IDs,
/// `chat_template_kwargs.enable_thinking`, and exact TTFT / tok/s telemetry.
final class MLXClient: Sendable {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 900
        config.httpMaximumConnectionsPerHost = 4
        self.session = URLSession(configuration: config)
    }

    private func endpoint(host: String, path: String) throws -> URL {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed + path) else {
            throw MLXError.invalidURL(host)
        }
        return url
    }

    func fetchModels(host: String) async throws -> [String] {
        let url = try endpoint(host: host, path: "/v1/models")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 3

        do {
            let (data, response) = try await session.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let body = String(data: data, encoding: .utf8) ?? ""
                throw MLXError.httpError(http.statusCode, body)
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["data"] as? [[String: Any]] else {
                return []
            }
            return items.compactMap { $0["id"] as? String }
        } catch let error as MLXError {
            throw error
        } catch {
            throw MLXError.serverUnreachable(error.localizedDescription)
        }
    }

    /// Scans `~/.cache/huggingface/hub` for locally downloaded MLX safetensors models.
    static func discoverCachedModels(in hubURL: URL? = nil) -> [String] {
        let fm = FileManager.default
        let baseHub = hubURL ?? fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub", isDirectory: true)
        guard let entries = try? fm.contentsOfDirectory(
            at: baseHub,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var models: [String] = []
        for entry in entries {
            let dirName = entry.lastPathComponent
            guard dirName.hasPrefix("models--") else { continue }
            guard let repoID = parseHubRepoID(fromCacheDirectoryName: dirName) else { continue }

            let snapshotsDir = entry.appendingPathComponent("snapshots", isDirectory: true)
            guard let snaps = try? fm.contentsOfDirectory(at: snapshotsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            let hasMLXWeights = snaps.contains { snap in
                isValidMLXChatSnapshot(at: snap, repoID: repoID)
            }
            if hasMLXWeights {
                models.append(repoID)
            }
        }
        return models.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func isValidMLXChatSnapshot(at snap: URL, repoID: String) -> Bool {
        let fm = FileManager.default
        let configURL = snap.appendingPathComponent("config.json")
        guard let configData = try? Data(contentsOf: configURL),
              let config = try? JSONSerialization.jsonObject(with: configData) as? [String: Any],
              let files = try? fm.contentsOfDirectory(atPath: snap.path),
              files.contains(where: { $0.hasSuffix(".safetensors") }) else {
            return false
        }

        let archs = (config["architectures"] as? [String]) ?? []
        let isEncoderOrClassifier = archs.contains { arch in
            arch.contains("Bert") ||
            arch.contains("Roberta") ||
            arch.contains("MPNet") ||
            arch.contains("SequenceClassification")
        }
        if isEncoderOrClassifier {
            return false
        }

        // Standard MLX quantized models include a top-level "quantization" block (bits + group_size).
        if config["quantization"] != nil {
            return true
        }

        // Unquantized MLX/HF causal LMs with a chat template
        let isCausal = archs.contains { $0.contains("ForCausalLM") || $0.contains("ForConditionalGeneration") }
        guard isCausal else { return false }

        if repoID.hasPrefix("mlx-community/") {
            return true
        }
        let tokConfigURL = snap.appendingPathComponent("tokenizer_config.json")
        if let tokData = try? Data(contentsOf: tokConfigURL),
           let tokJSON = try? JSONSerialization.jsonObject(with: tokData) as? [String: Any],
           tokJSON["chat_template"] != nil {
            return true
        }
        return false
    }

    static func parseHubRepoID(fromCacheDirectoryName name: String) -> String? {
        guard name.hasPrefix("models--") else { return nil }
        let stripped = String(name.dropFirst("models--".count))
        guard let sepRange = stripped.range(of: "--") else { return nil }
        let org = String(stripped[..<sepRange.lowerBound])
        let repo = String(stripped[sepRange.upperBound...])
        guard !org.isEmpty, !repo.isEmpty else { return nil }
        return "\(org)/\(repo)"
    }

    func buildChatPayload(
        model: String,
        systemPrompt: String,
        history: [ChatMessage],
        settings: RequestSettings
    ) throws -> (wireData: Data, prettyJSON: String) {
        var wireMessages: [[String: Any]] = []

        let trimmedSystem = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSystem.isEmpty {
            wireMessages.append(["role": "system", "content": trimmedSystem])
        }

        let validHistory = history.filter { !$0.isError }
        let lastBrowserSnapshotIdx = validHistory.lastIndex {
            $0.role == .tool && $0.content.contains("<untrusted_webpage_data")
        }
        for (idx, msg) in validHistory.enumerated() {
            if msg.role == .tool {
                let isStaleSnapshot = (lastBrowserSnapshotIdx != nil && idx != lastBrowserSnapshotIdx! && msg.content.contains("<untrusted_webpage_data"))
                wireMessages.append([
                    "role": "tool",
                    "tool_call_id": msg.toolCallID ?? "",
                    "content": isStaleSnapshot ? "[Earlier webpage snapshot omitted to conserve context and memory]" : msg.content
                ])
                continue
            }

            if msg.role == .assistant && !msg.toolCalls.isEmpty {
                let wireToolCalls: [[String: Any]] = msg.toolCalls.map { tc in
                    [
                        "id": tc.id,
                        "type": "function",
                        "function": [
                            "name": tc.name,
                            "arguments": tc.argumentsJSON
                        ]
                    ]
                }
                wireMessages.append([
                    "role": "assistant",
                    "content": msg.content.isEmpty ? NSNull() : msg.content,
                    "tool_calls": wireToolCalls
                ])
                continue
            }

            var content = msg.content
            // Apply uniformly to every user message so Turn 2+ preserves Turn 1's exact token prefix
            // in mlx_lm.server's LRUPromptCache.
            if msg.role == .user && settings.legacyNoThinkPrefix && settings.thinkMode == .off {
                if !content.hasPrefix("/no_think") {
                    content = "/no_think\n" + content
                }
            }
            wireMessages.append([
                "role": msg.role.rawValue,
                "content": content
            ])
        }

        var root: [String: Any] = [
            "model": model,
            "messages": wireMessages,
            "stream": true,
            "stream_options": ["include_usage": true]
        ]

        let tools = ToolEngine.activeToolSchemas(settings: settings)
        if !tools.isEmpty {
            root["tools"] = tools
        }

        switch settings.thinkMode {
        case .off:
            root["chat_template_kwargs"] = ["enable_thinking": false]
        case .on, .low, .medium, .high:
            root["chat_template_kwargs"] = ["enable_thinking": true]
        case .auto:
            break
        }

        if settings.numPredict > 0 {
            root["max_tokens"] = settings.numPredict
        } else {
            // mlx_lm.server defaults to 512 when max_tokens is omitted; set a generous cap for Unlimited.
            root["max_tokens"] = 4096
        }

        if settings.customSampling {
            root["temperature"] = (settings.temperature * 100).rounded() / 100
            root["top_p"] = (settings.topP * 100).rounded() / 100
            root["top_k"] = settings.topK
            root["min_p"] = (settings.minP * 100).rounded() / 100
            if settings.repeatPenalty != 1.0 {
                root["repetition_penalty"] = (settings.repeatPenalty * 100).rounded() / 100
                root["repetition_context_size"] = settings.repetitionContextSize
            }
            if settings.xtcProbability > 0.0 {
                // mlx_lm validates xtc_probability & xtc_threshold strictly as Python float (not int 0 or 1).
                let prob = min(0.99, max(0.01, (settings.xtcProbability * 100).rounded() / 100))
                let thresh = min(0.99, max(0.01, (settings.xtcThreshold * 100).rounded() / 100))
                root["xtc_probability"] = prob
                root["xtc_threshold"] = thresh
            }
            if let seed = Int(settings.seedText.trimmingCharacters(in: .whitespaces)), !settings.seedText.isEmpty {
                root["seed"] = seed
            }
        }

        let draft = settings.mlxDraftModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty {
            root["draft_model"] = draft
            root["num_draft_tokens"] = settings.mlxNumDraftTokens
        }

        let stops = settings.parsedStopSequences
        if !stops.isEmpty {
            root["stop"] = stops
        }

        let wireData = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        let prettyData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        let prettyJSON = String(data: prettyData, encoding: .utf8) ?? "{}"
        return (wireData, prettyJSON)
    }

    func streamChat(
        host: String,
        wireData: Data,
        onUpdate: @escaping @Sendable (StreamChunkUpdate) async -> Void
    ) async throws {
        let url = try endpoint(host: host, path: "/v1/chat/completions")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = wireData

        let requestStart = DispatchTime.now().uptimeNanoseconds
        var firstContentNs: UInt64? = nil
        var firstTokenEvalNs: UInt64? = nil
        var streamedChunks = 0
        var lastPromptTokens = 0
        var lastCompletionTokens = 0

        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: req)
        } catch {
            if (error as? CancellationError) != nil || (error as NSError).code == NSURLErrorCancelled {
                throw CancellationError()
            }
            throw MLXError.serverUnreachable(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            var errorBody = Data()
            for try await byte in bytes {
                errorBody.append(byte)
                if errorBody.count > 4096 { break }
            }
            let text = String(data: errorBody, encoding: .utf8) ?? ""
            throw MLXError.httpError(http.statusCode, text)
        }

        var inlineThinkParser = InlineThinkParser()
        var bufferedToolCalls: [Int: (id: String, name: String, args: String)] = [:]
        var receivedDone = false
        var queuedContent = ""
        var queuedThinking = ""
        var lastEmitNs: UInt64 = 0
        let emitIntervalNs: UInt64 = 45_000_000

        for try await rawLine in bytes.lines {
            try Task.checkCancellation()
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("{"),
               let errData = line.data(using: .utf8),
               let errJSON = try? JSONSerialization.jsonObject(with: errData) as? [String: Any] {
                if let msg = errJSON["error"] as? String {
                    throw MLXError.httpError(500, msg)
                }
                if let errObj = errJSON["error"] as? [String: Any], let msg = errObj["message"] as? String {
                    throw MLXError.httpError(500, msg)
                }
            }
            guard line.hasPrefix("data:") else { continue }
            let payloadStr = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)

            if payloadStr == "[DONE]" {
                receivedDone = true
                let flushed = inlineThinkParser.flush()
                let totalContent = queuedContent + flushed.content
                let totalThinking = queuedThinking + flushed.thinking
                queuedContent = ""
                queuedThinking = ""
                let completedTools: [ToolCallRecord] = bufferedToolCalls
                    .sorted { $0.key < $1.key }
                    .compactMap { _, v in
                        guard !v.name.isEmpty else { return nil }
                        return ToolCallRecord(
                            id: v.id,
                            name: v.name,
                            argumentsJSON: v.args.isEmpty ? "{}" : v.args,
                            status: .pending
                        )
                    }
                bufferedToolCalls.removeAll()

                let endNs = DispatchTime.now().uptimeNanoseconds
                var metrics = InferenceMetrics()
                metrics.totalDurationNs = Int64(endNs - requestStart)
                if let prefillEnd = firstTokenEvalNs {
                    metrics.promptEvalDurationNs = Int64(prefillEnd - requestStart)
                }
                if let ttftNs = firstContentNs ?? firstTokenEvalNs {
                    metrics.clientTTFTMs = Double(ttftNs - requestStart) / 1_000_000.0
                }
                if let startEval = firstTokenEvalNs, endNs > startEval {
                    let decodeNs = endNs - startEval
                    metrics.evalDurationNs = Int64(decodeNs)
                    let outCount = lastCompletionTokens > 0 ? lastCompletionTokens : streamedChunks
                    metrics.evalCount = outCount
                    metrics.promptEvalCount = lastPromptTokens
                    metrics.liveTokensPerSec = Double(outCount) / (Double(decodeNs) / 1_000_000_000.0)
                }
                await onUpdate(StreamChunkUpdate(
                    contentDelta: totalContent,
                    thinkingDelta: totalThinking,
                    toolCalls: completedTools,
                    finalMetrics: metrics,
                    done: true
                ))
                return
            }

            guard let data = payloadStr.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            if let errorObj = json["error"] as? [String: Any],
               let msg = errorObj["message"] as? String {
                throw MLXError.httpError(500, msg)
            }

            if let usage = json["usage"] as? [String: Any] {
                if let pt = (usage["prompt_tokens"] as? NSNumber)?.intValue { lastPromptTokens = pt }
                if let ct = (usage["completion_tokens"] as? NSNumber)?.intValue { lastCompletionTokens = ct }
            }

            let choices = json["choices"] as? [[String: Any]]
            let delta = choices?.first?["delta"] as? [String: Any]
            let rawContent = delta?["content"] as? String ?? ""
            let rawThinking = (delta?["reasoning_content"] as? String)
                ?? (delta?["reasoning"] as? String)
                ?? ""

            if let deltaTools = delta?["tool_calls"] as? [[String: Any]] {
                for tc in deltaTools {
                    let idx = (tc["index"] as? NSNumber)?.intValue ?? bufferedToolCalls.count
                    var entry = bufferedToolCalls[idx] ?? (id: UUID().uuidString, name: "", args: "")
                    if let id = tc["id"] as? String, !id.isEmpty { entry.id = id }
                    if let fn = tc["function"] as? [String: Any] {
                        if let n = fn["name"] as? String, !n.isEmpty { entry.name += n }
                        if let a = fn["arguments"] as? String { entry.args += a }
                    }
                    bufferedToolCalls[idx] = entry
                }
            }

            var contentDelta = ""
            var thinkingDelta = rawThinking

            if !rawContent.isEmpty {
                let parsed = inlineThinkParser.feed(rawContent)
                contentDelta = parsed.content
                if !parsed.thinking.isEmpty {
                    thinkingDelta += parsed.thinking
                }
            }

            let now = DispatchTime.now().uptimeNanoseconds
            if !contentDelta.isEmpty || !thinkingDelta.isEmpty {
                queuedContent.append(contentDelta)
                queuedThinking.append(thinkingDelta)
                streamedChunks += 1
                if firstTokenEvalNs == nil {
                    firstTokenEvalNs = now
                }
                if firstContentNs == nil && !contentDelta.isEmpty {
                    firstContentNs = now
                }
            }

            if (!queuedContent.isEmpty || !queuedThinking.isEmpty),
               (lastEmitNs == 0 || (now - lastEmitNs) >= emitIntervalNs) {
                var liveMetrics: InferenceMetrics? = nil
                if let startEval = firstTokenEvalNs, now > startEval, streamedChunks > 2 {
                    let elapsedSec = Double(now - startEval) / 1_000_000_000.0
                    if elapsedSec > 0.05 {
                        var m = InferenceMetrics()
                        m.liveTokensPerSec = Double(streamedChunks) / elapsedSec
                        if let ttftNs = firstContentNs ?? firstTokenEvalNs {
                            m.clientTTFTMs = Double(ttftNs - requestStart) / 1_000_000.0
                        }
                        liveMetrics = m
                    }
                }
                let cOut = queuedContent
                let tOut = queuedThinking
                queuedContent = ""
                queuedThinking = ""
                lastEmitNs = now
                await onUpdate(StreamChunkUpdate(
                    contentDelta: cOut,
                    thinkingDelta: tOut,
                    finalMetrics: liveMetrics,
                    done: false
                ))
            }
        }

        if !receivedDone {
            throw MLXError.httpError(
                500,
                "MLX server closed the stream before finishing (likely Metal out-of-memory on a long prompt; lower Prefill Step to 1024/512, enable 8-bit KV, or start a fresh chat)."
            )
        }
    }
}
