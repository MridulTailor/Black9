import Foundation
import SwiftUI

// MARK: - App Theme

enum AppTheme: String, CaseIterable, Codable, Identifiable {
    case system = "system"
    case white = "white"
    case black = "black"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .white: return "White"
        case .black: return "Black"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .white: return "sun.max.fill"
        case .black: return "moon.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .white: return .light
        case .black: return .dark
        }
    }
}

// MARK: - Inference Backend

enum InferenceBackend: String, CaseIterable, Codable, Identifiable {
    case ollama = "ollama"
    case mlx = "mlx"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ollama: return "Ollama"
        case .mlx: return "MLX"
        }
    }
}

enum MLXKVCacheMode: String, CaseIterable, Codable, Identifiable {
    case full = "full"
    case q8 = "q8"
    case q4 = "q4"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .full: return "Full (Fastest)"
        case .q8: return "8-bit KV"
        case .q4: return "4-bit KV"
        }
    }

    var cliBits: Int? {
        switch self {
        case .full: return nil
        case .q8: return 8
        case .q4: return 4
        }
    }
}

// MARK: - Think Mode

enum ThinkMode: String, CaseIterable, Codable, Identifiable {
    case off = "off"
    case auto = "auto"
    case on = "on"
    case low = "low"
    case medium = "medium"
    case high = "high"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "Think: Off"
        case .auto: return "Think: Model Default"
        case .on: return "Think: On"
        case .low: return "Think: Low"
        case .medium: return "Think: Medium"
        case .high: return "Think: High"
        }
    }

    var shortLabel: String {
        switch self {
        case .off: return "Off"
        case .auto: return "Auto"
        case .on: return "On"
        case .low: return "Low"
        case .medium: return "Med"
        case .high: return "High"
        }
    }

    /// Value serialized into Ollama's top-level `/api/chat` `think` field.
    /// Returns `nil` when `.auto` so Ollama uses the model's built-in default.
    var apiValue: Any? {
        switch self {
        case .off: return false
        case .auto: return nil
        case .on: return true
        case .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        }
    }
}

// MARK: - Request Settings

struct RequestSettings: Codable, Equatable {
    var backend: InferenceBackend = .ollama
    var theme: AppTheme = .system
    var host: String = "http://127.0.0.1:11434"
    var mlxHost: String = "http://127.0.0.1:8080"
    var mlxModel: String = "mlx-community/Qwen3-4B-4bit"
    var thinkMode: ThinkMode = .off
    var numCtx: Int = 4096          // 0 = omit (use model/server default)
    var numBatch: Int = 2048        // 0 = Ollama default (512); 2048 accelerates long prompt prefill
    var keepAlive: String = "30m"   // "5m", "30m", "2h", "-1", "0"
    var numPredict: Int = 0         // 0 = unlimited (omit)
    var customSampling: Bool = false
    var temperature: Double = 0.7
    var topP: Double = 0.9
    var topK: Int = 40
    var minP: Double = 0.05
    var repeatPenalty: Double = 1.1
    var repetitionContextSize: Int = 20
    var xtcProbability: Double = 0.0
    var xtcThreshold: Double = 0.1
    var stopSequencesText: String = ""
    var seedText: String = ""
    /// MLX speculative decoding & server-startup tuning
    var mlxDraftModel: String = ""
    var mlxNumDraftTokens: Int = 3
    var mlxKVCacheMode: MLXKVCacheMode = .full
    var mlxPrefillStepSize: Int = 1024
    var mlxPromptCacheSize: Int = 10
    var mlxPromptCacheGB: Int = 1   // --prompt-cache-bytes cap (0 = unlimited)
    /// Tool Calling (Free, Open-Source, Sandboxed)
    var toolsEnabled: Bool = false
    var browserToolsEnabled: Bool = true
    var toolRequireApproval: Bool = false
    var enabledToolIDs: Set<String> = [
        "get_current_datetime", "calculate_math", "wikipedia_search", "web_search", "fetch_webpage",
        "browser_open", "browser_snapshot", "browser_click", "browser_type", "browser_scroll"
    ]
    var workspaceFolderPath: String = ""
    var searxngBaseURL: String = ""
    /// Optional fallback for older GGUF templates that ignore `"think": false`.
    /// Prepends `/no_think\n` on the wire to the final user message without polluting UI history.
    var legacyNoThinkPrefix: Bool = false
    var sendOnReturn: Bool = true

