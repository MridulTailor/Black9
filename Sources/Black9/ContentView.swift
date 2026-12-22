import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: ChatStore
    @State private var draftPrompt: String = ""
    @State private var searchQuery: String = ""
    @State private var showInspector: Bool = false
    @State private var showSystemPrompt: Bool = false
    @State private var showHardwareGuide: Bool = false
    @State private var showContextPopover: Bool = false
    @State private var showStatusPopover: Bool = false
    @State private var renamingThreadID: UUID? = nil
    @State private var renameText: String = ""
    @State private var sidebarVisibility: NavigationSplitViewVisibility = .automatic

    private var filteredThreads: [ChatThread] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.threads }
        return store.threads.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.model.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $sidebarVisibility) {
            sidebarView
                .navigationSplitViewColumnWidth(min: 205, ideal: 235, max: 300)
        } detail: {
            HStack(spacing: 0) {
                mainChatColumn
                if showInspector {
                    Divider()
                    InspectorView(store: store, draftPrompt: draftPrompt)
                }
            }
        }
        .sheet(isPresented: $showHardwareGuide) {
            HardwareGuideView(store: store)
                .preferredColorScheme(store.settings.theme.colorScheme)
        }
        .alert("Rename Chat", isPresented: Binding(
            get: { renamingThreadID != nil },
            set: { if !$0 { renamingThreadID = nil } }
        )) {
            TextField("Chat title", text: $renameText)
            Button("Cancel", role: .cancel) { renamingThreadID = nil }
            Button("Save") {
                if let id = renamingThreadID {
                    store.renameThread(id, to: renameText)
                }
                renamingThreadID = nil
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                modelControls
                Divider()
                statusPill
                Button {
                    showHardwareGuide = true
                } label: {
                    Label("Speed Guide", systemImage: "gauge.with.dots.needle.67percent")
                }
                .help("Local Hardware & Speed Guide")

                Menu {
                    ForEach(AppTheme.allCases) { mode in
                        Button {
                            store.settings.theme = mode
                            store.saveSettings()
                        } label: {
                            HStack {
                                Label(mode.label, systemImage: mode.icon)
                                if store.settings.theme == mode {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("Theme: \(store.settings.theme.label)", systemImage: store.settings.theme.icon)
                }
                .help("Switch appearance (System / White / Black)")

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showInspector.toggle()
                    }
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .help("Toggle Controls, Tools & Wire JSON Inspector")
            }
        }
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Chats")
                    .font(.headline)
                Spacer()
                Button {
                    store.createNewThread()
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("n", modifiers: .command)
                .help("New Chat (⌘N)")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search chats...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(filteredThreads) { thread in
                        SidebarThreadRow(
                            thread: thread,
                            isSelected: store.selectedThreadID == thread.id,
                            onSelect: { store.selectedThreadID = thread.id },
                            onRename: {
                                renameText = thread.title
                                renamingThreadID = thread.id
                            },
                            onDelete: { store.deleteThread(thread.id) }
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }

            Divider()

            HStack(spacing: 6) {
                Image(systemName: "lock.shield")
                    .font(.caption2)
                    .foregroundStyle(.green)
                Text("On-Device · Private")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(store.settings.backend.label)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Toolbar Controls

    @ViewBuilder
    private var modelControls: some View {
        HStack(spacing: 6) {
            Picker("Engine", selection: Binding(
                get: { store.settings.backend },
                set: { store.switchBackend($0) }
            )) {
                ForEach(InferenceBackend.allCases) { b in
                    Text(b.label).tag(b)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 118)
            .help("Switch between local Ollama and native Apple MLX")

            if store.settings.backend == .ollama {
                Picker("Model", selection: Binding(
                    get: { store.activeModelName },
                    set: { store.setModelForCurrentThread($0) }
                )) {
                    if store.availableModels.isEmpty {
                        Text("No models").tag("")
                    } else {
                        ForEach(store.availableModels) { m in
                            Text(m.badgeText.isEmpty ? m.name : "\(m.name) (\(m.badgeText))")
                                .tag(m.name)
                        }
                    }
                }
                .frame(maxWidth: 250)
                .help("Select local Ollama model")
            } else {
                Picker("MLX Model", selection: Binding(
                    get: { store.activeModelName },
                    set: { store.setModelForCurrentThread($0) }
                )) {
                    if store.allMLXModelOptions.isEmpty {
                        Text("No cached MLX models").tag("")
                    } else {
                        ForEach(store.allMLXModelOptions, id: \.id) { opt in
                            Text(opt.label).tag(opt.id)
                        }
                    }
                }
                .frame(maxWidth: 270)
                .help("Locally downloaded MLX models")
            }

            Button {
                Task { await store.refreshServerState() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .disabled(store.isRefreshingServer)
            .help("Refresh backend status & models")

            Button {
                Task { await store.toggleActiveServer() }
            } label: {
                Label(
                    store.isActiveServerOnline ? "Stop" : "Start",
                    systemImage: store.isActiveServerOnline ? "power.circle.fill" : "power.circle"
                )
            }
            .tint(store.isActiveServerOnline ? .green : .secondary)
            .help(store.isActiveServerOnline
                  ? "Turn off \(store.settings.backend.label) server"
                  : "Turn on \(store.settings.backend.label) server")
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        Button {
            showStatusPopover.toggle()
        } label: {
            if store.settings.backend == .mlx {
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.mlxServerOnline ? Color.green : Color.secondary.opacity(0.6))
                        .frame(width: 7, height: 7)
                    Text(store.mlxServerOnline ? "MLX · Metal" : "MLX · Off")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            } else if let rm = store.activeRunningModel {
                HStack(spacing: 5) {
                    Circle()
                        .fill(rm.isFullyInVRAM ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(String(format: "%.1fGB · %d%% GPU", rm.vramGB, rm.gpuPercent))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            } else {
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.ollamaServerOnline ? Color.green.opacity(0.8) : Color.secondary.opacity(0.6))
                        .frame(width: 7, height: 7)
                    Text(store.ollamaServerOnline ? "Ollama · Ready" : "Ollama · Off")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            }
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showStatusPopover) {
            statusPopoverView
        }
        .help("Server power & memory controls")
    }

    private var statusPopoverView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(store.settings.backend == .ollama ? "Ollama Server" : "Apple MLX Server")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(store.isActiveServerOnline ? "Running" : "Off")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(store.isActiveServerOnline ? .green : .secondary)
            }

            if store.settings.backend == .ollama {
                if !store.ollamaServerOnline {
                    Text("Ollama server is currently stopped.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let rm = store.activeRunningModel {
                    Text(String(format: "Loaded: %.2f / %.2f GB (%d%% GPU)", rm.vramGB, rm.totalGB, rm.gpuPercent))
                        .font(.caption)
                        .foregroundStyle(rm.isFullyInVRAM ? .green : .orange)
                } else {
                    Text("Server is running (model loads on first prompt).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button(store.ollamaServerOnline ? "Turn Off" : "Turn On") {
                        showStatusPopover = false
                        Task { await store.toggleActiveServer() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(store.ollamaServerOnline ? .red : .accentColor)

                    if store.ollamaServerOnline {
                        Button {
                            showStatusPopover = false
                            Task { await store.warmupSelectedModel() }
                        } label: {
                            Label("Warm", systemImage: "flame")
                        }
                        .disabled(store.activeModelName.isEmpty)

                        Button {
                            showStatusPopover = false
                            Task { await store.unloadSelectedModel() }
                        } label: {
                            Label("Unload", systemImage: "eject")
                        }
                        .disabled(store.activeModelName.isEmpty)
                    }
                }
                .controlSize(.small)
            } else {
                Text(store.mlxServerOnline ? "mlx_lm.server is running on \(store.settings.mlxHost)" : "MLX server is currently stopped.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button(store.mlxServerOnline ? "Turn Off" : "Turn On") {
                        showStatusPopover = false
                        Task { await store.toggleActiveServer() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(store.mlxServerOnline ? .red : .accentColor)

                    if store.mlxServerOnline {
                        Button("Restart") {
                            showStatusPopover = false
                            Task { await store.restartLocalMLXServer() }
                        }
                    }
                }
                .controlSize(.small)
            }

            Divider()
            Button("Open Hardware & Speed Guide...") {
                showStatusPopover = false
                showHardwareGuide = true
            }
            .buttonStyle(.link)
            .font(.caption)
        }
        .padding(12)
        .frame(width: 280)
    }

    // MARK: - Main Chat Column

    private var canvasBackground: Color {
        store.settings.theme == .black
        ? Color(red: 0.035, green: 0.04, blue: 0.05)
        : Color(nsColor: .windowBackgroundColor)
    }

    private var composerCardBackground: Color {
        store.settings.theme == .black
        ? Color(red: 0.065, green: 0.072, blue: 0.09)
        : Color(nsColor: .textBackgroundColor)
    }

    private var mainChatColumn: some View {
        VStack(spacing: 0) {
            quickControlStrip
            Divider()

            if let error = store.connectionError {
                bannerBar(text: error, isError: true)
            } else if let notice = store.statusNotice {
                bannerBar(text: notice, isError: false)
            } else if !store.isActiveServerOnline {
                offlineServerBar
            }

            if showSystemPrompt, let thread = store.currentThread {
                systemPromptEditor(currentValue: thread.systemPrompt)
                Divider()
            }

            messageFeed
            if let pendingMsg = pendingApprovalMessage, let tid = store.selectedThreadID {
                Divider()
                stickyToolApprovalBar(threadID: tid, message: pendingMsg)
            }
            Divider()
            composerView
        }
        .background(canvasBackground)
    }

    private var pendingApprovalMessage: ChatMessage? {
        store.currentThread?.messages.last { msg in
            msg.role == .assistant && msg.toolCalls.contains(where: { $0.status == .awaitingApproval })
        }
    }

    private func stickyToolApprovalBar(threadID: UUID, message: ChatMessage) -> some View {
        let awaiting = message.toolCalls.filter { $0.status == .awaitingApproval }
        return HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Permission required to run \(awaiting.count == 1 ? awaiting[0].name : "\(awaiting.count) tools")")
                    .font(.caption.weight(.semibold))
                if let first = awaiting.first {
                    Text(first.argumentsJSON.replacingOccurrences(of: "\\/", with: "/"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Button("Deny", role: .cancel) {
                store.denyPendingTools(threadID: threadID, messageID: message.id)
            }
            .controlSize(.small)

            Button("Allow & Run") {
                store.approvePendingTools(threadID: threadID, messageID: message.id)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.orange.opacity(0.12))
    }

    private var quickControlStrip: some View {
        HStack(spacing: 8) {
            // Tools pill
            Button {
                store.settings.toolsEnabled.toggle()
                store.saveSettings()
            } label: {
                let count = ToolEngine.activeToolCount(settings: store.settings)
                HStack(spacing: 5) {
                    Image(systemName: store.settings.toolsEnabled ? "wrench.and.screwdriver.fill" : "wrench.and.screwdriver")
                        .font(.caption2)
                    Text(store.settings.toolsEnabled ? "Tools: \(count)" : "Tools: Off")
                        .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(store.settings.toolsEnabled ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                .foregroundStyle(store.settings.toolsEnabled ? Color.accentColor : Color.secondary)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Toggle built-in free open-source tools (configure in Inspector -> Tools)")

            // Reasoning pill
            Picker("Reasoning", selection: $store.settings.thinkMode) {
                ForEach(ThinkMode.allCases) { mode in
                    Text(mode.label.replacingOccurrences(of: "Think:", with: "Reasoning:")).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .controlSize(.small)
            .onChange(of: store.settings.thinkMode) { _, _ in store.saveSettings() }
            .help("Controls model reasoning tokens (Off gives fastest Time-to-First-Token)")

            // Context & Keep-Alive pill (Ollama)
            if store.settings.backend == .ollama {
                Button {
                    showContextPopover.toggle()
                } label: {
                    let ctxLabel = store.settings.numCtx == 0 ? "Auto Ctx" : "\(store.settings.numCtx / 1024)K Ctx"
                    let keepLabel = store.settings.keepAlive == "-1" ? "Pinned" : store.settings.keepAlive
                    HStack(spacing: 4) {
                        Image(systemName: "memorychip")
                            .font(.caption2)
                        Text("\(ctxLabel) · \(keepLabel)")
                            .font(.caption)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showContextPopover) {
                    contextPopoverView
                }
                .help("Adjust Ollama context window & memory residency")
            }

            // System prompt toggle pill
            Button {
                withAnimation(.easeInOut(duration: 0.12)) {
                    showSystemPrompt.toggle()
                }
            } label: {
                let hasSys = !(store.currentThread?.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                HStack(spacing: 4) {
                    Image(systemName: hasSys ? "text.bubble.fill" : "text.bubble")
                        .font(.caption2)
                    Text(hasSys ? "System: Active" : "System")
                        .font(.caption)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(hasSys ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                .foregroundStyle(hasSys ? Color.accentColor : Color.secondary)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Optional system prompt (leave blank for lowest prefill latency)")

            Spacer()

            Button("Clear") {
                store.clearCurrentThread()
            }
            .controlSize(.small)
            .keyboardShortcut("k", modifiers: .command)
            .disabled(store.currentThread?.messages.isEmpty ?? true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(canvasBackground)
    }

    private var contextPopoverView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Context & Memory")
                .font(.subheadline.weight(.semibold))

            HStack {
                Text("Context Window")
                    .font(.caption)
                Spacer()
                Picker("", selection: $store.settings.numCtx) {
                    Text("2048").tag(2048)
                    Text("4096").tag(4096)
                    Text("8192").tag(8192)
                    Text("16384").tag(16384)
                    Text("32768").tag(32768)
                    Text("Model Default").tag(0)
                }
                .labelsHidden()
                .frame(width: 120)
                .onChange(of: store.settings.numCtx) { _, _ in store.saveSettings() }
            }

            HStack {
                Text("Keep Resident")
                    .font(.caption)
                Spacer()
                Picker("", selection: $store.settings.keepAlive) {
                    Text("5 min").tag("5m")
                    Text("30 min").tag("30m")
                    Text("2 hours").tag("2h")
                    Text("Pin Forever").tag("-1")
                    Text("Unload After").tag("0")
                }
                .labelsHidden()
                .frame(width: 120)
                .onChange(of: store.settings.keepAlive) { _, _ in store.saveSettings() }
            }

            Text("Keep context steady across turns so Ollama reuses its KV prefix cache.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(width: 265)
    }

    private var offlineServerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "power.circle")
                .foregroundStyle(.secondary)
            Text("\(store.settings.backend.label) server is off.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Turn On \(store.settings.backend.label)") {
                Task { await store.toggleActiveServer() }
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04))
    }

    private func bannerBar(text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(isError ? .red : .blue)
            Text(text)
                .font(.caption)
                .lineLimit(2)
            Spacer()
            Button("Dismiss") {
                if isError { store.connectionError = nil } else { store.statusNotice = nil }
            }
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isError ? Color.red.opacity(0.1) : Color.blue.opacity(0.08))
    }

    private func systemPromptEditor(currentValue: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("System Prompt (leave blank for minimum prefill latency & full KV reuse)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if !currentValue.isEmpty {
                    Button("Clear") {
                        store.setSystemPromptForCurrentThread("")
                    }
                    .controlSize(.mini)
                }
            }
            TextField(
                "Optional concise instruction...",
                text: Binding(
                    get: { store.currentThread?.systemPrompt ?? "" },
                    set: { store.setSystemPromptForCurrentThread($0) }
                ),
                axis: .vertical
            )
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12))
            .lineLimit(1...4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
    }

    private var messageFeed: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Non-lazy VStack prevents SwiftUI offscreen height underestimation
                // when switching between existing chats.
                VStack(alignment: .leading, spacing: 14) {
                    let allMessages = store.currentThread?.messages ?? []
                    let visibleMessages = allMessages.filter { $0.role != .tool }
                    if visibleMessages.isEmpty {
                        emptyStateView
                    } else {
                        ForEach(visibleMessages) { msg in
                            MessageBubbleView(
                                message: msg,
                                isLastAssistant: msg.id == visibleMessages.last?.id && msg.role == .assistant,
                                isGenerating: store.isGenerating,
                                onRegenerate: { store.regenerateLast() },
                                onApproveTools: {
                                    if let tid = store.selectedThreadID {
                                        store.approvePendingTools(threadID: tid, messageID: msg.id)
                                    }
                                },
                                onDenyTools: {
                                    if let tid = store.selectedThreadID {
                                        store.denyPendingTools(threadID: tid, messageID: msg.id)
                                    }
                                }
                            )
                            .id(msg.id)
                        }
                    }
                    Color.clear.frame(height: 1).id("BOTTOM_ANCHOR")
                }
                .padding(16)
            }
            .id(store.selectedThreadID)
            .defaultScrollAnchor(.bottom)
            .onChange(of: store.currentThread?.messages.last?.content) { _, _ in
                if store.isGenerating {
                    proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
                }
            }
            .onChange(of: store.currentThread?.messages.count) { _, _ in
                if store.isGenerating {
                    proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
                }
            }
        }
    }

    private var emptyStateView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "bolt.shield.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Black9")
                        .font(.title2.weight(.bold))
                    Text("\(store.settings.backend.label) · \(store.activeModelName.isEmpty ? "Select a model above" : store.activeModelName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Label("On-Device", systemImage: "lock.fill")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.14))
                    .foregroundStyle(.green)
                    .clipShape(Capsule())
            }

            Text("Zero-bloat local chat with direct wire control, live tok/s telemetry, and optional sandboxed open-source tools.")
                .font(.callout)
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                starterCard(
                    icon: "cpu",
                    title: "Explain a concept",
                    prompt: "Explain how DNS resolution works step by step in plain English."
                )
                starterCard(
                    icon: "function",
                    title: "Run exact math (Tools)",
                    prompt: "Calculate sqrt(144) + 2^10 and tell me today's local date and time.",
                    enableTools: true
                )
                starterCard(
                    icon: "book.closed",
                    title: "Research via Wikipedia",
                    prompt: "Look up Apple MLX on Wikipedia and summarize its key advantages.",
                    enableTools: true
                )
                starterCard(
                    icon: "chevron.left.forwardslash.chevron.right",
                    title: "Write clean code",
                    prompt: "Write a fast, thread-safe LRU cache in Swift with O(1) get and put."
                )
            }

            HStack(spacing: 10) {
                Button("Open Speed Guide") {
                    showHardwareGuide = true
                }
                .controlSize(.small)

                Button("Configure Tools & Inspector") {
                    showInspector = true
                }
                .controlSize(.small)
            }
        }
        .padding(22)
        .frame(maxWidth: 640, alignment: .leading)
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
        .padding(.top, 24)
    }

    private func starterCard(icon: String, title: String, prompt: String, enableTools: Bool = false) -> some View {
        Button {
            if enableTools && !store.settings.toolsEnabled {
                store.settings.toolsEnabled = true
                store.saveSettings()
            }
            store.sendPrompt(prompt)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                    Text(title)
                        .font(.caption.weight(.semibold))
                    Spacer()
                }
                Text(prompt)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.7))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var composerView: some View {
        let estimatedTokens = max(0, draftPrompt.count / 4)
        return VStack(spacing: 6) {
            VStack(spacing: 0) {
                TextEditor(text: $draftPrompt)
                    .font(.system(size: 13.5))
                    .frame(minHeight: 42, maxHeight: 150)
                    .fixedSize(horizontal: false, vertical: true)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                    .onKeyPress(phases: .down) { press in
                        if press.key == .return {
                            if press.modifiers.contains(.command) {
                                submitDraft()
                                return .handled
                            }
                            if store.settings.sendOnReturn && !press.modifiers.contains(.shift) {
                                submitDraft()
                                return .handled
                            }
                        }
                        return .ignored
                    }

                HStack(spacing: 8) {
                    if store.settings.toolsEnabled {
                        Label("\(ToolEngine.activeToolCount(settings: store.settings)) tools ready", systemImage: "wrench.and.screwdriver")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Text(store.settings.sendOnReturn ? "Return to send · ⇧Return newline" : "⌘Return to send")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if estimatedTokens > 0 {
                        Text("~\(estimatedTokens) tok")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    if let m = store.lastMetrics, let tok = m.decodeTokensPerSec {
                        Text(String(format: "%.1f tok/s", tok))
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    if store.isGenerating {
                        Button {
                            store.stopGeneration()
                        } label: {
                            Image(systemName: "stop.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(".", modifiers: .command)
                        .help("Stop generation (⌘.)")
                    } else {
                        Button {
                            submitDraft()
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.title2)
                                .foregroundStyle(
                                    draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? Color.secondary.opacity(0.4)
                                    : Color.accentColor
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("Send message")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            .background(composerCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.primary.opacity(0.14), lineWidth: 1)
            )
        }
        .padding(12)
        .background(canvasBackground)
    }

    private func submitDraft() {
        let text = draftPrompt
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draftPrompt = ""
        store.sendPrompt(text)
    }
}

private struct SidebarThreadRow: View {
    let thread: ChatThread
    let isSelected: Bool
    let onSelect: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 3) {
                Text(thread.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(thread.model.isEmpty ? "No model" : thread.model)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(
                        isSelected
                        ? Color.accentColor
                        : (isHovering ? Color.primary.opacity(0.06) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Rename...", action: onRename)
            Divider()
            Button("Delete Chat", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - Message Bubble & Tool Cards

private struct MessageBubbleView: View {
    let message: ChatMessage
    let isLastAssistant: Bool
    let isGenerating: Bool
    let onRegenerate: () -> Void
    let onApproveTools: () -> Void
    let onDenyTools: () -> Void

    @State private var showThinking = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 6) {
            if message.role == .user {
                HStack {
                    Spacer(minLength: 80)
                    Text(message.content)
                        .font(.system(size: 13.5))
                        .textSelection(.enabled)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(Color.accentColor.opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if !message.thinking.isEmpty {
                        DisclosureGroup(isExpanded: $showThinking) {
                            Text(message.thinking)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.primary.opacity(0.04))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "brain")
                                    .font(.caption2)
                                Text(isGenerating && isLastAssistant && message.content.isEmpty
                                     ? "Reasoning... (\(message.thinking.count) chars)"
                                     : "Reasoning (\(message.thinking.count) chars)")
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(.secondary)
                        }
                    }

                    if message.content.isEmpty && message.thinking.isEmpty && message.toolCalls.isEmpty && isGenerating && isLastAssistant {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Thinking...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if message.isError {
                        Text(message.content)
                            .font(.callout)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    } else if !message.content.isEmpty {
                        FastMarkdownView(text: message.content)
                    }

                    if !message.toolCalls.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(message.toolCalls) { tc in
                                ToolCallCardView(record: tc)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        if let m = message.metrics {
                            TelemetryStrip(metrics: m)
                        }
                        Spacer()
                        if !message.content.isEmpty {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(message.content, forType: .string)
                                copied = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                            } label: {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(copied ? .green : .secondary)
                            .help("Copy response")
                        }
                        if isLastAssistant && !isGenerating {
                            Button {
                                onRegenerate()
                            } label: {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Regenerate")
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.035))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}

private struct ToolCallCardView: View {
    let record: ToolCallRecord
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.12)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    statusIcon
                    Text(record.name)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    Text(record.argumentsJSON.replacingOccurrences(of: "\\/", with: "/"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if let ms = record.durationMs {
                        Text(String(format: "%.0fms", ms))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            if expanded, let result = record.result {
                ScrollView {
                    Text(result)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch record.status {
        case .pending, .awaitingApproval:
            Image(systemName: "hand.raised.fill")
                .font(.caption2)
                .foregroundStyle(.orange)
        case .running:
            ProgressView()
                .controlSize(.mini)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.green)
        case .denied, .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.red)
        }
    }
}

private struct TelemetryStrip: View {
    let metrics: InferenceMetrics

    var body: some View {
        HStack(spacing: 8) {
            if let tok = metrics.decodeTokensPerSec {
                Text(String(format: "%.1f tok/s", tok))
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
            }
            if let ttft = metrics.clientTTFTMs {
                Text(String(format: "TTFT %.0fms", ttft))
            }
            if metrics.promptEvalCount > 0 {
                Text(String(format: "prefill %.0fms (%d tok)", metrics.promptEvalMs, metrics.promptEvalCount))
            }
            if metrics.loadDurationNs > 0 {
                Text(String(format: "load %.0fms", metrics.loadMs))
            }
            if metrics.evalCount > 0 {
                Text("\(metrics.evalCount) out")
            }
        }
        .font(.system(size: 10.5, design: .monospaced))
        .foregroundStyle(.secondary)
    }
}
