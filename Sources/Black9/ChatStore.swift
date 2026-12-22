import AppKit
import Combine
import Foundation

@MainActor
final class ChatStore: ObservableObject {
    @Published var threads: [ChatThread] = []
    @Published var selectedThreadID: UUID?
    @Published var availableModels: [OllamaTagModel] = []
    @Published var runningModels: [OllamaRunningModel] = []
    @Published var ollamaServerOnline: Bool = false
    @Published var mlxServerModels: [String] = []
    @Published var mlxCachedModels: [String] = []
    @Published var mlxServerOnline: Bool = false
    @Published var settings: RequestSettings = RequestSettings()

    @Published var isGenerating: Bool = false
    @Published var isRefreshingServer: Bool = false
    @Published var connectionError: String? = nil
    @Published var statusNotice: String? = nil

    @Published var lastWireJSON: String = ""
    @Published var lastMetrics: InferenceMetrics? = nil

    let hardware = SystemHardwareInfo.current()
    private let ollamaClient = OllamaClient()
    private let mlxClient = MLXClient()
    private var activeTask: Task<Void, Never>? = nil
    private var managedMLXProcess: Process? = nil
    private var managedOllamaProcess: Process? = nil

    private let maxToolRounds = 5
    private let appSupportDir: URL
    private let threadsURL: URL
    private let settingsURL: URL

    init() {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.appSupportDir = base.appendingPathComponent("Black9", isDirectory: true)
        if !fm.fileExists(atPath: appSupportDir.path) {
            for legacyName in ["Laminar", "OllaFast"] {
                let legacyDir = base.appendingPathComponent(legacyName, isDirectory: true)
                if fm.fileExists(atPath: legacyDir.path) {
                    try? fm.moveItem(at: legacyDir, to: appSupportDir)
                    break
                }
            }
        }
        self.threadsURL = appSupportDir.appendingPathComponent("threads.json")
        self.settingsURL = appSupportDir.appendingPathComponent("settings.json")

        try? fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        loadPersistedState()
        applyAppAppearance()

        if threads.isEmpty {
            let initial = ChatThread()
            threads = [initial]
            selectedThreadID = initial.id
        } else if selectedThreadID == nil {
            selectedThreadID = threads.first?.id
        }

        Task {
            await refreshServerState()
        }
    }

    var currentThreadIndex: Int? {
        guard let id = selectedThreadID else { return nil }
        return threads.firstIndex { $0.id == id }
    }

    var currentThread: ChatThread? {
        guard let idx = currentThreadIndex else { return nil }
        return threads[idx]
    }

    var activeModelName: String {
        switch settings.backend {
        case .ollama:
            if let m = currentThread?.model, !m.isEmpty, availableModels.contains(where: { $0.name == m }) || !m.hasPrefix("mlx-community/") {
                return m
            }
            return availableModels.first?.name ?? ""
        case .mlx:
            if let m = currentThread?.model, !m.isEmpty, m.contains("/") || mlxServerModels.contains(m) {
                return m
            }
            if !settings.mlxModel.isEmpty {
                return settings.mlxModel
            }
            return mlxCachedModels.first ?? ""
        }
    }

    var isActiveServerOnline: Bool {
        settings.backend == .ollama ? ollamaServerOnline : mlxServerOnline
    }

    var activeRunningModel: OllamaRunningModel? {
        guard settings.backend == .ollama else { return nil }
        let name = activeModelName
        guard !name.isEmpty else { return nil }
        return runningModels.first { $0.name == name || $0.model == name }
    }

    var allMLXModelOptions: [(id: String, label: String)] {
        var seen = Set<String>()
        var result: [(id: String, label: String)] = []
        for id in mlxCachedModels where seen.insert(id).inserted {
            result.append((id, id))
        }
        for id in mlxServerModels where id != "default_model" && seen.insert(id).inserted {
            result.append((id, id))
        }
        if !settings.mlxModel.isEmpty && seen.insert(settings.mlxModel).inserted {
            result.append((settings.mlxModel, settings.mlxModel))
        }
        return result
    }

