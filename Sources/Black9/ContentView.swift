import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: ChatStore
    @State private var draftPrompt: String = ""
    @State private var searchQuery: String = ""
    @State private var showInspector: Bool = false
    @State private var inspectorTab: InspectorTab = .controls
    @State private var showSystemPrompt: Bool = false
    @State private var showHardwareGuide: Bool = false
    @State private var showCommandPalette: Bool = false
    @State private var showContextPopover: Bool = false
    @State private var showReasoningPopover: Bool = false
    @State private var showStatusPopover: Bool = false
    @State private var renamingThreadID: UUID? = nil
    @State private var renameText: String = ""
    @State private var sidebarVisibility: NavigationSplitViewVisibility = .automatic
    @State private var isAtBottom: Bool = true
    @State private var scrollToBottomTrigger: Int = 0
    @State private var inspectorBeforeFocus: Bool = false
    @State private var selectedSlashIndex: Int = 0
    @State private var pastedAttachment: String = ""
    @State private var pastedMode: PromptPreparationMode = .smartExtract

    private static let largePasteThreshold = 3_500

    private var composerEditorHeight: CGFloat {
        // Count up to 6 newlines in O(1) prefix work so pasting huge text never forces
        // SwiftUI .fixedSize to lay out megabytes of wrapped text.
        var lines = 1
        var charsOnLast = 0
        for ch in draftPrompt.prefix(1200) {
            if ch == "\n" {
                lines += 1
                charsOnLast = 0
            } else {
                charsOnLast += 1
                if charsOnLast > 78 {
                    lines += 1
                    charsOnLast = 0
                }
            }
            if lines >= 7 { break }
        }
        return min(150, max(40, CGFloat(lines) * 19 + 20))
    }

    private var isFocusMode: Bool {
        sidebarVisibility == .detailOnly && !showInspector
    }

    private func toggleFocusMode() {
        withAnimation(.easeInOut(duration: 0.16)) {
            if isFocusMode {
                sidebarVisibility = .automatic
                showInspector = inspectorBeforeFocus
            } else {
                inspectorBeforeFocus = showInspector
                sidebarVisibility = .detailOnly
                showInspector = false
            }
        }
    }

    private struct ThreadTimeSection: Identifiable {
        let title: String
        let threads: [ChatThread]
        var id: String { title }
    }

    private var groupedFilteredThreads: [ThreadTimeSection] {
        let cal = Calendar.current
        let weekCutoff = cal.date(byAdding: .day, value: -7, to: cal.startOfDay(for: Date())) ?? .distantPast
        var today: [ChatThread] = []
        var previous7Days: [ChatThread] = []
        var older: [ChatThread] = []

        for thread in filteredThreads {
            if cal.isDateInToday(thread.updatedAt) {
                today.append(thread)
            } else if thread.updatedAt >= weekCutoff {
                previous7Days.append(thread)
            } else {
                older.append(thread)
            }
        }

        var sections: [ThreadTimeSection] = []
        if !today.isEmpty { sections.append(ThreadTimeSection(title: "Today", threads: today)) }
        if !previous7Days.isEmpty { sections.append(ThreadTimeSection(title: "Previous 7 Days", threads: previous7Days)) }
        if !older.isEmpty { sections.append(ThreadTimeSection(title: "Older", threads: older)) }
        return sections
    }

    private var filteredThreads: [ChatThread] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.threads }
        return store.threads.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.model.localizedCaseInsensitiveContains(q)
        }
    }

    private var canvasBackground: Color {
        switch store.settings.theme {
        case .black:
            return Color(red: 0.032, green: 0.035, blue: 0.045)
        case .white:
            return Color(red: 0.985, green: 0.985, blue: 0.99)
        case .system:
            return Color(nsColor: .windowBackgroundColor)
        }
    }

    private var composerCardBackground: Color {
        switch store.settings.theme {
        case .black:
            return Color(red: 0.068, green: 0.075, blue: 0.095)
        case .white:
            return Color.white
        case .system:
            return Color(nsColor: .textBackgroundColor)
        }
    }

    var body: some View {
        ZStack {
            NavigationSplitView(columnVisibility: $sidebarVisibility) {
                sidebarView
                    .navigationSplitViewColumnWidth(min: 205, ideal: 238, max: 300)
            } detail: {
                HStack(spacing: 0) {
                    mainChatColumn
                    if showInspector {
                        Divider()
                        InspectorView(store: store, draftPrompt: draftPrompt, selectedTab: $inspectorTab)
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
                        withAnimation(.easeOut(duration: 0.14)) {
                            showCommandPalette.toggle()
                        }
                    } label: {
                        Label("Commands", systemImage: "command")
                    }
                    .keyboardShortcut("k", modifiers: .command)
                    .help("Quick Command Palette (⌘K)")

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
                        withAnimation(.easeInOut(duration: 0.16)) {
                            if showInspector && inspectorTab == .browser {
                                showInspector = false
                            } else {
                                inspectorTab = .browser
                                showInspector = true
                            }
                        }
                    } label: {
                        Label("Browser", systemImage: "safari")
                    }
                    .help("Toggle Live Sandboxed Browser Pane")

                    Button {
                        toggleFocusMode()
                    } label: {
                        Label(
                            isFocusMode ? "Exit Focus" : "Focus Mode",
                            systemImage: isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                        )
                    }
                    .keyboardShortcut("\\", modifiers: .command)
                    .help(isFocusMode ? "Exit Focus Mode (⌘\\)" : "Focus Mode (⌘\\)")

                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showInspector.toggle()
                        }
                    } label: {
                        Label("Inspector", systemImage: "sidebar.right")
                    }
                    .keyboardShortcut("i", modifiers: .command)
                    .help("Toggle Controls, Tools & Wire JSON Inspector (⌘I)")
                }
            }

            if showCommandPalette {
                CommandPaletteView(
                    store: store,
                    isPresented: $showCommandPalette,
                    showInspector: $showInspector,
                    showHardwareGuide: $showHardwareGuide,
                    showSystemPrompt: $showSystemPrompt,
                    isFocusMode: isFocusMode,
                    onToggleFocusMode: toggleFocusMode
                )
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Chats")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    store.createNewThread()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("n", modifiers: .command)
                .help("New Chat (⌘N)")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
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
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.055))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(groupedFilteredThreads.enumerated()), id: \.element.id) { idx, section in
                        Text(section.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, idx == 0 ? 2 : 10)
                            .padding(.bottom, 2)

                        ForEach(section.threads) { thread in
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
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }

            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .font(.caption2)
                    .foregroundStyle(.green)
                Text("On-Device")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("⌘K")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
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
                .frame(maxWidth: 235)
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
                .frame(maxWidth: 255)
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

    private var mainChatColumn: some View {
        VStack(spacing: 0) {
            if let error = store.connectionError {
                bannerBar(text: error, isError: true)
            } else if let notice = store.statusNotice {
                bannerBar(text: notice, isError: false)
            } else if !store.isActiveServerOnline {
                offlineServerBar
            }

            if showSystemPrompt, let thread = store.currentThread {
                systemPromptEditor(currentValue: thread.systemPrompt)
            }

            ZStack(alignment: .bottom) {
                messageFeed

                if !isAtBottom,
                   let visibleCount = store.currentThread?.messages.filter({ $0.role != .tool }).count,
                   visibleCount > 0 {
                    Button {
                        isAtBottom = true
                        scrollToBottomTrigger += 1
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(
                                Circle()
                                    .stroke(Color.primary.opacity(0.14), lineWidth: 0.75)
                            )
                            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    .help("Jump to bottom")
                }
            }

            VStack(spacing: 8) {
                if let pendingMsg = pendingApprovalMessage, let tid = store.selectedThreadID {
                    stickyToolApprovalBar(threadID: tid, message: pendingMsg)
                }
                if !store.isGenerating && !matchingSlashCommands.isEmpty {
                    slashCommandMenu
                }
                composerView
            }
            .frame(maxWidth: 800)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.orange.opacity(0.35), lineWidth: 0.75)
        )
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
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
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
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(isError ? Color.red.opacity(0.1) : Color.blue.opacity(0.08))
    }

    private func systemPromptEditor(currentValue: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("System Prompt", systemImage: "text.bubble")
                    .font(.caption.weight(.semibold))
                Text("· Leave blank for fastest prefill & KV prefix reuse")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if !currentValue.isEmpty {
                    Button("Clear") {
                        store.setSystemPromptForCurrentThread("")
                    }
                    .controlSize(.mini)
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.12)) { showSystemPrompt = false }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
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
        .frame(maxWidth: 760)
        .padding(12)
        .background(composerCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.1), lineWidth: 0.75)
        )
        .padding(.horizontal, 20)
        .padding(.top, 10)
    }

    private var messageFeed: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Non-lazy VStack prevents SwiftUI offscreen height underestimation
                // when switching between existing chats.
                VStack(alignment: .leading, spacing: 20) {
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
                                theme: store.settings.theme,
                                onRegenerate: { store.regenerateLast() },
                                onEdit: { content in draftPrompt = content }
                            )
                            .id(msg.id)
                        }
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("BOTTOM_ANCHOR")
                }
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }
            .id(store.selectedThreadID)
            .defaultScrollAnchor(.bottom)
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.containerSize.height >= geo.contentSize.height - 48
            } action: { _, nearBottom in
                if isAtBottom != nearBottom {
                    isAtBottom = nearBottom
                }
            }
            .onChange(of: store.selectedThreadID) { _, _ in
                isAtBottom = true
            }
            .onChange(of: store.currentThread?.messages.last?.content) { _, _ in
                if store.isGenerating && isAtBottom {
                    proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
                }
            }
            .onChange(of: store.currentThread?.messages.last?.thinking) { _, _ in
                if store.isGenerating && isAtBottom {
                    proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
                }
            }
            .onChange(of: store.currentThread?.messages.count) { _, _ in
                if store.isGenerating && isAtBottom {
                    proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
                }
            }
            .onChange(of: scrollToBottomTrigger) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
                }
            }
        }
    }

    private var emptyStateView: some View {
        VStack(alignment: .center, spacing: 18) {
            Spacer(minLength: 24)

            if let icon = NSApplication.shared.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 60, height: 60)
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            }

            Text("\(store.settings.backend.label) · \(store.activeModelName.isEmpty ? "Select a model above" : store.activeModelName)")
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                starterCard(
                    icon: "sparkles",
                    title: "Explain clearly",
                    prompt: "Explain how DNS resolution works step by step in plain English."
                )
                starterCard(
                    icon: "function",
                    title: "Exact math & clock",
                    prompt: "Calculate sqrt(144) + 2^10 and tell me today's local date and time.",
                    enableTools: true
                )
                starterCard(
                    icon: "book.closed",
                    title: "Wikipedia lookup",
                    prompt: "Look up Apple MLX on Wikipedia and summarize its key advantages.",
                    enableTools: true
                )
                starterCard(
                    icon: "chevron.left.forwardslash.chevron.right",
                    title: "Swift systems code",
                    prompt: "Write a fast, thread-safe LRU cache in Swift with O(1) get and put."
                )
            }
            .frame(maxWidth: 620)

            HStack(spacing: 12) {
                Button {
                    showCommandPalette = true
                } label: {
                    Label("Command Palette (⌘K)", systemImage: "command")
                }
                .controlSize(.small)

                Button {
                    showHardwareGuide = true
                } label: {
                    Label("Speed Guide", systemImage: "gauge.with.dots.needle.67percent")
                }
                .controlSize(.small)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    private func starterCard(icon: String, title: String, prompt: String, enableTools: Bool = false) -> some View {
        StarterCardButton(
            icon: icon,
            title: title,
            prompt: prompt,
            theme: store.settings.theme
        ) {
            if enableTools && !store.settings.toolsEnabled {
                store.settings.toolsEnabled = true
                store.saveSettings()
            }
            store.sendPrompt(prompt)
        }
    }

    // MARK: - Quick Slash Commands

    private struct SlashCommand: Identifiable {
        let command: String
        let title: String
        let icon: String
        let run: () -> Void
        var id: String { command }
    }

    private var allSlashCommands: [SlashCommand] {
        [
            SlashCommand(command: "/new", title: "New Chat (⌘N)", icon: "square.and.pencil") {
                store.createNewThread()
            },
            SlashCommand(command: "/clear", title: "Clear Current Chat", icon: "trash") {
                store.clearCurrentThread()
            },
            SlashCommand(
                command: "/tools",
                title: store.settings.toolsEnabled ? "Disable Tools" : "Enable Tools",
                icon: "wrench.and.screwdriver"
            ) {
                store.settings.toolsEnabled.toggle()
                store.saveSettings()
            },
            SlashCommand(command: "/think", title: "Cycle Reasoning Mode", icon: "brain") {
                let all = ThinkMode.allCases
                if let idx = all.firstIndex(of: store.settings.thinkMode) {
                    store.settings.thinkMode = all[(idx + 1) % all.count]
                    store.saveSettings()
                }
            },
            SlashCommand(command: "/mlx", title: "Switch Engine to Apple MLX", icon: "cpu") {
                store.switchBackend(.mlx)
            },
            SlashCommand(command: "/ollama", title: "Switch Engine to Ollama", icon: "server.rack") {
                store.switchBackend(.ollama)
            },
            SlashCommand(command: "/black", title: "Pure Black Theme", icon: "moon.fill") {
                store.settings.theme = .black
                store.saveSettings()
            },
            SlashCommand(command: "/white", title: "White Light Theme", icon: "sun.max.fill") {
                store.settings.theme = .white
                store.saveSettings()
            },
            SlashCommand(command: "/system", title: "System Appearance", icon: "circle.lefthalf.filled") {
                store.settings.theme = .system
                store.saveSettings()
            },
            SlashCommand(command: "/guide", title: "Hardware & Speed Guide", icon: "gauge.with.dots.needle.67percent") {
                showHardwareGuide = true
            },
            SlashCommand(
                command: "/focus",
                title: isFocusMode ? "Exit Focus Mode (⌘\\)" : "Focus Mode (⌘\\)",
                icon: "arrow.up.left.and.arrow.down.right"
            ) {
                toggleFocusMode()
            }
        ]
    }

    private var matchingSlashCommands: [SlashCommand] {
        guard draftPrompt.hasPrefix("/"), !draftPrompt.contains("\n") else { return [] }
        let query = draftPrompt.trimmingCharacters(in: .whitespaces).lowercased()
        if query == "/" { return allSlashCommands }
        return allSlashCommands.filter {
            $0.command.lowercased().hasPrefix(query) || $0.title.localizedCaseInsensitiveContains(String(query.dropFirst()))
        }
    }

    private var slashCommandMenu: some View {
        let items = matchingSlashCommands
        let safeIdx = min(selectedSlashIndex, max(0, items.count - 1))
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                Button {
                    executeSlashCommand(item)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.icon)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 18)
                        Text(item.command)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        Text(item.title)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(idx == safeIdx ? Color.accentColor.opacity(0.15) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(composerCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(store.settings.theme == .white ? 0.08 : 0.3), radius: 12, y: 4)
    }

    private func executeSlashCommand(_ item: SlashCommand) {
        draftPrompt = ""
        selectedSlashIndex = 0
        item.run()
    }

    // MARK: - Floating Composer (ChatGPT Mac + Craft + Raycast)

    private var composerView: some View {
        let composedLength = pastedAttachment.isEmpty
            ? draftPrompt.count
            : PromptCompactor.prepare(pastedText: pastedAttachment, query: draftPrompt, mode: pastedMode).count + draftPrompt.count
        let estimatedTokens = max(0, composedLength / 4)
        let placeholderText: String = {
            if !pastedAttachment.isEmpty {
                return "Ask about the pasted text (or press Return to analyze)..."
            }
            return store.activeModelName.isEmpty
                ? "Ask anything..."
                : "Message \(store.activeModelName)..."
        }()
        let canSend = !draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !pastedAttachment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(spacing: 0) {
            if store.isGenerating {
                StreamingShimmerBar()
            }

            if !pastedAttachment.isEmpty {
                pastedAttachmentBar
            }

            ZStack(alignment: .topLeading) {
                if draftPrompt.isEmpty {
                    Text(placeholderText)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary.opacity(0.65))
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $draftPrompt)
                    .font(.system(size: 13.5))
                    .frame(height: composerEditorHeight)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 11)
                    .padding(.top, 11)
                    .padding(.bottom, 4)
                    .onChange(of: draftPrompt) { _, newValue in
                        selectedSlashIndex = 0
                        if newValue.count >= Self.largePasteThreshold {
                            if pastedAttachment.isEmpty {
                                pastedAttachment = newValue
                            } else {
                                pastedAttachment += "\n\n" + newValue
                            }
                            draftPrompt = ""
                        }
                    }
                    .onKeyPress(phases: .down) { press in
                        let slashItems = matchingSlashCommands
                        if !store.isGenerating && !slashItems.isEmpty {
                            if press.key == .upArrow {
                                selectedSlashIndex = max(0, selectedSlashIndex - 1)
                                return .handled
                            }
                            if press.key == .downArrow {
                                selectedSlashIndex = min(slashItems.count - 1, selectedSlashIndex + 1)
                                return .handled
                            }
                            if press.key == .escape {
                                draftPrompt = ""
                                return .handled
                            }
                            if press.key == .return && !press.modifiers.contains(.shift) {
                                let idx = min(selectedSlashIndex, slashItems.count - 1)
                                executeSlashCommand(slashItems[idx])
                                return .handled
                            }
                        }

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
            }

            HStack(spacing: 7) {
                // Tools toggle pill
                Button {
                    store.settings.toolsEnabled.toggle()
                    store.saveSettings()
                } label: {
                    let count = ToolEngine.activeToolCount(settings: store.settings)
                    HStack(spacing: 4) {
                        Image(systemName: store.settings.toolsEnabled ? "wrench.and.screwdriver.fill" : "wrench.and.screwdriver")
                            .font(.caption2)
                        Text(store.settings.toolsEnabled ? "Tools \(count)" : "Tools")
                            .font(.caption2.weight(.medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(store.settings.toolsEnabled ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                    .foregroundStyle(store.settings.toolsEnabled ? Color.accentColor : Color.secondary)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Toggle built-in open-source tools")

                // Reasoning pill (popover instead of modal NSMenu so streaming never blocks UI)
                Button {
                    showReasoningPopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "brain")
                            .font(.caption2)
                        Text("Reasoning: \(store.settings.thinkMode.shortLabel)")
                            .font(.caption2.weight(.medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(store.settings.thinkMode != .off ? Color.purple.opacity(0.16) : Color.primary.opacity(0.06))
                    .foregroundStyle(store.settings.thinkMode != .off ? Color.purple : Color.secondary)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showReasoningPopover) {
                    reasoningPopoverView
                }
                .help("Controls model reasoning tokens")

                // Context & Residency pill (Ollama)
                if store.settings.backend == .ollama {
                    Button {
                        showContextPopover.toggle()
                    } label: {
                        let ctxLabel = store.settings.numCtx == 0 ? "Auto" : "\(store.settings.numCtx / 1024)K"
                        let keepLabel = store.settings.keepAlive == "-1" ? "Pin" : store.settings.keepAlive
                        HStack(spacing: 4) {
                            Image(systemName: "memorychip")
                                .font(.caption2)
                            Text("\(ctxLabel) · \(keepLabel)")
                                .font(.caption2.weight(.medium))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06))
                        .foregroundStyle(.secondary)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showContextPopover) {
                        contextPopoverView
                    }
                    .help("Ollama context window & keep-alive")
                }

                // System prompt pill
                Button {
                    withAnimation(.easeInOut(duration: 0.12)) {
                        showSystemPrompt.toggle()
                    }
                } label: {
                    let hasSys = !(store.currentThread?.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    HStack(spacing: 4) {
                        Image(systemName: hasSys ? "text.bubble.fill" : "text.bubble")
                            .font(.caption2)
                        Text(hasSys ? "System On" : "System")
                            .font(.caption2.weight(.medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(hasSys ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                    .foregroundStyle(hasSys ? Color.accentColor : Color.secondary)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Optional per-chat system prompt")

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

                if !(store.currentThread?.messages.isEmpty ?? true) {
                    Button {
                        store.clearCurrentThread()
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .help("Clear Chat (⌘⇧K)")
                }

                if store.isGenerating {
                    Button {
                        store.stopGeneration()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 24))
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
                            .font(.system(size: 24))
                            .foregroundStyle(canSend ? Color.accentColor : Color.secondary.opacity(0.35))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .help("Send message")
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .padding(.top, 2)
        }
        .background(composerCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.primary.opacity(store.settings.theme == .white ? 0.12 : 0.14), lineWidth: 0.75)
        )
        .shadow(
            color: .black.opacity(store.settings.theme == .white ? 0.06 : 0.28),
            radius: 14,
            y: 4
        )
    }

    private var reasoningPopoverView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Reasoning")
                .font(.subheadline.weight(.semibold))
                .padding(.bottom, 2)

            ForEach(ThinkMode.allCases) { mode in
                Button {
                    store.settings.thinkMode = mode
                    store.saveSettings()
                    showReasoningPopover = false
                } label: {
                    HStack {
                        Text(mode.label.replacingOccurrences(of: "Think:", with: "Reasoning:"))
                            .font(.caption)
                        Spacer()
                        if store.settings.thinkMode == mode {
                            Image(systemName: "checkmark")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(store.settings.thinkMode == mode ? Color.accentColor.opacity(0.12) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .frame(width: 210)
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
                Text("Prompt Batch")
                    .font(.caption)
                Spacer()
                Picker("", selection: $store.settings.numBatch) {
                    Text("Auto (512)").tag(0)
                    Text("1024").tag(1024)
                    Text("2048 (Fast)").tag(2048)
                    Text("4096 (Max)").tag(4096)
                }
                .labelsHidden()
                .frame(width: 120)
                .onChange(of: store.settings.numBatch) { _, _ in store.saveSettings() }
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

    private var pastedAttachmentBar: some View {
        let prepared = PromptCompactor.prepare(pastedText: pastedAttachment, query: draftPrompt, mode: pastedMode)
        return HStack(spacing: 8) {
            Image(systemName: "doc.text.fill")
                .font(.caption)
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 1) {
                Text("Pasted · \(PromptCompactor.formatSizeAndTokens(pastedAttachment))")
                    .font(.caption.weight(.semibold))
                if pastedMode != .full {
                    Text("Sending \(PromptCompactor.formatSizeAndTokens(prepared)) (\(pastedMode.label))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            HStack(spacing: 3) {
                ForEach(PromptPreparationMode.allCases) { mode in
                    Button {
                        pastedMode = mode
                    } label: {
                        Text(mode.label)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(pastedMode == mode ? Color.accentColor.opacity(0.18) : Color.clear)
                            .foregroundStyle(pastedMode == mode ? Color.accentColor : Color.secondary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(mode.hint)
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.055))
            .clipShape(Capsule())

            Button {
                pastedAttachment = ""
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Remove pasted text")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04))
        .overlay(alignment: .bottom) {
            Divider().opacity(0.5)
        }
    }

    private func submitDraft() {
        let text = draftPrompt
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if pastedAttachment.isEmpty {
            guard !trimmed.isEmpty else { return }
            if let match = allSlashCommands.first(where: { $0.command.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                executeSlashCommand(match)
                return
            }
            draftPrompt = ""
            isAtBottom = true
            scrollToBottomTrigger += 1
            store.sendPrompt(text)
        } else {
            let finalPrompt = PromptCompactor.composePrompt(
                pastedText: pastedAttachment,
                userQuestion: text,
                mode: pastedMode
            )
            guard !finalPrompt.isEmpty else { return }
            pastedAttachment = ""
            draftPrompt = ""
            isAtBottom = true
            scrollToBottomTrigger += 1
            store.sendPrompt(finalPrompt)
        }
    }
}

// MARK: - Supporting Views

private struct StarterCardButton: View {
    let icon: String
    let title: String
    let prompt: String
    let theme: AppTheme
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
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
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        theme == .black
                        ? Color.white.opacity(isHovering ? 0.08 : 0.045)
                        : Color.primary.opacity(isHovering ? 0.065 : 0.035)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(isHovering ? 0.16 : 0.08), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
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
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                        ? Color.accentColor
                        : (isHovering ? Color.primary.opacity(0.06) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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

private struct StreamingShimmerBar: View {
    @State private var sweep = false

    var body: some View {
        ZStack(alignment: .leading) {
            Color.primary.opacity(0.06)
            LinearGradient(
                colors: [.clear, Color.accentColor.opacity(0.85), Color.cyan.opacity(0.7), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 220)
            .offset(x: sweep ? 820 : -240)
        }
        .frame(height: 1.5)
        .clipped()
        .onAppear {
            withAnimation(.linear(duration: 1.25).repeatForever(autoreverses: false)) {
                sweep = true
            }
        }
    }
}

private struct MessageBubbleView: View {
    let message: ChatMessage
    let isLastAssistant: Bool
    let isGenerating: Bool
    let theme: AppTheme
    let onRegenerate: () -> Void
    let onEdit: (String) -> Void

    @State private var showThinking = false
    @State private var showFullUserMessage = false
    @State private var copied = false
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 8) {
            if message.role == .user {
                VStack(alignment: .trailing, spacing: 4) {
                    HStack {
                        Spacer(minLength: 90)
                        VStack(alignment: .leading, spacing: 6) {
                            let isLong = message.content.count > 2_500
                            let displayed = (isLong && !showFullUserMessage)
                                ? String(message.content.prefix(600)) + "\n…"
                                : message.content
                            Text(displayed)
                                .font(.system(size: 13.5))
                                .textSelection(.enabled)
                            if isLong {
                                Button {
                                    showFullUserMessage.toggle()
                                } label: {
                                    Text(showFullUserMessage
                                         ? "Collapse message"
                                         : "Show full message (\(PromptCompactor.formatSizeAndTokens(message.content)))")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.accentColor.opacity(theme == .white ? 0.14 : 0.22))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.accentColor.opacity(0.22), lineWidth: 0.5)
                        )
                    }

                    HStack(spacing: 10) {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.content, forType: .string)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.caption2)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(copied ? .green : .secondary)
                        .help("Copy prompt")

                        Button {
                            onEdit(message.content)
                        } label: {
                            Image(systemName: "pencil")
                                .font(.caption2)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Copy to composer to edit & resend")
                    }
                    .padding(.trailing, 4)
                    .opacity(isHovered || copied ? 1 : 0)
                }
            } else {
                // Craft / ChatGPT Mac editorial assistant turn: crisp prose directly on canvas
                VStack(alignment: .leading, spacing: 10) {
                    if !message.thinking.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                showThinking.toggle()
                            } label: {
                                HStack(spacing: 6) {
                                    if isGenerating && isLastAssistant && message.content.isEmpty {
                                        ProgressView()
                                            .controlSize(.mini)
                                    } else {
                                        Image(systemName: "brain")
                                            .font(.caption2)
                                    }
                                    Text(isGenerating && isLastAssistant && message.content.isEmpty
                                         ? "Reasoning... (\(message.thinking.count) chars)"
                                         : "Reasoning (\(message.thinking.count) chars)")
                                        .font(.caption.weight(.medium))
                                    Spacer()
                                    Image(systemName: showThinking ? "chevron.up" : "chevron.down")
                                        .font(.caption2)
                                }
                                .foregroundStyle(.secondary)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if showThinking {
                                ScrollView {
                                    Text(message.thinking)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(maxHeight: 260)
                                .padding(10)
                                .background(Color.primary.opacity(0.04))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.primary.opacity(0.035))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }

                    if message.content.isEmpty && message.thinking.isEmpty && message.toolCalls.isEmpty && isGenerating && isLastAssistant {
                        HStack(spacing: 7) {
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
                            .padding(10)
                            .background(Color.red.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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

                    if message.metrics != nil || !message.content.isEmpty || (isLastAssistant && !isGenerating) {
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
                                .opacity(isHovered || copied ? 1 : 0.28)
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
                                .opacity(isHovered ? 1 : 0.28)
                                .help("Regenerate")
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
    }
}

private struct ToolCallCardView: View {
    let record: ToolCallRecord
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(.easeInOut(duration: 0.12)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 7) {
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
                .frame(maxHeight: 150)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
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
