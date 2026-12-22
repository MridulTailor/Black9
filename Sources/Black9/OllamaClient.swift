import Foundation

enum OllamaError: LocalizedError {
    case invalidURL(String)
    case httpError(Int, String)
    case serverUnreachable(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Invalid Ollama host URL: \(url)"
        case .httpError(let code, let body):
            return "Ollama returned HTTP \(code): \(body)"
        case .serverUnreachable(let msg):
            return "Cannot reach Ollama (\(msg)). Is `ollama serve` or the Ollama app running?"
        }
    }
}

struct StreamChunkUpdate {
    var contentDelta: String = ""
    var thinkingDelta: String = ""
    var toolCalls: [ToolCallRecord] = []
    var finalMetrics: InferenceMetrics? = nil
    var done: Bool = false
}

/// Zero-bloat native client for Ollama's `/api/*` endpoints.
/// Intentionally targets `/api/chat` instead of `/v1/chat/completions` so `think`, `num_ctx`, `keep_alive`,
/// and exact nanosecond timing metrics are preserved without silent translation drops.
final class OllamaClient: Sendable {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 900
        config.httpMaximumConnectionsPerHost = 4
        self.session = URLSession(configuration: config)
    }

    private func endpoint(host: String, path: String) throws -> URL {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed + path) else {
            throw OllamaError.invalidURL(host)
        }
        return url
    }

    func fetchTags(host: String) async throws -> [OllamaTagModel] {
        let url = try endpoint(host: host, path: "/api/tags")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 5

        do {
            let (data, response) = try await session.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let body = String(data: data, encoding: .utf8) ?? ""
                throw OllamaError.httpError(http.statusCode, body)
            }
            let decoded = try JSONDecoder().decode(OllamaTagsResponse.self, from: data)
            return decoded.models.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch let error as OllamaError {
            throw error
        } catch {
            throw OllamaError.serverUnreachable(error.localizedDescription)
        }
    }

    func fetchRunning(host: String) async throws -> [OllamaRunningModel] {
        let url = try endpoint(host: host, path: "/api/ps")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 4

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OllamaError.httpError(http.statusCode, body)
        }
        let decoded = try JSONDecoder().decode(OllamaPsResponse.self, from: data)
        return decoded.models
    }

    /// Official Ollama preload/unload call: empty `messages` with `keep_alive`.
    func setModelResidency(host: String, model: String, keepAlive: String, numCtx: Int) async throws {
        let url = try endpoint(host: host, path: "/api/chat")
        var payload: [String: Any] = [
            "model": model,
            "messages": []
        ]
        if keepAlive == "0" {
            payload["keep_alive"] = 0
        } else {
            payload["keep_alive"] = keepAlive
        }
        if numCtx > 0 {
            payload["options"] = ["num_ctx": numCtx]
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OllamaError.httpError(http.statusCode, body)
        }
    }

    /// Builds the exact JSON payload sent over the wire + a pretty-printed copy for the Request Inspector.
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
                    "tool_name": msg.toolName ?? "",
                    "content": isStaleSnapshot ? "[Earlier webpage snapshot omitted to conserve context and memory]" : msg.content
                ])
                continue
            }

            if msg.role == .assistant && !msg.toolCalls.isEmpty {
                let wireToolCalls: [[String: Any]] = msg.toolCalls.map { tc in
                    let argsObj = (try? JSONSerialization.jsonObject(with: Data(tc.argumentsJSON.utf8))) as? [String: Any] ?? [:]
                    return [
                        "function": [
                            "name": tc.name,
                            "arguments": argsObj
                        ]
                    ]
                }
                wireMessages.append([
                    "role": "assistant",
                    "content": msg.content,
                    "tool_calls": wireToolCalls
                ])
                continue
            }

            var content = msg.content
            // Apply uniformly to every user message (not just the last) so Turn 2 never mutates
            // Turn 1's tokens and bust the KV prefix cache.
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
            "stream": true
        ]

        let tools = ToolEngine.activeToolSchemas(settings: settings)
        if !tools.isEmpty {
            root["tools"] = tools
        }

        if let thinkVal = settings.thinkMode.apiValue {
            root["think"] = thinkVal
        }

        if settings.keepAlive == "0" {
            root["keep_alive"] = 0
        } else if !settings.keepAlive.isEmpty {
            root["keep_alive"] = settings.keepAlive
        }

        var options: [String: Any] = [:]
        if settings.numCtx > 0 {
            options["num_ctx"] = settings.numCtx
        }
        if settings.numBatch > 0 {
            options["num_batch"] = settings.numBatch
        }
        if settings.numPredict > 0 {
            options["num_predict"] = settings.numPredict
        }
        if settings.customSampling {
            options["temperature"] = (settings.temperature * 100).rounded() / 100
            options["top_p"] = (settings.topP * 100).rounded() / 100
            options["top_k"] = settings.topK
            options["min_p"] = (settings.minP * 100).rounded() / 100
            options["repeat_penalty"] = (settings.repeatPenalty * 100).rounded() / 100
            if let seed = Int(settings.seedText.trimmingCharacters(in: .whitespaces)), !settings.seedText.isEmpty {
                options["seed"] = seed
            }
        }
        let stops = settings.parsedStopSequences
        if !stops.isEmpty {
            options["stop"] = stops
        }
        if !options.isEmpty {
            root["options"] = options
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
        let url = try endpoint(host: host, path: "/api/chat")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = wireData

        let requestStart = DispatchTime.now().uptimeNanoseconds
        var firstContentNs: UInt64? = nil
        var firstTokenEvalNs: UInt64? = nil
        var streamedTokens = 0

        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: req)
        } catch {
            if (error as? CancellationError) != nil || (error as NSError).code == NSURLErrorCancelled {
                throw CancellationError()
            }
            throw OllamaError.serverUnreachable(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            var errorBody = Data()
            for try await byte in bytes {
                errorBody.append(byte)
                if errorBody.count > 4096 { break }
            }
            let text = String(data: errorBody, encoding: .utf8) ?? ""
            throw OllamaError.httpError(http.statusCode, text)
        }

        // Tracks inline <think>...</think> tags if a model emits them inside message.content
        var inlineThinkParser = InlineThinkParser()
        var receivedDone = false
        var queuedContent = ""
        var queuedThinking = ""
        var lastEmitNs: UInt64 = 0
        let emitIntervalNs: UInt64 = 45_000_000

        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard !line.isEmpty, let lineData = line.data(using: .utf8) else { continue }
            guard let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }

            if let errorMsg = json["error"] as? String {
                throw OllamaError.httpError(500, errorMsg)
            }

            let messageObj = json["message"] as? [String: Any]
            let rawContent = messageObj?["content"] as? String ?? ""
            let rawThinking = messageObj?["thinking"] as? String ?? ""

            var parsedToolCalls: [ToolCallRecord] = []
            if let rawTools = messageObj?["tool_calls"] as? [[String: Any]] {
                for tc in rawTools {
                    if let fn = tc["function"] as? [String: Any],
                       let name = fn["name"] as? String, !name.isEmpty {
                        let argsJSON: String
                        if let dict = fn["arguments"] as? [String: Any],
                           let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
                           let str = String(data: data, encoding: .utf8) {
                            argsJSON = str
                        } else if let str = fn["arguments"] as? String {
                            argsJSON = str
                        } else {
                            argsJSON = "{}"
                        }
                        let id = (tc["id"] as? String) ?? UUID().uuidString
                        parsedToolCalls.append(ToolCallRecord(id: id, name: name, argumentsJSON: argsJSON, status: .pending))
                    }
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
            if (!contentDelta.isEmpty || !thinkingDelta.isEmpty) {
                queuedContent.append(contentDelta)
                queuedThinking.append(thinkingDelta)
                streamedTokens += 1
                if firstTokenEvalNs == nil {
                    firstTokenEvalNs = now
                }
                if firstContentNs == nil && !contentDelta.isEmpty {
                    firstContentNs = now
                }
            }

            let isDone = (json["done"] as? Bool) ?? false
            if isDone { receivedDone = true }
            var metrics: InferenceMetrics? = nil

            if isDone {
                let flushed = inlineThinkParser.flush()
                queuedContent += flushed.content
                queuedThinking += flushed.thinking

                var m = InferenceMetrics()
                m.loadDurationNs = (json["load_duration"] as? NSNumber)?.int64Value ?? 0
                m.promptEvalCount = (json["prompt_eval_count"] as? NSNumber)?.intValue ?? 0
                m.promptEvalDurationNs = (json["prompt_eval_duration"] as? NSNumber)?.int64Value ?? 0
                m.evalCount = (json["eval_count"] as? NSNumber)?.intValue ?? 0
                m.evalDurationNs = (json["eval_duration"] as? NSNumber)?.int64Value ?? 0
                m.totalDurationNs = (json["total_duration"] as? NSNumber)?.int64Value ?? 0
                if let ttftNs = firstContentNs ?? firstTokenEvalNs {
                    m.clientTTFTMs = Double(ttftNs - requestStart) / 1_000_000.0
                }
                metrics = m
            } else if (!queuedContent.isEmpty || !queuedThinking.isEmpty),
                      (lastEmitNs == 0 || (now - lastEmitNs) >= emitIntervalNs),
                      let startEval = firstTokenEvalNs, now > startEval, streamedTokens > 2 {
                let elapsedSec = Double(now - startEval) / 1_000_000_000.0
                if elapsedSec > 0.05 {
                    var m = InferenceMetrics()
                    m.liveTokensPerSec = Double(streamedTokens) / elapsedSec
                    if let ttftNs = firstContentNs ?? firstTokenEvalNs {
                        m.clientTTFTMs = Double(ttftNs - requestStart) / 1_000_000.0
                    }
                    metrics = m
                }
            }

            let shouldEmit = isDone || !parsedToolCalls.isEmpty || ((!queuedContent.isEmpty || !queuedThinking.isEmpty) && (lastEmitNs == 0 || (now - lastEmitNs) >= emitIntervalNs))
            if shouldEmit {
                let cOut = queuedContent
                let tOut = queuedThinking
                queuedContent = ""
                queuedThinking = ""
                lastEmitNs = now
                await onUpdate(StreamChunkUpdate(
                    contentDelta: cOut,
                    thinkingDelta: tOut,
                    toolCalls: parsedToolCalls,
                    finalMetrics: metrics,
                    done: isDone
                ))
            }
        }

        if !receivedDone {
            throw OllamaError.httpError(500, "Ollama closed the stream before finishing. Check model memory or context size.")
        }
    }
}

