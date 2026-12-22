<p align="center">
  <img src="Resources/AppIcon.png" alt="Black9 App Icon" width="128" height="128" />
</p>

<h1 align="center">Black9</h1>

<p align="center">
  <strong>Zero-bloat, native macOS AI workstation built for maximum local throughput on Apple Silicon.</strong><br/>
  Strict wire-level control over both <strong>Ollama</strong> (<code>/api/chat</code>) and <strong>Apple MLX</strong> (<code>mlx_lm.server</code>).
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-000000?style=flat-square&logo=apple" />
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6.0%20Native-F05138?style=flat-square&logo=swift&logoColor=white" />
  <img alt="Backends" src="https://img.shields.io/badge/Backends-Ollama%20%2B%20Apple%20MLX-0EA5E9?style=flat-square" />
  <img alt="Binary" src="https://img.shields.io/badge/Binary-~1.7%20MB-22C55E?style=flat-square" />
  <img alt="License" src="https://img.shields.io/badge/License-MIT-6366F1?style=flat-square" />
</p>

---

## Why Black9?

Heavy Electron and WebView chat wrappers waste hundreds of megabytes of Unified Memory, inject hidden system prompts/tool schemas, fire background title-generation calls, or route through OpenAI compatibility layers that silently drop Ollama's native parameters.

**Black9** compiles into a **~1.7 MB native ARM64 SwiftUI app** with zero dependencies:

- **Dual-Backend (`Ollama` ↔ `MLX`):** Switch seamlessly between local **Ollama** (`/api/chat`) and native **Apple MLX** (`mlx_lm.server` SSE).
- **Zero Hidden Overhead:** No auto-title LLM calls, no hidden embeddings/RAG pipelines, no background tool injection—only what you see in the **Exact Wire JSON** inspector.
- **Real `think` Control:**
  - Ollama: sends top-level `"think": false` (or `true`, `"low"`, `"medium"`, `"high"`) directly to `/api/chat` instead of `/v1/chat/completions`, which drops `think`.
  - MLX: sends `"chat_template_kwargs": {"enable_thinking": false}` (or `true`).
  - Optional **Legacy `/no_think` prefix** fallback for custom GGUF templates that ignore API flags, plus an inline `<think>...</think>` parser.
- **Live Hardware Telemetry & VRAM Guard:**
  - Per-message **tok/s**, **client TTFT**, **prefill ms**, **load ms**, and token counts.
  - Dynamically detects your Mac's Apple Silicon chip, Unified RAM, and safe Metal memory budget at runtime.
  - Live Ollama `/api/ps` residency badge showing `VRAM GB · % GPU` to immediately catch CPU spillover.
- **MLX Engine & Speculative Tuning:**
  - Scans `~/.cache/huggingface/hub/` for locally cached MLX causal/chat `safetensors` models (automatically filtering out embedding/reranker models).
  - Supports **speculative decoding** (`draft_model` + `num_draft_tokens`), `min_p`, `top_k`, `repetition_context_size`, `xtc_probability`, `stop` sequences, and server KV cache / prefill tuning.
- **Built-In Free, Open-Source, Sandboxed Tools (Optional):**
  - Toggle **Tools** on/off anytime with zero bloat when disabled (`tools` array omitted).
  - Includes **Date & Time**, **Pure-Swift Math Evaluator** (no `eval`/shell), **Wikipedia Lookup** (free Wikimedia API), **Open Web Search** (self-hosted **SearXNG** or zero-key **DuckDuckGo HTML**), **SSRF-Protected Webpage Reader** (blocks loopback/private/metadata IPs), and **Read-Only Workspace File Tools** (strictly scoped to a chosen folder, symlink-canonicalized, blocking `.env`/`.git`/keys).
  - Supports **Ask Before Running** inline approval (`Allow & Run` / `Deny`) or automatic read-only execution—with zero shell or file-write tools by design.
- **Native Markdown + LaTeX + Themes + `⌘K` Command Palette:** Zero-WebView block + inline Markdown and LaTeX math renderer, 50fps coalesced token streaming, Raycast-style `⌘K` command bar, floating composer with inline control pills, grouped Inspector cards, and persistent **System / White / Black** theme switcher.

---

## Screenshots

### Apple MLX Mode
![Black9 running Apple MLX](docs/assets/black9-mlx.jpg)

### Ollama Mode
![Black9 running Ollama](docs/assets/black9-ollama.jpg)

---

## Quick Start

