# Project tools

`tasks/` holds Fledge's tooling: the checks before a push, the jobs that keep pins current and `trunk` green, and the steps of a release. None of it ships in the gem. Most of it runs in CI; [CONTRIBUTING.md](../../../CONTRIBUTING.md) says which commands a contributor runs.

## Setting up and checking

| File | Role |
| - | - |
| `setup.rb` (`bin/setup`) | installs the tools `mise.toml` pins and the bundle, quietly, under a lock so two setups don't race, and builds the docs; on CI, puts the gems in the workspace |
| `fast_check.rb` (`bin/check`, `rake check`) | the check before a push: the commits since the base (by default the upstream, or else `origin/trunk`; with neither, it stops and asks for the base), their trailers, and lint on the files they changed |
| `.config/alibi/*.kdl` (`rake lint:alibi`) | the ways to switch a check off that Fledge bans, one alibi file for each, run by [Alibi](https://github.com/setdef/Alibi), which mise installs at the release `mise.toml` pins; a match that is truly needed has an alibi in its file, with its reason |
| `lint_files.rb`, `ruby_header.rb`, `rbs_parity.rb` | the lint tasks: which files each linter reads, the Ruby header's form, and that every public method has an RBS signature |
| `parallel_runs.rb` | runs a CI leg's tests, or its builds of examples, in one process per CPU, the test files split by their seconds on trunk (`test/durations.yml`, which `test_durations.rb` writes from trunk's logs), and the tests that need the desktop to themselves one at a time after the rest |
| `test_tiers.rb` | splits the tests into the unit tier and `test/integration`, and refuses a unit test that reads a runtime a build left |
| `fixture_gems.rb` (`rake test:fixture_gems`) | the gems written for the tests, in `test/fixtures/gems`, which fixtures keep as `.gem` files in their `vendor/cache` and lock from a host no name server answers for (`gems.fledge.invalid`), or, for `real_gems`, in a `mirror` folder that `.github/scripts/gem-mirror.rb` serves behind a login, so that its build has to ask a gem server; the task builds them again from their sources and writes their SHA-256s into the fixtures' lockfiles, and `test/fixture_gems_test.rb` fails when a kept file no longer holds its source |
| `adr_digest.rb` (`rake adr:digest`) | prints each ADR's title, problem, drivers, and chosen option |
| `windows_dlls.rb` | writes `lib/fledge/linkage/windows.yml`, the DLLs every Windows has, from a pinned list |

## Planning a run of CI

A run of `ci.yml` has one job on each of five kinds of runner, one matrix, and each leg plans which of its checks the run calls for before it does any.

| File | Role |
| - | - |
| `ci_plan.rb` | what a leg checks: on every push, the gate and the most used platforms' tests; on a releasing run, or one that moves the Ruby Fledge releases with, the rest; the apps whose files changed; and nothing whose files are as they were in a run where it passed, naming that run |
| `step_inputs.rb` | the files each check reads, listed by hand, and their digest at a commit, from git's object IDs, with the check's steps in `ci.yml` |
| `passed_steps.rb` | finds the run for trunk in which a check passed on the same files, by the artifact each pass uploads, and waits for an artifact another leg of the run uploads |

### Traps

- **A check's files are listed by hand.** A check that reads a file its list leaves out is reused from an earlier run when only that file changed. Add the file to the check's list in `step_inputs.rb` when a check starts reading it.
- **A check's steps are found by what they mention.** A step of the legs counts as a check's when it mentions the plan's output for that kind of check, such as `tests-`; a step that runs a check without mentioning it is left out of the check's digest, and a change to it reuses the earlier pass.
- **Only trunk's runs count.** A pull request's run takes its workflow from the pull request, whose steps could upload any artifact, so a pass counts only from a run for trunk of this repository.
- **The legs can't wait for each other.** One matrix has no `needs` between its legs, so a leg that needs another's artifact, such as the Windows runtimes that cross-compile on Linux, waits until the run lists it; a failure in the other leg cancels the waiting one.

## Keeping pins current

`pin-watch.yml` runs these once a day, on one runner, and waits on no other run: it moves each pin that is behind in a separate commit, checks what needs no run of CI, and pushes the commits to `trunk`. Trunk's next full run of CI proves them, as it proves anyone's push, and the build cop reverts a move that turned it red, or, when the move changed what a runtime holds and only the licensing page's job failed, takes `runtime/audited.yml` from that run's `licensing-page` artifact, writes the licensing page from it on trunk's tip, and pushes both. Proving each move on a branch first would hold a runner for as long as a full run of CI takes, and run CI again for each pin when moves fail together.

