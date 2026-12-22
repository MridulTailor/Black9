import AppKit
import SwiftUI

struct HardwareGuideView: View {
    @ObservedObject var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var copiedCommand = false

    private let launchctlCommand = """
    launchctl setenv OLLAMA_FLASH_ATTENTION 1
    launchctl setenv OLLAMA_KV_CACHE_TYPE q8_0
    launchctl setenv OLLAMA_KEEP_ALIVE 30m
    """

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local Hardware & Ollama Speed Optimization")
                        .font(.title3.weight(.semibold))
                    Text("Tuned for \(store.hardware.cpuBrand) · \(String(format: "%.0f", store.hardware.totalMemoryGB)) GB Unified Memory")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    hardwareBudgetCard
                    runningModelsCard
                    serverEnvCard
                    researchPlaybookCard
                }
                .padding()
            }
        }
        .frame(width: 660, height: 620)
    }

    private var hardwareBudgetCard: some View {
        GroupBox("1. Your Memory Bandwidth & Safe Model Budget") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) {
                    statBadge(title: "Chip", value: store.hardware.cpuBrand)
                    statBadge(title: "Unified RAM", value: String(format: "%.0f GB", store.hardware.totalMemoryGB))
                    statBadge(title: "Safe Metal Budget", value: String(format: "~%.1f GB", store.hardware.safeModelBudgetGB))
                }
                Text("On Apple Silicon, token generation speed is limited by memory bandwidth. Keep total weights + KV cache inside your ~\(String(format: "%.1f", store.hardware.safeModelBudgetGB)) GB Safe Metal Budget so 100% of layers stay on GPU. Even 10% CPU spillover drops speed dramatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var runningModelsCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("2. Live Loaded Models (`/api/ps`)")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("Refresh") {
                        Task { await store.refreshRunningOnly() }
                    }
                    .controlSize(.small)
                }

                if store.runningModels.isEmpty {
                    Text("No model is currently resident in memory. Send a message or click Warm to preload.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.runningModels) { rm in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rm.name)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                HStack(spacing: 8) {
                                    Text(String(format: "VRAM: %.2f / %.2f GB (%d%% GPU)", rm.vramGB, rm.totalGB, rm.gpuPercent))
                                    if let ctx = rm.contextLength {
                                        Text("ctx: \(ctx)")
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(rm.isFullyInVRAM ? Color.green : Color.orange)
                            }
                            Spacer()
                            Label(rm.isFullyInVRAM ? "100% GPU" : "CPU Spillover", systemImage: rm.isFullyInVRAM ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(rm.isFullyInVRAM ? .green : .orange)
                        }
                        .padding(8)
                        .background(Color.primary.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            .padding(6)
        }
    }

    private var serverEnvCard: some View {
        GroupBox("3. Enable Flash Attention & Quantized KV Cache on Ollama Server") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Setting `OLLAMA_FLASH_ATTENTION=1` and `OLLAMA_KV_CACHE_TYPE=q8_0` cuts KV cache memory by ~50% with near-zero quality loss, preventing VRAM spillover on unified memory Macs. Run this in Terminal, then quit and reopen Ollama:")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(alignment: .top) {
                    Text(launchctlCommand)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                    Button(copiedCommand ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(launchctlCommand, forType: .string)
                        copiedCommand = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedCommand = false }
                    }
                    .controlSize(.small)
                }
            }
            .padding(6)
        }
    }

    private var researchPlaybookCard: some View {
        GroupBox("4. Research-Backed Throughput Checklist") {
            VStack(alignment: .leading, spacing: 6) {
                bullet("Use 4-bit weights (`Q4_K_M` or MLX 4-bit)", "Because Apple Silicon is memory-bandwidth bound, 4-bit moves roughly half the bytes per token vs Q8_0 (~2× faster decode) while fitting comfortably inside your unified memory budget.")
                bullet("Prefer Ollama MLX models on macOS (Ollama ≥ 0.19/0.40)", "Apple’s native MLX runner typically beats generic GGUF Metal by 15–30%+ on decode and prefill, and supports conversation paging on Ollama 0.40+.")
                bullet("Keep `think: false` for fast chat", "Reasoning models (`qwen3`, `deepseek-r1`) spend hundreds of tokens thinking before answering. Black9 defaults to top-level `\"think\": false` over `/api/chat` (unlike `/v1/chat/completions`, which ignores `think`).")
                bullet("Preserve KV Prefix Cache across turns", "Ollama reuses the prompt KV cache only when the conversation prefix and `num_ctx` stay constant. Never inject dynamic timestamps or hidden tools into the system prompt.")
                bullet("Plug in power & close RAM-heavy browser tabs", "macOS throttles GPU clocks on battery, and background RAM pressure pushes unified memory into swap.")
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func statBadge(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func bullet(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("• " + title)
                .font(.caption.weight(.semibold))
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.leading, 10)
        }
    }
}
