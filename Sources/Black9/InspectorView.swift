import AppKit
import SwiftUI

enum InspectorTab: String, CaseIterable, Identifiable {
    case controls = "Controls"
    case tools = "Tools"
    case browser = "Browser"
    case wire = "Wire JSON"

    var id: String { rawValue }
}

struct InspectorView: View {
    @ObservedObject var store: ChatStore
    let draftPrompt: String
    @Binding var selectedTab: InspectorTab
    @ObservedObject private var browser = BrowserEngine.shared
    @State private var browserAddressText: String = ""
    @State private var showNextPreview = true
    @State private var copiedJSON = false

    private var displayedJSON: String {
        if showNextPreview || store.lastWireJSON.isEmpty {
            return store.previewWireJSON(draftPrompt: draftPrompt)
        }
        return store.lastWireJSON
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector Tab", selection: $selectedTab) {
                ForEach(InspectorTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            if selectedTab == .browser {
                browserSection
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch selectedTab {
                        case .controls:
                            inspectorCard { requestTuningSection }
                            inspectorCard { samplingSection }
                            if store.settings.backend == .mlx {
                                inspectorCard { mlxTuningSection }
                            }
                        case .tools:
                            inspectorCard { toolsSection }
                        case .browser:
                            EmptyView()
                        case .wire:
                            if let m = store.lastMetrics {
                                inspectorCard { metricsSection(m) }
                            }
                            inspectorCard { wirePayloadSection }
                        }
                    }
                    .padding(12)
                }
            }
        }
        .frame(
            minWidth: selectedTab == .browser ? 420 : 315,
            idealWidth: selectedTab == .browser ? 500 : 345,
            maxWidth: selectedTab == .browser ? 680 : 400
        )
        .background(
            store.settings.theme == .black
            ? Color(red: 0.042, green: 0.046, blue: 0.06)
            : Color(nsColor: .controlBackgroundColor)
        )
    }

    private func inspectorCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(store.settings.theme == .white ? 0.035 : 0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }

    // MARK: - Controls Tab

    private var requestTuningSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Appearance")
                .font(.subheadline.weight(.semibold))

            Picker("Theme", selection: $store.settings.theme) {
                ForEach(AppTheme.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: store.settings.theme) { _, _ in store.saveSettings() }

            Divider()

            Text("Endpoint & Behavior")
                .font(.subheadline.weight(.semibold))

            if store.settings.backend == .ollama {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ollama Host")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("http://127.0.0.1:11434", text: $store.settings.host)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onSubmit {
                                store.saveSettings()
                                Task { await store.refreshServerState() }
                            }
                        Button("Sync") {
                            store.saveSettings()
                            Task { await store.refreshServerState() }
                        }
                        .controlSize(.small)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MLX Server Host")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("http://127.0.0.1:8080", text: $store.settings.mlxHost)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onSubmit {
                                store.saveSettings()
                                Task { await store.refreshServerState() }
                            }
                        Button("Sync") {
                            store.saveSettings()
                            Task { await store.refreshServerState() }
                        }
                        .controlSize(.small)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Hugging Face MLX Repo ID")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("mlx-community/...", text: $store.settings.mlxModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .onSubmit {
                                store.setModelForCurrentThread(store.settings.mlxModel)
                            }
                        Button("Use") {
                            store.setModelForCurrentThread(store.settings.mlxModel)
                        }
                        .controlSize(.small)
                    }
                }
            }

            HStack {
                Text("Max Output")
                    .font(.caption)
                Spacer()
                Picker("", selection: $store.settings.numPredict) {
                    Text("Unlimited").tag(0)
                    Text("256 tok").tag(256)
                    Text("512 tok").tag(512)
                    Text("1024 tok").tag(1024)
                    Text("2048 tok").tag(2048)
                    Text("4096 tok").tag(4096)
                }
                .labelsHidden()
                .frame(width: 115)
                .onChange(of: store.settings.numPredict) { _, _ in store.saveSettings() }
            }

            if store.settings.backend == .ollama {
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
                    .frame(width: 115)
                    .onChange(of: store.settings.numBatch) { _, _ in store.saveSettings() }
                }
            }

            Toggle(isOn: $store.settings.legacyNoThinkPrefix) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Legacy `/no_think` prefix")
                        .font(.caption)
                    Text("Fallback when Reasoning = Off for older templates")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: store.settings.legacyNoThinkPrefix) { _, _ in store.saveSettings() }

            Toggle(isOn: $store.settings.sendOnReturn) {
                Text("Send on Return (⇧↩ for newline)")
                    .font(.caption)
            }
            .onChange(of: store.settings.sendOnReturn) { _, _ in store.saveSettings() }
        }
    }

    private var samplingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $store.settings.customSampling) {
                Text("Override Sampling Parameters")
                    .font(.subheadline.weight(.semibold))
            }
            .onChange(of: store.settings.customSampling) { _, _ in store.saveSettings() }

            if store.settings.customSampling {
                VStack(alignment: .leading, spacing: 8) {
                    sliderRow(
                        title: "Temperature",
                        valueText: String(format: "%.2f", store.settings.temperature),
                        value: $store.settings.temperature,
                        range: 0.0...1.5,
                        step: 0.05
                    )
                    sliderRow(
                        title: "Top P",
                        valueText: String(format: "%.2f", store.settings.topP),
                        value: $store.settings.topP,
                        range: 0.1...1.0,
                        step: 0.05
                    )
                    sliderRow(
                        title: "Min P",
                        valueText: String(format: "%.2f", store.settings.minP),
                        value: $store.settings.minP,
                        range: 0.0...0.5,
                        step: 0.01
                    )
                    HStack {
                        Text("Top K: \(store.settings.topK)")
                            .font(.caption)
                        Spacer()
                        Stepper("", value: $store.settings.topK, in: 0...200, step: 5)
                            .labelsHidden()
                    }
                    sliderRow(
                        title: "Repeat Penalty",
                        valueText: String(format: "%.2f", store.settings.repeatPenalty),
                        value: $store.settings.repeatPenalty,
                        range: 1.0...1.5,
                        step: 0.05
                    )
                    if store.settings.backend == .mlx {
                        HStack {
                            Text("Repeat Window: \(store.settings.repetitionContextSize) tok")
                                .font(.caption)
                            Spacer()
                            Stepper("", value: $store.settings.repetitionContextSize, in: 0...128, step: 10)
                                .labelsHidden()
                        }
                        sliderRow(
                            title: "XTC Probability",
                            valueText: String(format: "%.2f", store.settings.xtcProbability),
                            value: $store.settings.xtcProbability,
                            range: 0.0...0.99,
                            step: 0.05
                        )
                        if store.settings.xtcProbability > 0 {
                            sliderRow(
                                title: "XTC Threshold",
                                valueText: String(format: "%.2f", store.settings.xtcThreshold),
                                value: $store.settings.xtcThreshold,
                                range: 0.05...0.5,
                                step: 0.05
                            )
                        }
                    }
                    HStack {
                        Text("Stop")
                            .font(.caption)
                        Spacer()
                        TextField("comma-separated", text: $store.settings.stopSequencesText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 145)
                    }
                    HStack {
                        Text("Seed")
                            .font(.caption)
                        Spacer()
                        TextField("Random", text: $store.settings.seedText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 95)
                    }
                }
                .padding(.top, 2)
                .onChange(of: store.settings) { _, _ in store.saveSettings() }
            } else {
                Text(store.settings.backend == .ollama
                     ? "Using model Modelfile defaults (omits extra sampling keys)."
                     : "Using MLX server defaults (temp 0.6, min_p 0.05).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var mlxTuningSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("MLX Engine & Speculative")
                .font(.subheadline.weight(.semibold))

            VStack(alignment: .leading, spacing: 4) {
                Text("Speculative Draft Model (optional)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("e.g. mlx-community/Qwen3-0.6B-4bit", text: $store.settings.mlxDraftModel)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
            }

            if !store.settings.mlxDraftModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack {
                    Text("Draft Tokens: \(store.settings.mlxNumDraftTokens)")
                        .font(.caption)
                    Spacer()
                    Stepper("", value: $store.settings.mlxNumDraftTokens, in: 1...8, step: 1)
                        .labelsHidden()
                }
            }

            HStack {
                Text("KV Cache")
                    .font(.caption)
                Spacer()
                Picker("", selection: $store.settings.mlxKVCacheMode) {
                    ForEach(MLXKVCacheMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
            }

            HStack {
                Text("Prefill Step")
                    .font(.caption)
                Spacer()
                Picker("", selection: $store.settings.mlxPrefillStepSize) {
                    Text("512 (Min Mem)").tag(512)
                    Text("1024 (Safe 16GB)").tag(1024)
                    Text("2048").tag(2048)
                    Text("4096 (32GB+)").tag(4096)
                    Text("8192").tag(8192)
                }
                .labelsHidden()
                .frame(width: 130)
            }

            HStack {
                Text("Prompt Cache Slots: \(store.settings.mlxPromptCacheSize)")
                    .font(.caption)
                Spacer()
                Stepper("", value: $store.settings.mlxPromptCacheSize, in: 1...20, step: 1)
                    .labelsHidden()
            }

            HStack {
                Text("KV Cache Budget")
                    .font(.caption)
                Spacer()
                Picker("", selection: $store.settings.mlxPromptCacheGB) {
                    Text("Unlimited").tag(0)
                    Text("1 GB").tag(1)
                    Text("2 GB").tag(2)
                    Text("4 GB").tag(4)
                }
                .labelsHidden()
                .frame(width: 110)
            }

            HStack {
                Text("Server flags apply on MLX start/restart.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(store.mlxServerOnline ? "Apply & Restart" : "Start MLX") {
                    Task { await store.restartLocalMLXServer() }
                }
                .controlSize(.small)
            }
        }
        .onChange(of: store.settings) { _, _ in store.saveSettings() }
    }

    // MARK: - Tools Tab

    private var toolsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $store.settings.toolsEnabled) {
                    Text("Enable Built-In Tools")
                        .font(.subheadline.weight(.semibold))
                }
                Text("Free, open-source, zero-key tools with SSRF & path-sandbox protection. No shell or write access.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .onChange(of: store.settings.toolsEnabled) { _, _ in store.saveSettings() }

            Toggle(isOn: $store.settings.browserToolsEnabled) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Sandboxed Browser Control (WKWebView)")
                        .font(.caption)
                    Text("Ephemeral session (no Chrome/Safari cookies, SSRF-blocked, ref-based)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: store.settings.browserToolsEnabled) { _, _ in store.saveSettings() }

            Toggle(isOn: $store.settings.toolRequireApproval) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ask Before Running Tools")
                        .font(.caption)
                    Text("Shows Allow / Deny buttons on each tool request")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: store.settings.toolRequireApproval) { _, _ in store.saveSettings() }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Read-Only Workspace Folder")
                    .font(.caption.weight(.semibold))
                if store.settings.workspaceFolderPath.isEmpty {
                    Text("None selected (file tools stay hidden until granted).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text(store.settings.workspaceFolderPath)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Button("Choose Folder...") {
                        store.chooseWorkspaceFolder()
                    }
                    .controlSize(.small)
                    if !store.settings.workspaceFolderPath.isEmpty {
                        Button("Clear") {
                            store.settings.workspaceFolderPath = ""
                            store.saveSettings()
                        }
                        .controlSize(.small)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Self-Hosted SearXNG URL (Optional)")
                    .font(.caption.weight(.semibold))
                TextField("e.g. http://127.0.0.1:8888", text: $store.settings.searxngBaseURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .onChange(of: store.settings.searxngBaseURL) { _, _ in store.saveSettings() }
                Text("Uses DuckDuckGo HTML + Wikipedia API automatically if blank.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            Text("Available Tools")
                .font(.caption.weight(.semibold))

            ForEach(ToolEngine.allTools) { spec in
                let isWorkspaceMissing = spec.requiresWorkspace && store.settings.workspaceFolderPath.isEmpty
                Toggle(isOn: Binding(
                    get: { store.settings.enabledToolIDs.contains(spec.id) },
                    set: { enabled in
                        if enabled {
                            store.settings.enabledToolIDs.insert(spec.id)
                        } else {
                            store.settings.enabledToolIDs.remove(spec.id)
                        }
                        store.saveSettings()
                    }
                )) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: spec.icon)
                            .font(.caption)
                            .foregroundStyle(isWorkspaceMissing ? Color.secondary : Color.accentColor)
                            .frame(width: 16, alignment: .center)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(spec.title)
                                .font(.caption.weight(.medium))
                            Text(isWorkspaceMissing ? "Pick a workspace folder above to enable" : spec.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(isWorkspaceMissing)
            }
        }
    }

    // MARK: - Browser Tab (Sandboxed WKWebView)

    private var browserSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    browser.goBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .disabled(!browser.canGoBack)

                Button {
                    browser.goForward()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .disabled(!browser.canGoForward)

                Button {
                    browser.reload()
                } label: {
                    Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)

                TextField("https://...", text: $browserAddressText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .onSubmit {
                        let target = browserAddressText
                        Task { _ = await browser.open(url: target) }
                    }

                Button {
                    browser.resetSession()
                    browserAddressText = ""
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Clear ephemeral browser session & storage")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .onAppear {
                if !browser.currentURL.isEmpty {
                    browserAddressText = browser.currentURL
                }
            }
            .onChange(of: browser.currentURL) { _, newURL in
                browserAddressText = newURL
            }

            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .font(.caption2)
                    .foregroundStyle(.green)
                Text("Non-Persistent WebKit Sandbox · SSRF & File Schemes Blocked")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if browser.isLoading {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)

            if let err = browser.lastError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.red.opacity(0.08))
            }

            Divider()

            BrowserWebViewContainer(webView: browser.webView)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Wire JSON Tab

    private func metricsSection(_ m: InferenceMetrics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Last Inference Timing")
                .font(.subheadline.weight(.semibold))

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                if let tok = m.decodeTokensPerSec {
                    metricRow("Decode Speed", String(format: "%.1f tok/s", tok))
                }
                if let ptok = m.promptTokensPerSec {
                    metricRow("Prefill Speed", String(format: "%.1f tok/s", ptok))
                }
                if let ttft = m.clientTTFTMs {
                    metricRow("Client TTFT", String(format: "%.0f ms", ttft))
                }
                metricRow("Load Time", String(format: "%.0f ms", m.loadMs))
                metricRow("Prompt Eval", "\(m.promptEvalCount) tok (\(String(format: "%.0f ms", m.promptEvalMs)))")
                metricRow("Output Eval", "\(m.evalCount) tok (\(String(format: "%.0f ms", m.evalMs)))")
                metricRow("Total Time", String(format: "%.2f s", m.totalMs / 1000.0))
            }
        }
    }

    private func metricRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
        }
    }

    private var wirePayloadSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Exact Wire JSON")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("", selection: $showNextPreview) {
                    Text("Next").tag(true)
                    Text("Last").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 100)
                .controlSize(.small)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(displayedJSON, forType: .string)
                    copiedJSON = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { copiedJSON = false }
                } label: {
                    Image(systemName: copiedJSON ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy exact JSON payload")
            }

            ScrollView([.vertical, .horizontal]) {
                Text(displayedJSON)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 340)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text(valueText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.small)
        }
    }
}