    enum CodingKeys: String, CodingKey {
        case backend, theme, host, mlxHost, mlxModel, thinkMode, numCtx, numBatch, keepAlive, numPredict
        case customSampling, temperature, topP, topK, minP, repeatPenalty, repetitionContextSize
        case xtcProbability, xtcThreshold, stopSequencesText, seedText
        case mlxDraftModel, mlxNumDraftTokens, mlxKVCacheMode, mlxPrefillStepSize, mlxPromptCacheSize, mlxPromptCacheGB
        case toolsEnabled, browserToolsEnabled, toolRequireApproval, enabledToolIDs, workspaceFolderPath, searxngBaseURL
        case legacyNoThinkPrefix, sendOnReturn
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        backend = try c.decodeIfPresent(InferenceBackend.self, forKey: .backend) ?? .ollama
        theme = try c.decodeIfPresent(AppTheme.self, forKey: .theme) ?? .system
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? "http://127.0.0.1:11434"
        mlxHost = try c.decodeIfPresent(String.self, forKey: .mlxHost) ?? "http://127.0.0.1:8080"
        mlxModel = try c.decodeIfPresent(String.self, forKey: .mlxModel) ?? "mlx-community/Qwen3-4B-4bit"
        thinkMode = try c.decodeIfPresent(ThinkMode.self, forKey: .thinkMode) ?? .off
        numCtx = try c.decodeIfPresent(Int.self, forKey: .numCtx) ?? 4096
        numBatch = try c.decodeIfPresent(Int.self, forKey: .numBatch) ?? 2048
        keepAlive = try c.decodeIfPresent(String.self, forKey: .keepAlive) ?? "30m"
        numPredict = try c.decodeIfPresent(Int.self, forKey: .numPredict) ?? 0
        customSampling = try c.decodeIfPresent(Bool.self, forKey: .customSampling) ?? false
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.7
        topP = try c.decodeIfPresent(Double.self, forKey: .topP) ?? 0.9
        topK = try c.decodeIfPresent(Int.self, forKey: .topK) ?? 40
        minP = try c.decodeIfPresent(Double.self, forKey: .minP) ?? 0.05
        repeatPenalty = try c.decodeIfPresent(Double.self, forKey: .repeatPenalty) ?? 1.1
        repetitionContextSize = try c.decodeIfPresent(Int.self, forKey: .repetitionContextSize) ?? 20
        xtcProbability = try c.decodeIfPresent(Double.self, forKey: .xtcProbability) ?? 0.0
        xtcThreshold = try c.decodeIfPresent(Double.self, forKey: .xtcThreshold) ?? 0.1
        stopSequencesText = try c.decodeIfPresent(String.self, forKey: .stopSequencesText) ?? ""
        seedText = try c.decodeIfPresent(String.self, forKey: .seedText) ?? ""
        mlxDraftModel = try c.decodeIfPresent(String.self, forKey: .mlxDraftModel) ?? ""
        mlxNumDraftTokens = try c.decodeIfPresent(Int.self, forKey: .mlxNumDraftTokens) ?? 3
        mlxKVCacheMode = try c.decodeIfPresent(MLXKVCacheMode.self, forKey: .mlxKVCacheMode) ?? .full
        mlxPrefillStepSize = try c.decodeIfPresent(Int.self, forKey: .mlxPrefillStepSize) ?? 1024
        mlxPromptCacheSize = try c.decodeIfPresent(Int.self, forKey: .mlxPromptCacheSize) ?? 10
        mlxPromptCacheGB = try c.decodeIfPresent(Int.self, forKey: .mlxPromptCacheGB) ?? 1
        toolsEnabled = try c.decodeIfPresent(Bool.self, forKey: .toolsEnabled) ?? false
        let decodedBrowserFlag = try c.decodeIfPresent(Bool.self, forKey: .browserToolsEnabled)
        browserToolsEnabled = decodedBrowserFlag ?? true
        toolRequireApproval = try c.decodeIfPresent(Bool.self, forKey: .toolRequireApproval) ?? false
        var loadedTools = try c.decodeIfPresent(Set<String>.self, forKey: .enabledToolIDs) ?? [
            "get_current_datetime", "calculate_math", "wikipedia_search", "web_search", "fetch_webpage",
            "browser_open", "browser_snapshot", "browser_click", "browser_type", "browser_scroll"
        ]
        if decodedBrowserFlag == nil {
            loadedTools.formUnion(["browser_open", "browser_snapshot", "browser_click", "browser_type", "browser_scroll"])
        }
        enabledToolIDs = loadedTools
        workspaceFolderPath = try c.decodeIfPresent(String.self, forKey: .workspaceFolderPath) ?? ""
        searxngBaseURL = try c.decodeIfPresent(String.self, forKey: .searxngBaseURL) ?? ""
        legacyNoThinkPrefix = try c.decodeIfPresent(Bool.self, forKey: .legacyNoThinkPrefix) ?? false
        sendOnReturn = try c.decodeIfPresent(Bool.self, forKey: .sendOnReturn) ?? true
    }

