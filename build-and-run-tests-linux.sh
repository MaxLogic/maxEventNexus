#!/usr/bin/env bash
set -euo pipefail

# Delphi cross-compiles on Windows. The executable and both child probes run in WSL.
root="$(cd -- "$(dirname -- "$0")" && pwd)"
run="$(mktemp -d /tmp/maxeventnexus.XXXXXXXX)"
trap 'rm -rf -- "$run"' EXIT
helper="$(wslpath -aw "$root/build/Build-LinuxTests.ps1")"
target="$(wslpath -aw "$run")"
pwsh.exe -NoProfile -NonInteractive -File "$helper" -Destination "$target"
cd "$run"
chmod +x MaxEventNexusTests
timeout -k 5s 120s ./MaxEventNexusTests "$@"
