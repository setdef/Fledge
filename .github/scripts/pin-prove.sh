#!/usr/bin/env bash

# pin-watch.yml's proof of a move. Moves every pin the watch's REPORT found
# behind, or only NAME, with tasks/pin_move.rb, regenerates
# docs/reference/licensing.md, commits the move on top of the checkout, and
# pushes it to the branch pin-move, which only this script writes. It then
# starts a full run of ci.yml on that branch, waits for it, and deletes the
# branch. Green, it puts the move on trunk: as it is when trunk has not moved,
# and rebased onto trunk otherwise, when that rebases cleanly and making
# the move again on trunk's tip leaves exactly the rebased tree, with a run of
# ci.yml started on trunk to judge the two together, since a push made with
# the workflow's token starts none. When making the move again changes a
# file, or ends with another status than the first move did, or moves other
# pins, nothing lands: the summary lists the pins and the files,
# the job ends as if it were green, and the next run of the watch moves and
# proves the pin on trunk as it stands then.
#
#   .github/scripts/pin-prove.sh REPORT [NAME]
#
# It exits 1 when a pin behind could not be moved, after proving the
# rest, when no run of the proof started, and when the proof was red for
# a single pin. A red proof of several pins exits 0 with proven=false in
# GITHUB_OUTPUT, for the workflow to prove each alone. It writes moved,
# the names it moved as JSON, there too, and two commits of trunk: landed,
# the move's own commit, once that commit's own run is green (a run
# red only for jobs no runner took is run again, up to twice, and its
# newest attempt judges, whoever started the attempts, as "A job no
# runner took" of releases.md says), and
# release, the commit to release, whose own run passed every job. Both
# are the move's commit when it landed as proven, whose run is the
# proof's. When it was rebased, the script waits for the run its dispatch
# on trunk started, the newest dispatched run created at or after the
# dispatch, whatever commit it is the head of. Green and of the landed
# commit, that run sets both. Green and of a later commit that descends
# from the landed one, so that it holds the move, it sets release alone,
# to that commit. When that run is red, is of a commit that does not
# hold the move, or never started, the move has landed all the same and
# the script exits as if it were green, with neither, a warning, and
# what was found named in the summary: the move passed its proof, and a
# red trunk is the run of ci.yml's to report.
#
# PIN_PROVE_LAND=false proves and lands nothing on trunk.
# PIN_PROVE_DRY_RUN=true commits the move in the checkout and stops,
# pushing and starting nothing. GH_TOKEN is the token gh uses.
#
# Its waits take their lengths from the environment, so that a test can
# shorten them; each default is what the workflow runs with.
# PIN_PROVE_START_TRIES (60) is how many times it looks for the run a
# dispatch started, PIN_PROVE_START_SECONDS (10) the seconds between
# those looks, and PIN_PROVE_RUN_SECONDS (60) the seconds between its
# looks at a run that has not ended.
set -euo pipefail