    var parsedStopSequences: [String] {
        stopSequencesText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

// MARK: - Inference Metrics

struct InferenceMetrics: Codable, Equatable {
    var loadDurationNs: Int64 = 0
    var promptEvalCount: Int = 0
    var promptEvalDurationNs: Int64 = 0
    var evalCount: Int = 0
    var evalDurationNs: Int64 = 0
    var totalDurationNs: Int64 = 0
    var clientTTFTMs: Double? = nil
    var liveTokensPerSec: Double? = nil

    var loadMs: Double {
        Double(loadDurationNs) / 1_000_000.0
    }

    var promptEvalMs: Double {
        Double(promptEvalDurationNs) / 1_000_000.0
    }

    var evalMs: Double {
        Double(evalDurationNs) / 1_000_000.0
    }

    var totalMs: Double {
        Double(totalDurationNs) / 1_000_000.0
    }

    var decodeTokensPerSec: Double? {
        guard evalCount > 0, evalDurationNs > 0 else { return liveTokensPerSec }
        return Double(evalCount) / (Double(evalDurationNs) / 1_000_000_000.0)
    }

    var promptTokensPerSec: Double? {
        guard promptEvalCount > 0, promptEvalDurationNs > 0 else { return nil }
        return Double(promptEvalCount) / (Double(promptEvalDurationNs) / 1_000_000_000.0)
    }
}

// MARK: - Tool Calling Models

struct ToolCallRecord: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var argumentsJSON: String
    var result: String? = nil
    var durationMs: Double? = nil
    var status: ToolCallStatus = .pending

    enum ToolCallStatus: String, Codable, Equatable {
        case pending
        case awaitingApproval
        case running
        case completed
        case denied
        case failed
    }
}

// MARK: - Chat Models

enum MessageRole: String, Codable {
    case system
    case user
    case assistant
    case tool
}

struct ChatMessage: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var role: MessageRole
    var content: String
    var thinking: String = ""
    var toolCalls: [ToolCallRecord] = []
    var toolName: String? = nil
    var toolCallID: String? = nil
    var createdAt: Date = Date()
    var metrics: InferenceMetrics? = nil
    var isError: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, role, content, thinking, toolCalls, toolName, toolCallID, createdAt, metrics, isError
    }

    init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        thinking: String = "",
        toolCalls: [ToolCallRecord] = [],
        toolName: String? = nil,
        toolCallID: String? = nil,
        createdAt: Date = Date(),
        metrics: InferenceMetrics? = nil,
        isError: Bool = false
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.thinking = thinking
        self.toolCalls = toolCalls
        self.toolName = toolName
        self.toolCallID = toolCallID
        self.createdAt = createdAt
        self.metrics = metrics
        self.isError = isError
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        role = try c.decode(MessageRole.self, forKey: .role)
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        thinking = try c.decodeIfPresent(String.self, forKey: .thinking) ?? ""
        toolCalls = try c.decodeIfPresent([ToolCallRecord].self, forKey: .toolCalls) ?? []
        toolName = try c.decodeIfPresent(String.self, forKey: .toolName)
        toolCallID = try c.decodeIfPresent(String.self, forKey: .toolCallID)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        metrics = try c.decodeIfPresent(InferenceMetrics.self, forKey: .metrics)
        isError = try c.decodeIfPresent(Bool.self, forKey: .isError) ?? false
    }
}

