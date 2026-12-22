import SwiftUI

struct PaletteAction: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let shortcut: String?
    let accent: Color
    let run: () -> Void
}

/// Raycast-inspired keyboard-first Command Palette (`⌘K`) with zero dependencies.
struct CommandPaletteView: View {
    @ObservedObject var store: ChatStore
    @Binding var isPresented: Bool
    @Binding var showInspector: Bool
    @Binding var showHardwareGuide: Bool
    @Binding var showSystemPrompt: Bool
    let isFocusMode: Bool
    let onToggleFocusMode: () -> Void

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var searchFocused: Bool

    private var actions: [PaletteAction] {
        var list: [PaletteAction] = [
            PaletteAction(
                id: "new-chat",
                title: "New Chat",
                subtitle: "Start a fresh conversation",
                icon: "square.and.pencil",
                shortcut: "⌘N",
                accent: .accentColor
            ) {
                store.createNewThread()
            },
            PaletteAction(
                id: "toggle-server",
                title: store.isActiveServerOnline
                    ? "Stop \(store.settings.backend.label) Server"
                    : "Start \(store.settings.backend.label) Server",
                subtitle: store.isActiveServerOnline
                    ? "Shut down local server and free memory"
                    : "Launch local \(store.settings.backend.label) inference server",
                icon: store.isActiveServerOnline ? "power.circle.fill" : "power.circle",
                shortcut: nil,
                accent: store.isActiveServerOnline ? .red : .green
            ) {
                Task { await store.toggleActiveServer() }
            },
            PaletteAction(
                id: "switch-backend",
                title: store.settings.backend == .ollama ? "Switch Engine to Apple MLX" : "Switch Engine to Ollama",
                subtitle: "Change active local inference runtime",
                icon: "arrow.left.arrow.right",
                shortcut: nil,
                accent: .cyan
            ) {
                store.switchBackend(store.settings.backend == .ollama ? .mlx : .ollama)
            },
            PaletteAction(
                id: "toggle-tools",
                title: store.settings.toolsEnabled ? "Disable Built-In Tools" : "Enable Built-In Tools",
                subtitle: "Math, Date/Time, Wikipedia, Web Search, Webpage Reader, Workspace",
                icon: "wrench.and.screwdriver",
                shortcut: nil,
                accent: .orange
            ) {
                store.settings.toolsEnabled.toggle()
                store.saveSettings()
            },
            PaletteAction(
                id: "toggle-reasoning",
                title: store.settings.thinkMode == .off ? "Enable Model Reasoning" : "Turn Off Model Reasoning (Fastest)",
                subtitle: "Controls `think` (Ollama) / `enable_thinking` (MLX)",
                icon: "brain",
                shortcut: nil,
                accent: .purple
            ) {
                store.settings.thinkMode = (store.settings.thinkMode == .off) ? .auto : .off
                store.saveSettings()
            },
            PaletteAction(
                id: "toggle-inspector",
                title: showInspector ? "Hide Inspector & Tools Panel" : "Show Inspector & Tools Panel",
                subtitle: "Sampling, MLX tuning, Tools, and Exact Wire JSON",
                icon: "sidebar.right",
                shortcut: "⌘I",
                accent: .secondary
            ) {
                withAnimation(.easeInOut(duration: 0.16)) { showInspector.toggle() }
            },
            PaletteAction(
                id: "toggle-focus",
                title: isFocusMode ? "Exit Focus Mode" : "Enter Focus Mode",
                subtitle: "Hide sidebar and inspector for distraction-free reading",
                icon: isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                shortcut: "⌘\\",
                accent: .secondary
            ) {
                onToggleFocusMode()
            },
            PaletteAction(
                id: "toggle-system",
                title: showSystemPrompt ? "Hide System Prompt" : "Edit System Prompt",
                subtitle: "Optional per-chat system instruction",
                icon: "text.bubble",
                shortcut: nil,
                accent: .secondary
            ) {
                withAnimation(.easeInOut(duration: 0.14)) { showSystemPrompt.toggle() }
            },
            PaletteAction(
                id: "speed-guide",
                title: "Open Hardware & Speed Guide",
                subtitle: "Memory budget, /api/ps GPU residency, and server tuning",
                icon: "gauge.with.dots.needle.67percent",
                shortcut: nil,
                accent: .mint
            ) {
                showHardwareGuide = true
            },
            PaletteAction(
                id: "clear-chat",
                title: "Clear Current Chat",
                subtitle: "Remove all messages in the active conversation",
                icon: "trash",
                shortcut: "⌘⇧K",
                accent: .red
            ) {
                store.clearCurrentThread()
            }
        ]

        for mode in AppTheme.allCases {
            list.append(PaletteAction(
                id: "theme-\(mode.rawValue)",
                title: "Theme: \(mode.label)",
                subtitle: store.settings.theme == mode ? "Currently active" : "Switch app appearance to \(mode.label)",
                icon: mode.icon,
                shortcut: nil,
                accent: .indigo
            ) {
                store.settings.theme = mode
                store.saveSettings()
            })
        }

        if store.settings.backend == .ollama {
            for model in store.availableModels {
                list.append(PaletteAction(
                    id: "model-ollama-\(model.name)",
                    title: "Model: \(model.name)",
                    subtitle: model.badgeText.isEmpty ? "Ollama local model" : model.badgeText,
                    icon: "cpu",
                    shortcut: nil,
                    accent: .blue
                ) {
                    store.setModelForCurrentThread(model.name)
                })
            }
        } else {
            for opt in store.allMLXModelOptions {
                list.append(PaletteAction(
                    id: "model-mlx-\(opt.id)",
                    title: "Model: \(opt.label)",
                    subtitle: "Apple MLX safetensors model",
                    icon: "cpu",
                    shortcut: nil,
                    accent: .blue
                ) {
                    store.setModelForCurrentThread(opt.id)
                })
            }
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return list }
        return list.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed) ||
            $0.subtitle.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(store.settings.theme == .white ? 0.22 : 0.45)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Type a command or switch model...", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .focused($searchFocused)
                        .onSubmit { executeSelected() }