report=$1
only=${2:-}
branch=pin-move
land=${PIN_PROVE_LAND:-true}
dry=${PIN_PROVE_DRY_RUN:-false}
start_tries=${PIN_PROVE_START_TRIES:-60}
start_seconds=${PIN_PROVE_START_SECONDS:-10}
run_seconds=${PIN_PROVE_RUN_SECONDS:-60}
output=${GITHUB_OUTPUT:-/dev/null}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
bot=(-c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com")

mkdir -p tmp
rm -f tmp/pin-move-message.txt
args=("$report" --message tmp/pin-move-message.txt)
if [ -n "$only" ]; then args+=(--only "$only"); fi
moving=0
ruby tasks/pin_move.rb "${args[@]}" >tmp/pin-move.txt || moving=$?
cat tmp/pin-move.txt
{
  echo '```'
  cat tmp/pin-move.txt
  echo '```'
} >>"$summary"
moved=$(awk '$1 == "moved" { print $2 }' tmp/pin-move.txt)
count=$(echo "$moved" | grep -c . || true)
echo "moved=$(echo "$moved" | jq --raw-input --null-input --compact-output '[inputs | select(length > 0)]')" >>"$output"
if [ "$count" -eq 0 ]; then
  echo "proven=none" >>"$output"
  exit "$moving"
fi

bundle exec rake licensing
git add --all
git "${bot[@]}" commit --quiet --file tmp/pin-move-message.txt
git log -1 --stat --format='%h %s' | cat
if [ "$dry" = true ]; then
  echo "Dry run: would push $(git rev-parse HEAD) to $branch, run ci.yml there, and land it on trunk: $land"
  exit "$moving"
fi

# follow's return when no run started.
no_run=2

# Pushes HEAD to the branch, runs ci.yml there, and waits for it; sets
# commit, run, head, and url, and returns follow's status.
prove() {
  commit=$(git rev-parse HEAD)
  git push --quiet --force origin "HEAD:refs/heads/$branch"
  follow "$branch" "$commit"
}

# Waits for run to be completed in attempt MIN or a later one, and sets
# conclusion and attempt to its. After a rerun GitHub keeps answering
# with the attempt that ended until the new one starts, so the attempt
# is part of the wait.
settle() {
  local state=-
  until [ "$state" = completed ] && [ "$attempt" -ge "$1" ]; do
    gh run watch "$run" --interval "$run_seconds" >tmp/pin-proof.txt 2>&1 || tail -n 5 tmp/pin-proof.txt
    state=-
    read -r state conclusion attempt < <(gh run view "$run" --json status,conclusion,attempt \
      --jq '.status + " " + (.conclusion // "-") + " " + (.attempt | tostring)') || attempt=0
    { [ "$state" = completed ] && [ "$attempt" -ge "$1" ]; } || sleep "$run_seconds"
  done
}

# Makes the move again on trunk's tip (FETCH_HEAD), the way the proof's move was
# made, and compares the result with the tree of commit $1, the proven
# move rebased onto that tip. Returns 0 when the two trees are the same.
# Otherwise it leaves the paths that differ in drift, or nothing when
# the move could not be made again, and says why in tmp/pin-recheck.txt.
# It leaves HEAD at $1.
recheck() {
  local again=0 redone
  git checkout --quiet --detach FETCH_HEAD
  ruby tasks/pin_move.rb "${args[@]}" >tmp/pin-recheck.txt 2>&1 || again=$?
  redone=$(awk '$1 == "moved" { print $2 }' tmp/pin-recheck.txt)
  bundle exec rake licensing
  git add --all
  drift=$(git diff --cached --name-only "$1")
  git reset --quiet --hard "$1"
  # The move must end as it did the first time (with status 1 when a pin
  # could not be moved) and move the same pins. Any other end means it
  # could not be made again, and the tree differs from the commit's by
  # what it did not write: that difference says nothing.
  if [ "$again" -ne "$moving" ] || [ "$redone" != "$moved" ]; then
    drift=
    return 1
  fi
  [ -z "$drift" ]
}

# Asks tasks/runnerless_runs.rb whether the red run's only red jobs are
# ones no runner took, and if so it has run them again: returns 0. It
# returns non-zero for any other red, and for a failure of GitHub's API,
# which leaves the run red as it is.
rerun_if_no_runner() {
  local said code=0
  said=$(ruby tasks/runnerless_runs.rb "$run" "$attempt" --exit-status 2>&1) || code=$?
  echo "$said" | tee -a "$summary"
  [ "$code" -eq 0 ]
}

# Starts ci.yml on BRANCH and waits for the run it started. With COMMIT,
# that run is the one whose head is COMMIT, as on pin-move, whose head
# is the commit just pushed. Without it, as on trunk, where a push may
# land between the move's and the dispatch and a dispatch runs trunk's
# head as it is then, it is the newest dispatch of ci.yml on BRANCH
# created at or after the time of this dispatch, whatever its head. Sets
# run, head (the run's commit), and url. Returns 0 for a green run, 1 for
# a run that is not green, and $no_run when none started.
follow() {
  local since found
  since=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  gh workflow run ci.yml --ref "$1"
  run=
  head=
  url=
  for _ in $(seq "$start_tries"); do
    if [ -n "${2:-}" ]; then
      found=$(gh run list --workflow ci.yml --branch "$1" --event workflow_dispatch --commit "$2" \
        --json databaseId,headSha --jq '.[0] | select(.) | "\(.databaseId) \(.headSha)"')
    else
      found=$(gh run list --workflow ci.yml --branch "$1" --event workflow_dispatch \
        --json databaseId,headSha,createdAt \
        --jq "[.[] | select(.createdAt >= \"$since\")] | sort_by(.databaseId) | last // empty | \"\(.databaseId) \(.headSha)\"")
    fi
    if [ -n "$found" ]; then
      run=${found%% *}
      head=${found#* }
      break
    fi
    sleep "$start_seconds"
  done
  if [ -z "$run" ]; then
    echo "::error::No run of ci.yml started on $1 for ${2:-a dispatch made at $since}"
    return "$no_run"
  fi
  url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$run"
  echo "Proving $head in $url"
  # gh run watch can end before the run does, on an error of its own:
  # in the first real proof of llvm-mingw alone it ended 2.5 minutes into
  # a run in which no job had failed. So the verdict is the run's
  # conclusion, read once the run is completed, and the job's timeout
  # bounds the wait.
  attempt=0
  settle 1
  # A run red only because no runner took a job has failed nothing:
  # runnerless_runs.rb, the rule runnerless.yml uses, says so and runs
  # the failed jobs again, at most twice, and the new attempt is judged.
  # When it leaves the run because it is on a later attempt now, as when
  # runnerless.yml ran the failed jobs again first, that attempt is the
  # one to judge, and the task's cap of attempts counts it.
  while [ "$conclusion" = failure ]; do
    if rerun_if_no_runner; then
      settle $((attempt + 1))
      continue
    fi
    latest=$(gh run view "$run" --json attempt --jq '.attempt') || latest=$attempt
    [ "$latest" -gt "$attempt" ] || break
    settle "$latest"
  done
  if [ "$conclusion" = success ]; then return 0; fi
  # What the summary says of a red run: each job that failed, and its
  # step, or that the run was cancelled, which judges nothing.
  {
    echo "CI $conclusion: $url"
    gh run view "$run" --json jobs --jq '.jobs[] | select(.conclusion == "failure" or .conclusion == "timed_out")
      | "- \(.name): \([.steps[]? | select(.conclusion == "failure") | .name] | join(", "))"' || true
  } | tee -a "$summary"
  return 1
}

trap 'git push --quiet origin --delete "$branch" || true' EXIT
proof=0
prove || proof=$?
# Before the move lands, a proof with no run is the proof's failure.
if [ "$proof" -eq "$no_run" ]; then exit 1; fi
# A move that changes what a runtime holds (a new rv-ruby's gems, say)
# leaves docs/reference/licensing.md and runtime/audited.yml behind the runtimes
# CI built; when that is all that failed, CI's Licensing page job has
# uploaded both as they should be, and the move takes them and is
# proved once more.
if [ "$proof" -ne 0 ] &&
  [ "$(gh run view "$run" --json jobs --jq '[.jobs[] | select(.conclusion == "failure") | .name] | join(",")')" = "Licensing page is current" ]; then
  gh run download "$run" --name licensing-page --dir tmp/licensing-page
  cp tmp/licensing-page/licensing.md docs/reference/licensing.md
  cp tmp/licensing-page/audited.yml runtime/audited.yml
  git add docs/reference/licensing.md runtime/audited.yml
  git "${bot[@]}" commit --quiet --amend --no-edit
  echo "Took docs/reference/licensing.md and runtime/audited.yml from $url, and proving again." | tee -a "$summary"
  proof=0
  prove || proof=$?
  if [ "$proof" -eq "$no_run" ]; then exit 1; fi
fi
if [ "$proof" -ne 0 ]; then
  echo "proven=false" >>"$output"
  echo "Red: $url" | tee -a "$summary"
  if [ "$count" -gt 1 ]; then exit "$moving"; fi
  echo "::error::The move of $moved did not pass CI: $url"
  exit 1
fi
echo "proven=true" >>"$output"
echo "Green: $url" | tee -a "$summary"
if [ "$land" != true ]; then
  echo "Proven, and left off trunk as asked."
  exit "$moving"
fi

# Onto trunk: as proven when trunk has not moved since, and rebased
# otherwise. A push another push beat is tried again.
for _ in 1 2 3; do
  git fetch --quiet origin trunk
  if git merge-base --is-ancestor FETCH_HEAD HEAD; then
    if git push --quiet origin HEAD:refs/heads/trunk; then
      echo "landed=$commit" >>"$output"
      echo "release=$commit" >>"$output"
      echo "Landed $commit on trunk as proven." | tee -a "$summary"
      exit "$moving"
    fi
    continue
  fi
  git reset --quiet --hard "$commit"
  if ! git "${bot[@]}" rebase --quiet FETCH_HEAD; then
    git rebase --abort
    echo "::error::The proven move $commit does not rebase cleanly onto trunk"
    exit 1
  fi
  bundle exec rake licensing
  if [ -n "$(git status --porcelain)" ]; then
    git add --all
    git "${bot[@]}" commit --quiet --amend --no-edit
  fi
  # The proof was of the diff as computed on the older trunk. What
  # trunk gained meanwhile can change what the move writes, which the
  # rebase does not see, so the move lands only when making it again on
  # trunk's tip leaves exactly this tree. Otherwise nothing lands, and
  # the next run of the watch moves and proves the pin on trunk as it
  # stands then.
  if ! recheck "$(git rev-parse HEAD)"; then
    pins=${moved//$'\n'/, }
    if [ -n "$drift" ]; then
      why="making the move again on trunk's tip changes ${drift//$'\n'/, }, which the proof did not see"
    else
      why="the move could not be made again on trunk's tip"
    fi
    echo "::warning::The proven move of $pins was not landed: $why"
    {
      echo "Not landed: the move of $pins passed its proof, yet $why. The next run of the watch moves and proves it on trunk as it stands then."
      if [ -z "$drift" ]; then
        echo '```'
        cat tmp/pin-recheck.txt
        echo '```'
      fi
    } | tee -a "$summary"
    exit "$moving"
  fi
  if git push --quiet origin HEAD:refs/heads/trunk; then
    landed=$(git rev-parse HEAD)
    echo "Landed $commit on trunk as $landed, rebased; ci.yml runs on trunk to judge it." | tee -a "$summary"
    # The move is on trunk, and it passed its own proof, so whatever
    # follows ends this job green, and says what happened. What a red run
    # on trunk found is trunk's, with what landed meanwhile, and ci.yml's
    # own failure on trunk calls a person to it. A run that never started
    # judges nothing. Neither is offered to the release, which needs a
    # commit that holds the move and whose own run is green
    # (runtimes.md, "The proof").
    judged=0
    follow trunk || judged=$?
    if [ "$judged" -eq "$no_run" ]; then
      echo "::warning::The move landed on trunk as $landed, and no run of ci.yml started on trunk to judge it"
      echo "Landed, and not released: no run of ci.yml started on trunk to judge it." | tee -a "$summary"
      exit "$moving"
    fi
    # A dispatch runs trunk's head as it is then, which is a later
    # commit than the landed one when a push came between. Whether that
    # commit holds the move is git's to say once trunk is fetched; a
    # commit git does not have, or that does not descend from the landed
    # one, does not.
    whose=
    release=$landed
    holds=true
    if [ "$head" != "$landed" ]; then
      git fetch --quiet origin trunk
      if git merge-base --is-ancestor "$landed" "$head" 2>/dev/null; then
        whose=", of $head, a later commit that holds the move,"
        release=$head
      else
        whose=", of $head, a commit that does not hold the move,"
        holds=false
      fi
    fi
    if [ "$judged" -ne 0 ]; then
      echo "::warning::The move landed on trunk as $landed, and trunk's run$whose is red with what landed meanwhile: $url"
      echo "Landed, and not released: the run of ci.yml on trunk$whose is red, which is trunk's to answer for: $url" | tee -a "$summary"
      exit "$moving"
    fi
    if [ "$holds" != true ]; then
      echo "::warning::The move landed on trunk as $landed, and trunk's green run$whose is of no commit that holds it: $url"
      echo "Landed, and not released: the run of ci.yml on trunk that judged it$whose is green: $url. The release needs a run of a commit that holds the move." | tee -a "$summary"
      exit "$moving"
    fi
    if [ "$release" = "$landed" ]; then
      echo "landed=$landed" >>"$output"
      echo "Green on trunk: $url" | tee -a "$summary"
    else
      echo "Green on trunk, for $release, a later commit that holds the move, which the release takes: $url" | tee -a "$summary"
    fi
    echo "release=$release" >>"$output"
    exit "$moving"
  fi
done
echo "::error::trunk moved under every try to land $commit"
exit 1