### Requirements
- **macOS 15.0+** (Apple Silicon `arm64`)
- **Xcode / Swift 6** (for building from source)
- **Ollama** ([ollama.com](https://ollama.com)) and/or **Homebrew `mlx-lm`**

### 1. Build & Launch `Black9.app`
```zsh
git clone https://github.com/MridulTailor/Black9.git
cd Black9
./Scripts/build_app.sh
open ./build/Black9.app
```

### 2. Optional: Enable Native Apple MLX Mode
Install Apple's `mlx-lm` via Homebrew:
```zsh
brew install mlx-lm
```
Download any 4-bit MLX `safetensors` model from `mlx-community` (for example, `mlx-community/Qwen3-4B-4bit`):
```zsh
/opt/homebrew/opt/mlx-lm/libexec/bin/python -c "from huggingface_hub import snapshot_download; snapshot_download('mlx-community/Qwen3-4B-4bit')"
```
Then open **Black9**, switch the toolbar toggle from **Ollama** to **MLX**, and click **Start MLX** (or run `./Scripts/start_mlx_server.sh`).

### 3. Optional: Tune Ollama Server for Apple Silicon
Run the included helper script, then quit and reopen Ollama:
```zsh
./Scripts/tune_ollama.sh
```
This configures:
- `OLLAMA_FLASH_ATTENTION=1` — lowers attention memory scaling and speeds up prefill.
- `OLLAMA_KV_CACHE_TYPE=q8_0` — cuts KV cache RAM usage by ~50% with near-lossless accuracy.
- `OLLAMA_KEEP_ALIVE=30m` — keeps models resident in Unified Memory between prompts.

---

## Maximizing Local Tokens/Sec on Apple Silicon

1. **Stay 100% in GPU / Unified Memory:** LLM decode is memory-bandwidth bound. Keep total model weights + KV cache inside the Safe Metal Budget shown in Black9's **Speed Guide** so Ollama never spills layers to CPU/swap.
2. **Use 4-bit weights (`4-bit` MLX or `Q4_K_M` GGUF):** Moves roughly half the bytes per token vs `Q8_0` (~2× decode speed).
3. **Keep `num_ctx` & conversation prefixes steady:** Leaving `Ctx: 4096` and your system prompt unchanged lets Ollama and MLX reuse the prompt KV prefix cache across turns.
4. **Keep Mac plugged into power:** macOS throttles GPU clocks on battery.

---

## Running Tests

```zsh
mkdir -p /tmp/black9-swift-cache
swiftc -parse-as-library \
  -target arm64-apple-macosx15.0 \
  -sdk "$(xcrun --show-sdk-path)" \
  -module-cache-path /tmp/black9-swift-cache \
  Sources/Black9/Models.swift \
  Sources/Black9/OllamaClient.swift \
  Sources/Black9/MLXClient.swift \
  Sources/Black9/MarkdownView.swift \
  Sources/Black9/ToolEngine.swift \
  Tests/VerifyCore.swift \
  -o /tmp/VerifyCore && /tmp/VerifyCore
```

---

## Project Layout

```text
Black9/
├── Package.swift                  # Swift 6 Package manifest
├── Resources/
│   ├── AppIcon.icns               # Multi-resolution macOS icon
│   ├── AppIcon.png                # 1024x1024 squircle icon source
│   └── Info.plist                 # Bundle metadata (app.black9.mac)
├── Scripts/
│   ├── build_app.sh               # Release build + ad-hoc codesign -> build/Black9.app
│   ├── start_mlx_server.sh        # Standalone mlx_lm.server launcher
│   └── tune_ollama.sh             # macOS launchctl Flash Attention & KV cache setup
├── Sources/Black9/
│   ├── Black9App.swift            # App entry point & lifecycle cleanup
│   ├── ChatStore.swift            # State store, 50fps coalescing, MLX/Ollama process manager
│   ├── CommandPaletteView.swift   # Raycast-inspired ⌘K command bar
│   ├── ContentView.swift          # Unified UI, floating composer, telemetry, sticky tool bar
│   ├── HardwareGuideView.swift    # Dynamic hardware detector, /api/ps & tuning guide
│   ├── InspectorView.swift        # Exact Wire JSON inspector, sampling & MLX controls
│   ├── MLXClient.swift            # OpenAI SSE client for mlx_lm.server + HF cache scan
│   ├── MarkdownView.swift         # Native SwiftUI block + inline Markdown renderer
│   ├── Models.swift               # Settings, metrics, Ollama/MLX schemas, hardware info
│   ├── OllamaClient.swift         # Native /api/chat NDJSON streaming & inline <think> parser
│   └── ToolEngine.swift           # Free, open-source, SSRF/path-sandboxed local & web tools
└── Tests/
    └── VerifyCore.swift           # Payload, parser, discovery, and hardware tests
```

## License

[MIT](LICENSE)
