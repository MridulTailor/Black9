#!/usr/bin/env zsh
set -euo pipefail

DEFAULT_MODEL="mlx-community/Qwen3-4B-4bit"
MODEL="${1:-$DEFAULT_MODEL}"
PORT="${2:-8080}"

SERVER_BIN=""
for candidate in \
  "/opt/homebrew/opt/mlx-lm/bin/mlx_lm.server" \
  "/opt/homebrew/bin/mlx_lm.server" \
  "/usr/local/opt/mlx-lm/bin/mlx_lm.server" \
  "$HOME/.local/share/black9-mlx/bin/mlx_lm.server" \
  "$HOME/.local/share/laminar-mlx/bin/mlx_lm.server" \
  "$HOME/.local/share/ollafast-mlx/bin/mlx_lm.server"
do
  if [ -x "$candidate" ]; then
    SERVER_BIN="$candidate"
    break
  fi
done

if [ -z "$SERVER_BIN" ]; then
  echo "mlx-lm not found. Installing via Homebrew..."
  brew install mlx-lm
  SERVER_BIN="/opt/homebrew/opt/mlx-lm/bin/mlx_lm.server"
fi

echo "Starting Apple MLX server on http://127.0.0.1:$PORT"
echo "Initial model: $MODEL"
echo "Security: safetensors only (trust_remote_code disabled)."
PY_BIN="$(head -n 1 "$SERVER_BIN" | sed 's/^#!//')"
if [ -x "$PY_BIN" ]; then
  exec "$PY_BIN" -c '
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
' \
    --host 127.0.0.1 \
    --port "$PORT" \
    --max-tokens 4096 \
    --temp 0.6 \
    --min-p 0.05 \
    --prefill-step-size 1024 \
    --prompt-cache-size 2 \
    --prompt-cache-bytes 1G \
    --model "$MODEL"
fi

exec "$SERVER_BIN" \
  --host 127.0.0.1 \
  --port "$PORT" \
  --max-tokens 4096 \
  --temp 0.6 \
  --min-p 0.05 \
  --prefill-step-size 1024 \
  --prompt-cache-size 2 \
  --prompt-cache-bytes 1G \
  --model "$MODEL"
