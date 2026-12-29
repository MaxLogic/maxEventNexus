#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: $0 <analysis-summary-md> [threshold-csv]" >&2
  exit 2
fi

# FixInsight reports Windows paths. Use the same path and hash checks in WSL.
checker="$(wslpath -aw "$(dirname -- "$0")/check-analysis-thresholds.ps1")"
summary="$(wslpath -aw "$1")"
args=("$summary")
if [[ $# -eq 2 ]]; then
  thresholds="$(wslpath -aw "$2")"
  args+=("$thresholds")
fi
exec powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$checker" "${args[@]}"
