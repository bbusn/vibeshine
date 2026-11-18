#!/usr/bin/env bash
# Builds and runs the standalone host checks with the project's own toolchain
# (MSYS2 UCRT64). Start it from that environment, for example from PowerShell:
#   $env:MSYSTEM='UCRT64'; & <msys64>\usr\bin\bash.exe -lc "<repo>/tools/run_host_checks.sh"
# Pass the names of the checks to run, or nothing for all of them.
set -euo pipefail
export PATH="/ucrt64/bin:/usr/bin:$PATH"
cd "$(dirname "$0")/.."
out=build/microphone-tests
mkdir -p "$out"
json_include=""
for candidate in third-party/nlohmann_json/include third-party/nlohmann_json/single_include build/microphone-release/_deps/nlohmann_json-src/include; do
  if [ -f "$candidate/nlohmann/json.hpp" ]; then json_include="-I$candidate"; break; fi
done
flags="-std=c++20 -O1 -Wall -Wextra -I."
wanted=" $* "
run() {
  local name="$1"; shift
  if [ "$wanted" != "  " ] && [[ "$wanted" != *" $name "* ]]; then return; fi
  echo "== $name"
  g++ $flags "$@" -o "$out/$name.exe"
  "$out/$name.exe"
}
run adaptive-fec-checks tools/tests/adaptive_fec_checks.cpp -static
run idr-spacing-checks tools/tests/idr_spacing_checks.cpp -static
run host-upload-checks $json_include tools/tests/host_upload_checks.cpp -static -lwtsapi32 -luserenv -lshell32 -lole32 -luuid
run microphone-contracts tools/tests/microphone_contracts.cpp src/microphone.cpp -static -lopus -lbcrypt -lavrt -lole32 -luuid -lksuser -lwinmm
for extra in tools/tests/*_checks.cpp; do
  name="$(basename "$extra" .cpp | tr _ -)"
  case "$name" in adaptive-fec-checks|idr-spacing-checks|host-upload-checks|host-clipboard-checks) continue ;; esac
  run "$name" "$extra" -static
done