    func previewWireJSON(draftPrompt: String) -> String {
        guard let thread = currentThread else { return "{}" }
        var previewMessages = thread.messages
        let trimmedDraft = draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDraft.isEmpty {
            previewMessages.append(ChatMessage(role: .user, content: trimmedDraft))
        }
        let model = activeModelName.isEmpty ? "<select-model>" : activeModelName
        switch settings.backend {
        case .ollama:
            return (try? ollamaClient.buildChatPayload(
                model: model,
                systemPrompt: thread.systemPrompt,
                history: previewMessages,
                settings: settings
            ).prettyJSON) ?? "{}"
        case .mlx:
            return (try? mlxClient.buildChatPayload(
                model: model,
                systemPrompt: thread.systemPrompt,
                history: previewMessages,
                settings: settings
            ).prettyJSON) ?? "{}"
        }
    }

    // MARK: - Thread & Workspace Management

    func switchBackend(_ newBackend: InferenceBackend) {
        guard settings.backend != newBackend else { return }
        stopGeneration()
        settings.backend = newBackend
        connectionError = nil
        statusNotice = nil
        saveSettings()

        if let idx = currentThreadIndex {
            switch newBackend {
            case .ollama:
                threads[idx].model = availableModels.first?.name ?? ""
            case .mlx:
                threads[idx].model = settings.mlxModel
            }
            saveThreads()
        }

        Task {
            await refreshServerState()
        }
    }

    func createNewThread() {
        let preferredModel = activeModelName
        let thread = ChatThread(model: preferredModel)
        threads.insert(thread, at: 0)
        selectedThreadID = thread.id
        saveThreads()
    }

    func renameThread(_ id: UUID, to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = threads.firstIndex(where: { $0.id == id }) else { return }
        threads[idx].title = trimmed
        saveThreads()
    }

    func deleteThread(_ id: UUID) {
        threads.removeAll { $0.id == id }
        if threads.isEmpty {
            let fresh = ChatThread(model: activeModelName)
            threads = [fresh]
            selectedThreadID = fresh.id
        } else if selectedThreadID == id {
            selectedThreadID = threads.first?.id
        }
        saveThreads()
    }

    func clearCurrentThread() {
        guard let idx = currentThreadIndex else { return }
        stopGeneration()
        threads[idx].messages.removeAll()
        threads[idx].title = "New Chat"
        threads[idx].updatedAt = Date()
        lastMetrics = nil
        saveThreads()
    }

    func setModelForCurrentThread(_ modelName: String) {
        guard let idx = currentThreadIndex else { return }
        threads[idx].model = modelName
        if settings.backend == .mlx && !modelName.isEmpty {
            settings.mlxModel = modelName
            saveSettings()
        }
        saveThreads()
    }

    func setSystemPromptForCurrentThread(_ prompt: String) {
        guard let idx = currentThreadIndex else { return }
        threads[idx].systemPrompt = prompt
        saveThreads()
    }