                    Text("ESC")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                Divider()

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 3) {
                            let items = actions
                            if items.isEmpty {
                                Text("No matching commands")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .padding(24)
                            } else {
                                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                    paletteRow(item, isSelected: idx == selectedIndex) {
                                        item.run()
                                        isPresented = false
                                    }
                                    .id(item.id)
                                }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 330)
                    .onChange(of: selectedIndex) { _, newIdx in
                        let items = actions
                        if newIdx >= 0 && newIdx < items.count {
                            proxy.scrollTo(items[newIdx].id, anchor: .center)
                        }
                    }
                }
            }
            .frame(width: 560)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 32, y: 14)
            .padding(.top, 70)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            selectedIndex = 0
            searchFocused = true
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onKeyPress(.escape) {
            isPresented = false
            return .handled
        }
        .onKeyPress(.downArrow) {
            let count = actions.count
            if count > 0 { selectedIndex = min(count - 1, selectedIndex + 1) }
            return .handled
        }
        .onKeyPress(.upArrow) {
            selectedIndex = max(0, selectedIndex - 1)
            return .handled
        }
    }

    private func executeSelected() {
        let items = actions
        guard !items.isEmpty else { return }
        let idx = min(max(0, selectedIndex), items.count - 1)
        items[idx].run()
        isPresented = false
    }

    private func paletteRow(_ item: PaletteAction, isSelected: Bool, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            HStack(spacing: 11) {
                Image(systemName: item.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : item.accent)
                    .frame(width: 26, height: 26)
                    .background(isSelected ? Color.white.opacity(0.18) : item.accent.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                    Text(item.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if let sc = item.shortcut {
                    Text(sc)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(isSelected ? Color.white.opacity(0.16) : Color.primary.opacity(0.07))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