| File | Role |
| - | - |
| `runtime/upstreams.yml` | for each upstream, the pins it moves, where its releases are listed, and any hold, with its reason; last, the holds of reverted moves |
| `pin_watch.rb` | reads every upstream, Ruby's master among them, reports a newer release in the pinned line as the next version and a newer line as news, and fails for an unreadable upstream, an overdue hold, or a line that has ended |
| `pin_move.rb` | moves a pin to a new release: rewrites each pin, its SHA-256, its license entries, and the changelog, from the upstream's digest or a download, and writes the commit message with its `Pin-moved` trailer |
| `pin_check.rb` | before a move is committed, downloads each file it pinned and holds it to its SHA-256, and checks that the license map's entries for the pin name the new release |
| `pin_hold.rb` | holds a pin back from the release a reverted move took it to, from trunk's history |
| `download_cache.rb` | CI's cache of pinned downloads, kept apart by pin, with mirrors tried in order |
| `ruby_snapshot.rb` | reads the day's snapshot of Ruby's master, and pins the copy a pre-release of Fledge's keeps |

## Keeping trunk green

| File | Role |
| - | - |
| `build_cop.rb` | when `trunk` turns red, bisects the batch of commits since the last green run, runs the failing jobs again before blaming a commit, and reverts the commit that fails them, unless it is a person's release or pin commit; when every red run failed the licensing page alone, takes `runtime/audited.yml` from the newest one's `licensing-page` artifact, writes the page from it, and pushes both instead |
| `ci_runs.rb`, `github_api.rb` | find a commit's green run, and talk to GitHub's API with retries |
| `runnerless_runs.rb` | runs again a run whose only red jobs never got a runner, a bounded number of times |
| `stale_caches.rb` | deletes the Actions cache entries no step reads any more: each whose key no step writes, and each but the newest of one step on one platform and branch, since GitHub keeps 10 GiB a repository and evicts the least recently used entry, live or not |

## Releasing

| File | Role |
| - | - |
| `ruby_archive.rb` | builds and publishes a Ruby archive of Fledge's as a pre-release, never overwriting one |
| `rake release` | refuses: no task here publishes to RubyGems.org |

## Traps

- **GitHub's API is shared.** These tools ask GitHub about runs and releases; each retries on failures on GitHub's side, a few times, then stops with what GitHub answered, and never retries a request GitHub refused as wrong.
- **A person's commit is a person's to revert.** `build_cop` never reverts a release, pin, or revert commit; it says so and leaves it. A move the pin watch commits is no such commit: the cop reverts it as it reverts any other.
- **Only CI can write the licensing record.** `runtime/audited.yml` records what every platform's runtime holds, and nothing but CI builds all of them, so a commit that changes what a runtime holds, such as a pin's move, turns trunk's "Licensing page is current" job red with no fault to revert. `build_cop` takes `audited.yml` from that run's `licensing-page` artifact instead, and writes the page from it on trunk's tip, since a later commit may have changed the license map or the page's prose. Trunk's next run judges the two files with the commits before them; a red run that failed any other job is bisected as usual.
- **A hold lives in the history.** `pin_hold.rb` reads the holds from the reverts on `trunk` (a revert of a commit with a `Pin-moved` trailer, and the run in its `Red-run` trailer) and writes `upstreams.yml`'s list from them each day, so a hold needs no record kept anywhere else, and a revert of the move that cleared a hold brings the hold back. The list is last in `upstreams.yml` because the watch writes it whole.
- **A check reads what git tracks.** What a build writes into the working copy, such as the gems that `examples/lota_pop` unpacks under `vendor/cache`, is not Fledge's code, and no check reads it. RDoc, RuboCop, RubyCritic, and Steep take their files from `git ls-files` (`lint_files.rb`), and RuboCop still decides which of those it inspects, so its `Exclude` keeps its meaning. `reuse lint` reads the working copy, so only `.gitignore` keeps a build's output out of its report.
- **A fixture keeps its gems' files, not a recipe for them.** Building a `.gem` again on another computer or another RubyGems can give other bytes, and a lockfile checks each gem by its SHA-256, so the fixtures keep the files `rake test:fixture_gems` built. When Bundler has to ask a server for any gem a lockfile locks, it asks every source, `gems.fledge.invalid` too, and fails; so a fixture moves all its gems at once, a gem Ruby carries among them, such as rake, which Bundler installs again into a `BUNDLE_PATH`.
- **A fixture locks the Bundler that Fledge does.** Every fixture's `BUNDLED WITH` holds the version that Fledge's `Gemfile.lock` holds, with the same checksum (`test/fixture_lockfiles_test.rb`). No runtime's Ruby ships that Bundler, so a build of a fixture ships it, and takes its `.gem` file from where Fledge's setup installed it, among RubyGems' caches. Under a Ruby that lacks it, `bundle install` downloads it from RubyGems.org before it installs anything, so the parity check installs it from that file first (`Parity.bundler_gem`).
- **Pins live in several files.** A move rewrites every place `upstreams.yml` lists for its pin, and `test/pin_move_test.rb` checks that each movable pin is named where the move will look.