    func chooseWorkspaceFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Allow Read-Only Access"
        panel.message = "Select a folder that Black9's file tools may inspect (read-only)."
        if panel.runModal() == .OK, let url = panel.url {
            settings.workspaceFolderPath = url.path
            settings.enabledToolIDs.insert("list_workspace_files")
            settings.enabledToolIDs.insert("read_workspace_file")
            saveSettings()
        }
    }

    // MARK: - Server Actions

    func refreshServerState() async {
        isRefreshingServer = true
        defer { isRefreshingServer = false }

        switch settings.backend {
        case .ollama:
            do {
                async let tagsTask = ollamaClient.fetchTags(host: settings.host)
                async let psTask = ollamaClient.fetchRunning(host: settings.host)
                let (tags, ps) = try await (tagsTask, psTask)

                availableModels = tags
                runningModels = ps
                ollamaServerOnline = true
                connectionError = nil

                if let idx = currentThreadIndex, threads[idx].model.isEmpty, let first = tags.first {
                    threads[idx].model = first.name
                }
            } catch {
                ollamaServerOnline = false
                runningModels = []
                connectionError = nil
            }

        case .mlx:
            mlxCachedModels = MLXClient.discoverCachedModels()
            if !mlxCachedModels.isEmpty, !mlxCachedModels.contains(settings.mlxModel) {
                settings.mlxModel = mlxCachedModels[0]
                saveSettings()
            }
            do {
                let models = try await mlxClient.fetchModels(host: settings.mlxHost)
                mlxServerModels = models
                mlxServerOnline = true
                connectionError = nil
            } catch {
                mlxServerOnline = false
                mlxServerModels = []
                connectionError = nil
            }
        }
    }

    func refreshRunningOnly() async {
        guard settings.backend == .ollama else { return }
        do {
            runningModels = try await ollamaClient.fetchRunning(host: settings.host)
            ollamaServerOnline = true
        } catch {
            // Silent background refresh
        }
    }

    func toggleActiveServer() async {
        switch settings.backend {
        case .ollama:
            if ollamaServerOnline {
                await stopOllamaServer()
            } else {
                await startOllamaServer()
            }
        case .mlx:
            if mlxServerOnline {
                await stopLocalMLXServer()
            } else {
                await startLocalMLXServer()
            }
        }
    }

    func startOllamaServer() async {
        statusNotice = "Starting Ollama server..."
        connectionError = nil

        let fm = FileManager.default
        let ollamaBins = ["/usr/local/bin/ollama", "/opt/homebrew/bin/ollama"]
        if let bin = ollamaBins.first(where: { fm.isExecutableFile(atPath: $0) }) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bin)
            proc.arguments = ["serve"]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            if (try? proc.run()) != nil {
                managedOllamaProcess = proc
            }
        } else if fm.fileExists(atPath: "/Applications/Ollama.app") {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Ollama.app"))
        } else {
            connectionError = "Ollama binary or Ollama.app was not found."
            statusNotice = nil
            return
        }

        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 450_000_000)
            if (try? await ollamaClient.fetchTags(host: settings.host)) != nil {
                await refreshServerState()
                statusNotice = "Ollama server online"
                return
            }
        }
        await refreshServerState()
        if !ollamaServerOnline {
            connectionError = "Could not start Ollama server automatically. Try opening Ollama.app or running `ollama serve`."
            statusNotice = nil
        }
    }

    func stopOllamaServer() async {
        stopGeneration()
        if let proc = managedOllamaProcess, proc.isRunning {
            proc.terminate()
        }
        managedOllamaProcess = nil

        // Stop both Ollama.app and headless `ollama serve` cleanly
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.electron.ollama") {
            app.terminate()
        }
        let killer = Process()
        killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        killer.arguments = ["-x", "ollama"]
        killer.standardOutput = FileHandle.nullDevice
        killer.standardError = FileHandle.nullDevice
        try? killer.run()
        killer.waitUntilExit()

        try? await Task.sleep(nanoseconds: 350_000_000)
        ollamaServerOnline = false
        runningModels = []
        connectionError = nil
        statusNotice = "Ollama server stopped"
    }

    func stopLocalMLXServer() async {
        stopGeneration()
        if let proc = managedMLXProcess, proc.isRunning {
            proc.terminate()
        }
        managedMLXProcess = nil

        let killer = Process()
        killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        killer.arguments = ["-f", "mlx_lm.*server"]
        killer.standardOutput = FileHandle.nullDevice
        killer.standardError = FileHandle.nullDevice
        try? killer.run()
        killer.waitUntilExit()

        try? await Task.sleep(nanoseconds: 350_000_000)
        mlxServerOnline = false
        mlxServerModels = []
        connectionError = nil
        statusNotice = "MLX server stopped"
    }

    func startLocalMLXServer() async {
        let fm = FileManager.default
        let candidateBinaries = [
            "/opt/homebrew/opt/mlx-lm/bin/mlx_lm.server",
            "/opt/homebrew/bin/mlx_lm.server",
            "/usr/local/opt/mlx-lm/bin/mlx_lm.server",
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/black9-mlx/bin/mlx_lm.server").path,
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/laminar-mlx/bin/mlx_lm.server").path,
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/ollafast-mlx/bin/mlx_lm.server").path
        ]
        guard let serverBin = candidateBinaries.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            connectionError = "mlx-lm is not installed. Run `brew install mlx-lm` or Scripts/start_mlx_server.sh in Terminal."
            return
        }

        if let existing = managedMLXProcess, existing.isRunning {
            await refreshServerState()
            return
        }

        if hardware.totalMemoryGB <= 20 {
            var changed = false
            if settings.mlxPrefillStepSize > 1024 {
                settings.mlxPrefillStepSize = 1024
                changed = true
            }
            if settings.mlxPromptCacheSize > 2 {
                settings.mlxPromptCacheSize = 2
                changed = true
            }
            if settings.mlxPromptCacheGB > 1 {
                settings.mlxPromptCacheGB = 1
                changed = true
            }
            if changed { saveSettings() }
        }

        // Resolve the venv python from mlx_lm.server's shebang (or sibling python3) so we can
        // cap MLX's Metal free-buffer pool (default 1.5x RAM) and clear caches on OOM/error.
        let pythonExec: String = {
            if let text = try? String(contentsOfFile: serverBin, encoding: .utf8),
               let firstLine = text.split(separator: "\n", maxSplits: 1).first,
               firstLine.hasPrefix("#!") {
                let candidate = String(firstLine.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                if fm.isExecutableFile(atPath: candidate) { return candidate }
            }
            let libexecPy = "/opt/homebrew/opt/mlx-lm/libexec/bin/python"
            if fm.isExecutableFile(atPath: libexecPy) { return libexecPy }
            return serverBin
        }()

        let proc = Process()
        var args: [String] = []
        if pythonExec != serverBin {
            let pyBootstrap = """
            import gc, sys, mlx.core as mx, mlx_lm.server as s
            mx.set_cache_limit(128 * 1024 * 1024)
            _orig = s.ResponseGenerator._serve_single
            def _wrapped(self, request, stream):
                try:
                    return _orig(self, request, stream)
                finally:
                    limit = getattr(self.model_provider.cli_args, "prompt_cache_bytes", None)
                    if limit is not None:
                        self.prompt_cache.trim_to(n_bytes=limit)
                    gc.collect()
                    mx.clear_cache()
            s.ResponseGenerator._serve_single = _wrapped
            sys.argv[0] = "mlx_lm.server"
            sys.exit(s.main())
            """
            proc.executableURL = URL(fileURLWithPath: pythonExec)
            args.append(contentsOf: ["-c", pyBootstrap])
        } else {
            proc.executableURL = URL(fileURLWithPath: serverBin)
        }

        args.append(contentsOf: [
            "--host", "127.0.0.1",
            "--port", "8080",
            "--max-tokens", "4096",
            "--temp", "0.6",
            "--min-p", "0.05",
            "--prefill-step-size", "\(settings.mlxPrefillStepSize)",
            "--prompt-cache-size", "\(settings.mlxPromptCacheSize)",
            "--model", activeModelName
        ])
        if let kvBits = settings.mlxKVCacheMode.cliBits {
            args.append(contentsOf: ["--kv-bits", "\(kvBits)", "--quantized-kv-start", "512"])
        }
        if settings.mlxPromptCacheGB > 0 {
            args.append(contentsOf: ["--prompt-cache-bytes", "\(settings.mlxPromptCacheGB)G"])
        }
        proc.arguments = args
        proc.standardOutput = FileHandle.nullDevice
        let logPath = "/tmp/black9-mlx-server.log"
        FileManager.default.createFile(atPath: logPath, contents: nil)
        proc.standardError = FileHandle(forWritingAtPath: logPath) ?? FileHandle.nullDevice

        do {
            try proc.run()
            managedMLXProcess = proc
            statusNotice = "Starting MLX server (loading \(activeModelName))..."
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 600_000_000)
                if (try? await mlxClient.fetchModels(host: settings.mlxHost)) != nil {
                    await refreshServerState()
                    statusNotice = "MLX server online"
                    return
                }
            }
            await refreshServerState()
        } catch {
            connectionError = "Failed to start MLX server: \(error.localizedDescription)"
        }
    }

    func restartLocalMLXServer() async {
        saveSettings()
        if let proc = managedMLXProcess, proc.isRunning {
            proc.terminate()
            managedMLXProcess = nil
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        await startLocalMLXServer()
    }

    func warmupSelectedModel() async {
        guard settings.backend == .ollama else { return }
        let model = activeModelName
        guard !model.isEmpty else { return }
        statusNotice = "Loading \(model) into memory..."
        do {
            let keep = settings.keepAlive == "0" ? "30m" : settings.keepAlive
            try await ollamaClient.setModelResidency(host: settings.host, model: model, keepAlive: keep, numCtx: settings.numCtx)
            await refreshRunningOnly()
            statusNotice = "\(model) warm in memory"
        } catch {
            statusNotice = "Warmup failed: \(error.localizedDescription)"
        }
    }

    func unloadSelectedModel() async {
        guard settings.backend == .ollama else { return }
        let model = activeModelName
        guard !model.isEmpty else { return }
        do {
            try await ollamaClient.setModelResidency(host: settings.host, model: model, keepAlive: "0", numCtx: 0)
            await refreshRunningOnly()
            statusNotice = "Unloaded \(model) from VRAM"
        } catch {
            statusNotice = "Unload failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Chat Streaming & Tool Calling Loop

    func sendPrompt(_ rawText: String) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let threadIdx = currentThreadIndex else { return }

        let model = activeModelName
        guard !model.isEmpty else {
            connectionError = settings.backend == .ollama
                ? "No Ollama model selected. Pull a model and click Refresh."
                : "No MLX model selected."
            return
        }

        if threads[threadIdx].model != model {
            threads[threadIdx].model = model
        }

        stopGeneration()

        let userMsg = ChatMessage(role: .user, content: trimmed)
        threads[threadIdx].messages.append(userMsg)

        if threads[threadIdx].title == "New Chat" {
            let singleLine = trimmed.replacingOccurrences(of: "\n", with: " ")
            threads[threadIdx].title = String(singleLine.prefix(42))
        }
        threads[threadIdx].updatedAt = Date()

        startAssistantStream(threadID: threads[threadIdx].id, model: model, round: 0)
    }

    func regenerateLast() {
        guard let idx = currentThreadIndex else { return }
        guard !threads[idx].messages.isEmpty else { return }

        stopGeneration()
        // Drop trailing assistant & tool messages back to the last user prompt
        while let last = threads[idx].messages.last, last.role == .assistant || last.role == .tool {
            threads[idx].messages.removeLast()
        }
        guard threads[idx].messages.last?.role == .user else { return }

        let model = activeModelName
        guard !model.isEmpty else { return }
        startAssistantStream(threadID: threads[idx].id, model: model, round: 0)
    }

    func approvePendingTools(threadID: UUID, messageID: UUID) {
        guard let tIdx = threads.firstIndex(where: { $0.id == threadID }),
              let mIdx = threads[tIdx].messages.firstIndex(where: { $0.id == messageID }) else { return }
        let model = activeModelName
        guard !model.isEmpty else { return }

        isGenerating = true
        let calls = threads[tIdx].messages[mIdx].toolCalls
        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.executeToolCallsAndContinue(
                threadID: threadID,
                assistantID: messageID,
                calls: calls,
                model: model,
                round: 1
            )
        }
    }

    func denyPendingTools(threadID: UUID, messageID: UUID) {
        guard let tIdx = threads.firstIndex(where: { $0.id == threadID }),
              let mIdx = threads[tIdx].messages.firstIndex(where: { $0.id == messageID }) else { return }
        for idx in threads[tIdx].messages[mIdx].toolCalls.indices {
            threads[tIdx].messages[mIdx].toolCalls[idx].status = .denied
            threads[tIdx].messages[mIdx].toolCalls[idx].result = "Denied by user."
        }
        for tc in threads[tIdx].messages[mIdx].toolCalls {
            threads[tIdx].messages.append(ChatMessage(
                role: .tool,
                content: "User denied execution of tool '\(tc.name)'. Answer without using this tool.",
                toolName: tc.name,
                toolCallID: tc.id
            ))
        }
        saveThreads()
        let model = activeModelName
        if !model.isEmpty {
            startAssistantStream(threadID: threadID, model: model, round: 1)
        }
    }

    func stopGeneration() {
        activeTask?.cancel()
        activeTask = nil
        isGenerating = false
    }

    func terminateManagedProcesses() {
        if let proc = managedMLXProcess, proc.isRunning {
            proc.terminate()
        }
        managedMLXProcess = nil
        if let proc = managedOllamaProcess, proc.isRunning {
            proc.terminate()
        }
        managedOllamaProcess = nil
    }

    private func startAssistantStream(threadID: UUID, model: String, round: Int) {
        guard let idx = threads.firstIndex(where: { $0.id == threadID }) else { return }
        let systemPrompt = threads[idx].systemPrompt
        let history = threads[idx].messages

        let assistantMsg = ChatMessage(role: .assistant, content: "")
        let assistantID = assistantMsg.id
        threads[idx].messages.append(assistantMsg)

        let backend = settings.backend
        let built: (wireData: Data, prettyJSON: String)
        do {
            switch backend {
            case .ollama:
                built = try ollamaClient.buildChatPayload(
                    model: model,
                    systemPrompt: systemPrompt,
                    history: history,
                    settings: settings
                )
            case .mlx:
                built = try mlxClient.buildChatPayload(
                    model: model,
                    systemPrompt: systemPrompt,
                    history: history,
                    settings: settings
                )
            }
        } catch {
            updateAssistantMessage(threadID: threadID, messageID: assistantID) { msg in
                msg.content = "Failed to encode request: \(error.localizedDescription)"
                msg.isError = true
            }
            return
        }

        lastWireJSON = built.prettyJSON
        saveSettings()
        saveThreads()

        isGenerating = true
        connectionError = nil
        statusNotice = nil

        let host = (backend == .ollama) ? settings.host : settings.mlxHost
        let wireData = built.wireData

        activeTask = Task { [weak self] in
            guard let self else { return }
            var pendingContent = ""
            var pendingThinking = ""
            var collectedTools: [ToolCallRecord] = []
            var pendingMetrics: InferenceMetrics? = nil
            var lastFlushNs: UInt64 = 0
            let flushIntervalNs: UInt64 = 40_000_000

            let updateHandler: @Sendable (StreamChunkUpdate) async -> Void = { update in
                await MainActor.run {
                    pendingContent.append(update.contentDelta)
                    pendingThinking.append(update.thinkingDelta)
                    if !update.toolCalls.isEmpty {
                        collectedTools.append(contentsOf: update.toolCalls)
                    }
                    if let m = update.finalMetrics {
                        pendingMetrics = m
                    }

                    let now = DispatchTime.now().uptimeNanoseconds
                    if update.done || !update.toolCalls.isEmpty || (now - lastFlushNs) >= flushIntervalNs {
                        let contentToFlush = pendingContent
                        let thinkingToFlush = pendingThinking
                        let metricsToFlush = pendingMetrics
                        let toolsSnapshot = collectedTools
                        pendingContent = ""
                        pendingThinking = ""
                        lastFlushNs = now

                        self.updateAssistantMessage(threadID: threadID, messageID: assistantID, touchTimestamp: false) { msg in
                            if !contentToFlush.isEmpty { msg.content.append(contentToFlush) }
                            if !thinkingToFlush.isEmpty { msg.thinking.append(thinkingToFlush) }
                            if !toolsSnapshot.isEmpty { msg.toolCalls = toolsSnapshot }
                            if let m = metricsToFlush {
                                msg.metrics = m
                                self.lastMetrics = m
                            }
                        }
                    }
                }
            }

            do {
                switch backend {
                case .ollama:
                    try await self.ollamaClient.streamChat(host: host, wireData: wireData, onUpdate: updateHandler)
                case .mlx:
                    try await self.mlxClient.streamChat(host: host, wireData: wireData, onUpdate: updateHandler)
                }

                if !pendingContent.isEmpty || !pendingThinking.isEmpty || pendingMetrics != nil || !collectedTools.isEmpty {
                    self.updateAssistantMessage(threadID: threadID, messageID: assistantID) { msg in
                        msg.content.append(pendingContent)
                        msg.thinking.append(pendingThinking)
                        if !collectedTools.isEmpty { msg.toolCalls = collectedTools }
                        if let m = pendingMetrics {
                            msg.metrics = m
                            self.lastMetrics = m
                        }
                    }
                }

                if !collectedTools.isEmpty && round < self.maxToolRounds {
                    if self.settings.toolRequireApproval {
                        self.updateAssistantMessage(threadID: threadID, messageID: assistantID, touchTimestamp: false) { msg in
                            for i in msg.toolCalls.indices {
                                msg.toolCalls[i].status = .awaitingApproval
                            }
                        }
                        self.isGenerating = false
                        self.activeTask = nil
                        self.saveThreads()
                        return
                    } else {
                        await self.executeToolCallsAndContinue(
                            threadID: threadID,
                            assistantID: assistantID,
                            calls: collectedTools,
                            model: model,
                            round: round + 1
                        )
                        return
                    }
                }

                self.isGenerating = false
                self.activeTask = nil
                self.saveThreads()
                await self.refreshRunningOnly()
            } catch is CancellationError {
                self.updateAssistantMessage(threadID: threadID, messageID: assistantID) { msg in
                    if !pendingContent.isEmpty { msg.content.append(pendingContent) }
                    if !pendingThinking.isEmpty { msg.thinking.append(pendingThinking) }
                    if msg.content.isEmpty && msg.thinking.isEmpty && msg.toolCalls.isEmpty {
                        msg.content = "[Stopped]"
                    }
                }
                self.isGenerating = false
                self.activeTask = nil
                self.saveThreads()
            } catch {
                self.updateAssistantMessage(threadID: threadID, messageID: assistantID) { msg in
                    if msg.content.isEmpty {
                        msg.content = error.localizedDescription
                        msg.isError = true
                    } else {
                        msg.content.append("\n\n[Error: \(error.localizedDescription)]")
                    }
                }
                self.connectionError = error.localizedDescription
                self.isGenerating = false
                self.activeTask = nil
                self.saveThreads()
            }
        }
    }

    private func executeToolCallsAndContinue(
        threadID: UUID,
        assistantID: UUID,
        calls: [ToolCallRecord],
        model: String,
        round: Int
    ) async {
        let currentSettings = settings
        for (i, tc) in calls.enumerated() {
            if Task.isCancelled { return }
            updateAssistantMessage(threadID: threadID, messageID: assistantID) { msg in
                if i < msg.toolCalls.count {
                    msg.toolCalls[i].status = .running
                }
            }

            let startNs = DispatchTime.now().uptimeNanoseconds
            let output = await ToolEngine.execute(name: tc.name, argumentsJSON: tc.argumentsJSON, settings: currentSettings)
            let durationMs = Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000.0
            let failed = output.hasPrefix("Error:") || output.hasPrefix("Blocked:")

            updateAssistantMessage(threadID: threadID, messageID: assistantID) { msg in
                if i < msg.toolCalls.count {
                    msg.toolCalls[i].result = output
                    msg.toolCalls[i].durationMs = durationMs
                    msg.toolCalls[i].status = failed ? .failed : .completed
                }
            }

            if let tIdx = threads.firstIndex(where: { $0.id == threadID }) {
                threads[tIdx].messages.append(ChatMessage(
                    role: .tool,
                    content: output,
                    toolName: tc.name,
                    toolCallID: tc.id
                ))
            }
        }

        saveThreads()
        if !Task.isCancelled {
            startAssistantStream(threadID: threadID, model: model, round: round)
        }
    }

    private func updateAssistantMessage(threadID: UUID, messageID: UUID, touchTimestamp: Bool = true, mutate: (inout ChatMessage) -> Void) {
        guard let tIdx = threads.firstIndex(where: { $0.id == threadID }) else { return }
        guard let mIdx = threads[tIdx].messages.firstIndex(where: { $0.id == messageID }) else { return }
        mutate(&threads[tIdx].messages[mIdx])
        if touchTimestamp {
            threads[tIdx].updatedAt = Date()
        }
    }

    // MARK: - Persistence

    func saveSettings() {
        applyAppAppearance()
        if let data = try? JSONEncoder().encode(settings) {
            try? data.write(to: settingsURL, options: .atomic)
        }
    }

    func applyAppAppearance() {
        switch settings.theme {
        case .system:
            NSApp.appearance = nil
        case .white:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .black:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func saveThreads() {
        if let data = try? JSONEncoder().encode(threads) {
            try? data.write(to: threadsURL, options: .atomic)
        }
    }

    private func loadPersistedState() {
        if let data = try? Data(contentsOf: settingsURL),
           let decoded = try? JSONDecoder().decode(RequestSettings.self, from: data) {
            self.settings = decoded
        }
        if let data = try? Data(contentsOf: threadsURL),
           let decoded = try? JSONDecoder().decode([ChatThread].self, from: data) {
            self.threads = decoded
            self.selectedThreadID = decoded.first?.id
        }
    }
}
