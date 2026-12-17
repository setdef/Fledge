#!/usr/bin/env bash

# misses-watch.yml's one step, on a checkout of trunk's
# .github/workflows/misses.yml.
#
# Starts a run of misses.yml (what lib/'s tests miss, each day) on trunk
# when none has started since the latest time of day that misses.yml's
# schedule is set for, and 3 hours have passed since that time. GitHub
# starts scheduled runs late or not at all, and didn't start misses.yml's
# on its schedule through 2026-12-17 (issue 500). A run of any event counts, whatever its result,
# and so does one that started earlier and is still under way, since a
# full run takes hours. The 3 hours give GitHub's schedule time to
# start the day's run, so that two runs seldom start for one day.
#
# GH_TOKEN is the token gh uses, which may read misses.yml's runs and
# start one, and GITHUB_REPOSITORY the repository whose run it is.
# WATCH_NOW, when set, is the time to act at, in seconds since the epoch.
set -euo pipefail

: "${GITHUB_REPOSITORY:?}"
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
grace=$((3 * 3600))
now=${WATCH_NOW:-$(date +%s)}

# jq.exe writes CRLF, and a CR left on a value matches nothing. The
# script runs on Linux in the workflow, and on Windows in its test.
jq() {
  command jq "$@" | tr -d '\r'
}

say() {
  echo "$*" | tee -a "$summary"
}

read -r minute hour < <(awk '/^[[:space:]]*- cron:/ { gsub(/"/, ""); print $3, $4; exit }' .github/workflows/misses.yml)
if ! [[ "${minute:-}" =~ ^[0-9]+$ && "${hour:-}" =~ ^[0-9]+$ ]]; then
  echo "::error::.github/workflows/misses.yml has no schedule at a fixed hour and minute of the day"
  exit 1
fi

# The latest time of day the schedule is set for that isn't after now, in UTC.
scheduled=$(jq -n --argjson now "$now" --argjson at "$((10#$hour * 3600 + 10#$minute * 60))" '
  ($now - ($now % 86400) + $at) as $today
  | if $today > $now then $today - 86400 else $today end')

if [ "$now" -lt $((scheduled + grace)) ]; then
  say "Less than 3 hours since the time misses.yml's schedule is set for, so GitHub may still start the day's run."
  exit 0
fi

mkdir -p tmp
gh api "repos/$GITHUB_REPOSITORY/actions/workflows/misses.yml/runs?per_page=30" >tmp/misses-runs.json
since=$(jq -r --argjson scheduled "$scheduled" '
  [.workflow_runs[]
   | select(.status != "completed" or (.created_at | fromdateiso8601) >= $scheduled)]
  | length' tmp/misses-runs.json)

if [ "$since" -gt 0 ]; then
  say "A run of misses.yml started since the time its schedule is set for, or is under way."
  exit 0
fi

gh workflow run misses.yml --repo "$GITHUB_REPOSITORY" --ref trunk
echo "::warning::GitHub's schedule didn't start misses.yml today."
say "Started misses.yml: no run started since the time its schedule is set for, more than 3 hours ago."
