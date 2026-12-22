import AppKit
import SwiftUI

struct InspectorView: View {
    @ObservedObject var store: ChatStore
    let draftPrompt: String
    @State private var showNextPreview = true
    @State private var copiedJSON = false

    private var displayedJSON: String {
        if showNextPreview || store.lastWireJSON.isEmpty {
            return store.previewWireJSON(draftPrompt: draftPrompt)
        }
        return store.lastWireJSON
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerSection
                Divider()
                requestTuningSection
                Divider()
                samplingSection
                if store.settings.backend == .mlx {
                    Divider()
                    mlxTuningSection
                }
                Divider()
                if let m = store.lastMetrics {
                    metricsSection(m)
                    Divider()
                }
                wirePayloadSection
            }
            .padding(14)
        }
        .frame(minWidth: 300, idealWidth: 330, maxWidth: 380)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Request Inspector")
                .font(.headline)
            Text(store.settings.backend == .ollama
                 ? "Direct `/api/chat` control. Zero hidden prompts, tools, or auto-title calls."
                 : "Direct MLX `/v1/chat/completions` control via Apple MLX Unified Memory.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var requestTuningSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Endpoint & Limits")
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
                Text("Max Output (`num_predict`)")
                    .font(.caption)
                Spacer()
                Picker("", selection: $store.settings.numPredict) {
                    Text("Unlimited").tag(0)
                    Text("256").tag(256)
                    Text("512").tag(512)
                    Text("1024").tag(1024)
                    Text("2048").tag(2048)
                    Text("4096").tag(4096)
                }
                .labelsHidden()
                .frame(width: 110)
                .onChange(of: store.settings.numPredict) { _, _ in store.saveSettings() }
            }

            Toggle(isOn: $store.settings.legacyNoThinkPrefix) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Legacy `/no_think` prefix")
                        .font(.caption)
                    Text("Fallback when Think = Off for older GGUF templates")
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
                            .frame(width: 140)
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
                    Text("1024").tag(1024)
                    Text("2048").tag(2048)
                    Text("4096").tag(4096)
                }
                .labelsHidden()
                .frame(width: 110)
            }

            HStack {
                Text("Prompt Cache Slots: \(store.settings.mlxPromptCacheSize)")
                    .font(.caption)
                Spacer()
                Stepper("", value: $store.settings.mlxPromptCacheSize, in: 1...20, step: 1)
                    .labelsHidden()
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
            .frame(maxHeight: 240)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
    }
}
