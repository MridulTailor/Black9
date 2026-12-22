import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: ChatStore
    @State private var draftPrompt: String = ""
    @State private var showInspector: Bool = false
    @State private var showSystemPrompt: Bool = false
    @State private var showHardwareGuide: Bool = false
    @State private var sidebarVisibility: NavigationSplitViewVisibility = .automatic

    var body: some View {
        NavigationSplitView(columnVisibility: $sidebarVisibility) {
            sidebarView
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 280)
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
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                modelControls
                Divider()
                vramPill
                Button {
                    showHardwareGuide = true
                } label: {
                    Label("Speed Guide", systemImage: "gauge.with.dots.needle.67percent")
                }
                .help("Local Hardware & Ollama Speed Optimization Guide")

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showInspector.toggle()
                    }
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .help("Toggle Exact Wire Request Inspector")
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
            .padding(.vertical, 10)

            Divider()

            List(selection: $store.selectedThreadID) {
                ForEach(store.threads) { thread in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(thread.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                        Text(thread.model.isEmpty ? "No model" : thread.model)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 2)
                    .tag(thread.id)
                    .contextMenu {
                        Button("Delete Chat", role: .destructive) {
                            store.deleteThread(thread.id)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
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
            .help("Switch between local Ollama and native Apple MLX server")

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
                .frame(maxWidth: 240)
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
                .frame(maxWidth: 280)
                .help("Locally downloaded MLX models (customize or pull another in Inspector)")
            }

            Button {
                Task { await store.refreshServerState() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .disabled(store.isRefreshingServer)
            .help("Refresh backend status & models")

            if store.settings.backend == .ollama {
                Button {
                    Task { await store.warmupSelectedModel() }
                } label: {
                    Image(systemName: "flame")
                }
                .disabled(store.activeModelName.isEmpty)
                .help("Pre-warm selected model into memory")

                Button {
                    Task { await store.unloadSelectedModel() }
                } label: {
                    Image(systemName: "eject")
                }
                .disabled(store.activeModelName.isEmpty)
                .help("Unload selected model from VRAM (keep_alive: 0)")
            } else if !store.mlxServerOnline {
                Button {
                    Task { await store.startLocalMLXServer() }
                } label: {
                    Label("Start MLX", systemImage: "play.fill")
                }
                .help("Start local mlx_lm.server on 127.0.0.1:8080")
            }
        }
    }

    @ViewBuilder
    private var vramPill: some View {
        Button {
            if store.settings.backend == .mlx && !store.mlxServerOnline {
                Task { await store.startLocalMLXServer() }
            } else {
                showHardwareGuide = true
            }
        } label: {
            if store.settings.backend == .mlx {
                HStack(spacing: 4) {
                    Circle()
                        .fill(store.mlxServerOnline ? Color.green : Color.red)
                        .frame(width: 7, height: 7)
                    Text(store.mlxServerOnline ? "MLX · Metal" : "MLX Offline")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            } else if let rm = store.activeRunningModel {
                HStack(spacing: 4) {
                    Circle()
                        .fill(rm.isFullyInVRAM ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(String(format: "%.1fGB · %d%% GPU", rm.vramGB, rm.gpuPercent))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            } else {
                HStack(spacing: 4) {
                    Circle()
                        .fill(store.connectionError == nil ? Color.secondary.opacity(0.6) : Color.red)
                        .frame(width: 7, height: 7)
                    Text(store.connectionError == nil ? "Cold" : "Offline")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            }
        }
        .buttonStyle(.plain)
        .help(store.settings.backend == .mlx ? "MLX Server status (click to start if offline)" : "Live Ollama VRAM residency (/api/ps)")
    }

    // MARK: - Main Chat Column

    private var mainChatColumn: some View {
        VStack(spacing: 0) {
            fastControlBar
            Divider()

            if let error = store.connectionError {
                bannerBar(text: error, isError: true)
            } else if let notice = store.statusNotice {
                bannerBar(text: notice, isError: false)
            }

            if showSystemPrompt, let thread = store.currentThread {
                systemPromptEditor(currentValue: thread.systemPrompt)
                Divider()
            }

            messageFeed
            Divider()
            composerView
        }
    }

    private var fastControlBar: some View {
        HStack(spacing: 10) {
            Picker("Think", selection: $store.settings.thinkMode) {
                ForEach(ThinkMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .controlSize(.small)
            .onChange(of: store.settings.thinkMode) { _, _ in store.saveSettings() }
            .help("Controls Ollama top-level `think` parameter (Off skips reasoning tokens)")

            if store.settings.backend == .ollama {
                Picker("Context", selection: $store.settings.numCtx) {
                    Text("Ctx: 2048").tag(2048)
                    Text("Ctx: 4096").tag(4096)
                    Text("Ctx: 8192").tag(8192)
                    Text("Ctx: 16384").tag(16384)
                    Text("Ctx: 32768").tag(32768)
                    Text("Ctx: Default").tag(0)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                .onChange(of: store.settings.numCtx) { _, _ in store.saveSettings() }
                .help("Keep constant across turns to preserve Ollama KV prefix cache")

                Picker("Keep", selection: $store.settings.keepAlive) {
                    Text("Keep: 5m").tag("5m")
                    Text("Keep: 30m").tag("30m")
                    Text("Keep: 2h").tag("2h")
                    Text("Keep: Pin (-1)").tag("-1")
                    Text("Keep: Unload (0)").tag("0")
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                .onChange(of: store.settings.keepAlive) { _, _ in store.saveSettings() }
                .help("How long Ollama keeps model loaded in Unified Memory")
            }

            Button {
                withAnimation(.easeInOut(duration: 0.12)) {
                    showSystemPrompt.toggle()
                }
            } label: {
                let hasSys = !(store.currentThread?.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                Label("System", systemImage: hasSys ? "text.bubble.fill" : "text.bubble")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Optional system prompt (empty = 0 extra tokens)")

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
        .background(Color(nsColor: .windowBackgroundColor))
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
                LazyVStack(alignment: .leading, spacing: 14) {
                    let messages = store.currentThread?.messages ?? []
                    if messages.isEmpty {
                        emptyStateView
                    } else {
                        ForEach(messages) { msg in
                            MessageBubbleView(
                                message: msg,
                                isLastAssistant: msg.id == messages.last?.id && msg.role == .assistant,
                                isGenerating: store.isGenerating,
                                onRegenerate: { store.regenerateLast() }
                            )
                            .id(msg.id)
                        }
                    }
                    Color.clear.frame(height: 1).id("BOTTOM_ANCHOR")
                }
                .padding(16)
            }
            .onChange(of: store.currentThread?.messages.last?.content) { _, _ in
                if store.isGenerating {
                    proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
                }
            }
            .onChange(of: store.currentThread?.messages.count) { _, _ in
                proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
            }
        }
    }

    private var emptyStateView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Black9 · Zero-Bloat Local AI")
                .font(.title2.weight(.semibold))
            Text("Built for \(store.hardware.cpuBrand) (\(String(format: "%.0f", store.hardware.totalMemoryGB)) GB RAM). Every request goes straight to Ollama's native `/api/chat` with `think: \(store.settings.thinkMode.shortLabel)`, `num_ctx: \(store.settings.numCtx == 0 ? "default" : "\(store.settings.numCtx)")`, and zero background prompts.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("Open Speed & Hardware Guide") {
                    showHardwareGuide = true
                }
                .controlSize(.small)

                Button("Inspect Wire JSON") {
                    showInspector = true
                }
                .controlSize(.small)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: 560, alignment: .leading)
        .background(Color.primary.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.top, 30)
    }

    private var composerView: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                TextEditor(text: $draftPrompt)
                    .font(.system(size: 13.5))
                    .frame(minHeight: 38, maxHeight: 140)
                    .fixedSize(horizontal: false, vertical: true)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                    )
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

                if store.isGenerating {
                    Button {
                        store.stopGeneration()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .frame(height: 28)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .keyboardShortcut(".", modifiers: .command)
                } else {
                    Button {
                        submitDraft()
                    } label: {
                        Label("Send", systemImage: "arrow.up.circle.fill")
                            .frame(height: 28)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            HStack {
                Text(store.settings.sendOnReturn ? "Return to send · ⇧Return for newline · ⌘. to stop" : "⌘Return to send · ⌘. to stop")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if let m = store.lastMetrics, let tok = m.decodeTokensPerSec {
                    Text(String(format: "Last: %.1f tok/s", tok))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func submitDraft() {
        let text = draftPrompt
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draftPrompt = ""
        store.sendPrompt(text)
    }
}

// MARK: - Message Bubble

private struct MessageBubbleView: View {
    let message: ChatMessage
    let isLastAssistant: Bool
    let isGenerating: Bool
    let onRegenerate: () -> Void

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
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color.accentColor.opacity(0.16))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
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
                            Text("Thinking (\(message.thinking.count) chars)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if message.content.isEmpty && isGenerating && isLastAssistant {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Waiting for first token...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if message.isError {
                        Text(message.content)
                            .font(.callout)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    } else {
                        FastMarkdownView(text: message.content)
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