struct ChatThread: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String = "New Chat"
    var model: String = ""
    var systemPrompt: String = ""
    var messages: [ChatMessage] = []
    var updatedAt: Date = Date()
}

// MARK: - Ollama Server API Types

struct OllamaTagsResponse: Codable {
    let models: [OllamaTagModel]
}

struct OllamaTagModel: Codable, Identifiable, Hashable {
    let name: String
    let model: String?
    let size: Int64?
    let details: OllamaModelDetails?

    var id: String { name }

    var sizeGBString: String {
        guard let size else { return "" }
        let gb = Double(size) / 1_073_741_824.0
        return String(format: "%.1f GB", gb)
    }

    var badgeText: String {
        var parts: [String] = []
        if let param = details?.parameterSize, !param.isEmpty {
            parts.append(param)
        }
        if let quant = details?.quantizationLevel, !quant.isEmpty {
            parts.append(quant)
        }
        if !sizeGBString.isEmpty {
            parts.append(sizeGBString)
        }
        return parts.joined(separator: " · ")
    }
}

struct OllamaModelDetails: Codable, Hashable {
    let family: String?
    let parameterSize: String?
    let quantizationLevel: String?

    enum CodingKeys: String, CodingKey {
        case family
        case parameterSize = "parameter_size"
        case quantizationLevel = "quantization_level"
    }
}

struct OllamaPsResponse: Codable {
    let models: [OllamaRunningModel]
}

struct OllamaRunningModel: Codable, Identifiable, Equatable {
    let name: String
    let model: String?
    let size: Int64?
    let sizeVram: Int64?
    let expiresAt: String?
    let contextLength: Int?

    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name
        case model
        case size
        case sizeVram = "size_vram"
        case expiresAt = "expires_at"
        case contextLength = "context_length"
    }

    var gpuPercent: Int {
        guard let size, size > 0, let sizeVram else { return 0 }
        return Int((Double(sizeVram) / Double(size) * 100.0).rounded())
    }

    var vramGB: Double {
        Double(sizeVram ?? 0) / 1_073_741_824.0
    }

    var totalGB: Double {
        Double(size ?? 0) / 1_073_741_824.0
    }

    var isFullyInVRAM: Bool {
        guard let size, size > 0, let sizeVram else { return false }
        return sizeVram >= size
    }
}

// MARK: - Hardware Profile

struct SystemHardwareInfo {
    let cpuBrand: String
    let totalMemoryGB: Double
    let physicalCores: Int

    /// Conservative safe Metal/GPU budget on Apple Silicon UMA (leaving ~4.5 GB for macOS + foreground apps).
    var safeModelBudgetGB: Double {
        max(2.0, totalMemoryGB - 4.5)
    }

    static func current() -> SystemHardwareInfo {
        let brand = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let bytes = ProcessInfo.processInfo.physicalMemory
        let gb = Double(bytes) / 1_073_741_824.0
        let cores = ProcessInfo.processInfo.activeProcessorCount
        return SystemHardwareInfo(cpuBrand: brand, totalMemoryGB: gb, physicalCores: cores)
    }

    private static func sysctlString(_ name: String) -> String? {
        var size: Int = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}