/// Splits inline `<think>...</think>` blocks emitted inside `content` by legacy GGUF templates
/// without allocating heavy regexes on every streamed token.
struct InlineThinkParser {
    private var insideThink = false
    private var buffer = ""
    private let openTag = "<think>"
    private let closeTag = "</think>"

    mutating func feed(_ chunk: String) -> (content: String, thinking: String) {
        buffer.append(chunk)
        var outContent = ""
        var outThinking = ""

        while !buffer.isEmpty {
            if insideThink {
                if let range = buffer.range(of: closeTag) {
                    outThinking.append(String(buffer[..<range.lowerBound]))
                    buffer = String(buffer[range.upperBound...])
                    insideThink = false
                    // Trim leading newline immediately after </think>
                    if buffer.hasPrefix("\n") {
                        buffer.removeFirst()
                    }
                } else {
                    let keepTail = closeTag.count - 1
                    if buffer.count > keepTail {
                        let cutIdx = buffer.index(buffer.endIndex, offsetBy: -keepTail)
                        outThinking.append(String(buffer[..<cutIdx]))
                        buffer = String(buffer[cutIdx...])
                    }
                    break
                }
            } else {
                if let range = buffer.range(of: openTag) {
                    outContent.append(String(buffer[..<range.lowerBound]))
                    buffer = String(buffer[range.upperBound...])
                    insideThink = true
                } else {
                    let keepTail = openTag.count - 1
                    if buffer.count > keepTail {
                        let cutIdx = buffer.index(buffer.endIndex, offsetBy: -keepTail)
                        outContent.append(String(buffer[..<cutIdx]))
                        buffer = String(buffer[cutIdx...])
                    }
                    break
                }
            }
        }
        return (outContent, outThinking)
    }

    mutating func flush() -> (content: String, thinking: String) {
        defer { buffer = "" }
        if insideThink {
            return ("", buffer)
        } else {
            return (buffer, "")
        }
    }
}
