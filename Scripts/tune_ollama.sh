#!/usr/bin/env zsh
set -euo pipefail

echo "Configuring macOS launchctl environment variables for Ollama..."
launchctl setenv OLLAMA_FLASH_ATTENTION 1
launchctl setenv OLLAMA_KV_CACHE_TYPE q8_0
launchctl setenv OLLAMA_KEEP_ALIVE 30m

echo ""
echo "Applied:"
echo "  OLLAMA_FLASH_ATTENTION = $(launchctl getenv OLLAMA_FLASH_ATTENTION)"
echo "  OLLAMA_KV_CACHE_TYPE   = $(launchctl getenv OLLAMA_KV_CACHE_TYPE)"
echo "  OLLAMA_KEEP_ALIVE      = $(launchctl getenv OLLAMA_KEEP_ALIVE)"
echo ""
echo "Next steps:"
echo "  1. Quit the Ollama menu bar app completely (or pkill ollama)."
echo "  2. Reopen Ollama so it inherits the new launchctl environment."
echo "  3. After running a prompt, verify 100% GPU residency and runner with: ollama ps"
