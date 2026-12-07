#!/usr/bin/env bash

# Serves FOLDER as a release's host would, for a release that doesn't
# exist yet: FOLDER/vVERSION/NAME answers at BASE/vVERSION/NAME, which is
# where fledge build downloads NAME when FLEDGE_RUNTIME_MIRROR is BASE
# (Fledge::Runtimes). Python's http.server serves it in the background,
# started as package-managers.yml starts it on each system: with nohup,
# and on Windows with PowerShell's Start-Process. Once it answers,
# FLEDGE_RUNTIME_MIRROR=BASE goes to GITHUB_ENV, for the job's later
# steps.
#
#   .github/scripts/serve-runtimes.sh FOLDER [PORT]
set -euo pipefail

folder=$1
port=${2:-8766}
base="http://127.0.0.1:$port"

if [ "${RUNNER_OS:-}" = Windows ]; then
  pwsh -NoProfile -Command \
    "Start-Process -FilePath python -ArgumentList '-m', 'http.server', '$port', '--bind', '127.0.0.1', '--directory', '$folder' -WindowStyle Hidden"
else
  nohup python3 -m http.server "$port" --bind 127.0.0.1 --directory "$folder" >"$folder.log" 2>&1 &
fi

"$(dirname "$0")/package-manager-serve.sh" "$base"
echo "FLEDGE_RUNTIME_MIRROR=$base" >>"${GITHUB_ENV:?GITHUB_ENV is not set}"
