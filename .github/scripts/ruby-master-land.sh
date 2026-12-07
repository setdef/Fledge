#!/usr/bin/env bash

# ruby-master.yml's landing, after a night in which every build and
# parity check passed. Ruby serves only the newest snapshot of its
# master, so this keeps the tarball the night tested, unchanged, as the
# pre-release inputs-ruby-master-DAY-REVISION of this repository (when
# none keeps it yet), reads it back and checks its SHA-256, moves the
# pins to that copy with tasks/ruby_snapshot.rb, regenerates
# docs/reference/licensing.md, and commits the move to trunk. Trunk then
# carries a Ruby master that passed Fledge's checks within a day.
#
#   .github/scripts/ruby-master-land.sh
#
# DATE, REVISION, and SHA256 name the night's snapshot; GH_TOKEN is the
# token gh uses, and GITHUB_REPOSITORY the repository that keeps the
# snapshot and takes the commit. The tarball is tmp/ruby-master/
# snapshot-master.tar.gz, as the nightly run's first job kept it.
#
# Trunk already carrying a snapshot of that day or a later one lands
# nothing, as does trunk already carrying this one. A push that another
# push beat starts over on trunk's new tip, since the pins are written
# from the snapshot, not rebased. The pre-release is never overwritten:
# one that exists must hold the bytes the night tested, or the script
# fails.
set -euo pipefail

: "${DATE:?}" "${REVISION:?}" "${SHA256:?}" "${GITHUB_REPOSITORY:?}"
tarball=tmp/ruby-master/snapshot-master.tar.gz
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
bot=(-c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com")

sha256() {
  if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}

tag=$(ruby -r ./tasks/ruby_snapshot -e 'puts RubySnapshot.tag(ARGV[0], ARGV[1])' "$DATE" "$REVISION")

echo "$SHA256  $tarball" | sha256 -c - >/dev/null || {
  echo "::error::$tarball is not the SHA-256 $SHA256 that the night tested"
  exit 1
}

# The kept copy: made once, and read back whether this run made it or an
# earlier run of the same night did.
if ! gh release view "$tag" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
  mkdir -p tmp
  {
    echo "Pinned input, not a Fledge release."
    echo
    echo "Ruby's master of $DATE, revision \`$REVISION\`, as cache.ruby-lang.org served it, unchanged, with the SHA-256 \`$SHA256\`. Ruby serves only the newest snapshot there, and Fledge's nightly run against Ruby's master passed on this one, so this release keeps it for the pins of \`runtime/sources.yml\` that name it."
    if [ -n "${GITHUB_RUN_ID:-}" ]; then
      echo
      echo "Kept by ${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID."
    fi
  } >tmp/ruby-master-notes.md
  gh release create "$tag" --repo "$GITHUB_REPOSITORY" --prerelease --latest=false --target "$(git rev-parse HEAD)" \
    --title "Pinned input: Ruby's master of $DATE, $REVISION" --notes-file tmp/ruby-master-notes.md "$tarball"
fi
rm -rf tmp/ruby-master-kept
gh release download "$tag" --repo "$GITHUB_REPOSITORY" --dir tmp/ruby-master-kept --pattern snapshot-master.tar.gz
echo "$SHA256  tmp/ruby-master-kept/snapshot-master.tar.gz" | sha256 -c - >/dev/null || {
  echo "::error::$tag holds a file other than the one the night tested; nothing is overwritten"
  exit 1
}
echo "Ruby's master of $DATE, $REVISION, is kept as $tag." | tee -a "$summary"

# The message is the move's own commit message.
{
  echo "chore: move Ruby's master to $DATE, $REVISION"
  echo
  echo "The nightly run against Ruby's master passed on this snapshot, kept as"
  echo "the pre-release $tag, and moved the pins of every Ruby Fledge builds"
  echo "from source, and the license map's entry for it, with"
  echo "tasks/ruby_snapshot.rb. Trunk's builds now carry it."
  echo
  echo "Provenance: requested"
} >tmp/ruby-master-message.txt

for _ in 1 2 3; do
  git fetch --quiet origin trunk
  git reset --quiet --hard FETCH_HEAD
  carried=$(ruby -ryaml -e 'print YAML.safe_load_file("runtime/sources.yml").dig("musl-ruby", "ruby", "url")[/inputs-ruby-master-(\d{8})-/, 1]')
  if [[ -n "$carried" && "$carried" > "${DATE//-/}" ]]; then
    echo "Trunk carries Ruby's master of $carried, later than $DATE; nothing lands." | tee -a "$summary"
    exit 0
  fi
  ruby tasks/ruby_snapshot.rb keep "$DATE" "$REVISION" "$SHA256"
  bundle exec rake licensing
  if [ -z "$(git status --porcelain)" ]; then
    echo "Trunk carries it already; nothing lands." | tee -a "$summary"
    exit 0
  fi
  git add --all
  git "${bot[@]}" commit --quiet --file tmp/ruby-master-message.txt
  if git push --quiet origin HEAD:refs/heads/trunk; then
    echo "Landed $(git rev-parse HEAD) on trunk." | tee -a "$summary"
    exit 0
  fi
done
echo "::error::trunk moved under every try to land Ruby's master of $DATE"
exit 1
