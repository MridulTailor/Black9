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
exec "$SERVER_BIN" \
  --host 127.0.0.1 \
  --port "$PORT" \
  --max-tokens 4096 \
  --temp 0.6 \
  --min-p 0.05 \
  --prefill-step-size 1024 \
  --prompt-cache-bytes 1G \
  --model "$MODEL"
