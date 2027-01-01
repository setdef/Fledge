# Project tools

`tasks/` holds Fledge's tooling: the checks before a push, the jobs that keep pins current and `trunk` green, and the steps of a release. None of it ships in the gem. Most of it runs in CI; [CONTRIBUTING.md](../../../CONTRIBUTING.md) says which commands a contributor runs.

## Setting up and checking

| File | Role |
| - | - |
| the `setup` task of `mise.toml` (`bin/setup`, which `bin/check` runs first) | installs the gems `Gemfile.lock` locks with `bundle install`, after `mise run` has installed the tools `mise.toml` pins ([Setting up](#setting-up)) |
| `check_setup.rb` (`bin/check`) | runs the setup the check starts with, with Bundler frozen ([Setting up](#setting-up)) |
| `check_time.rb` (`bin/check`, `rake check`) | the time the check has, from when `bin/check` started ([How long the check takes](#how-long-the-check-takes)) |
| `fast_check.rb` (`bin/check`, `rake check`) | the check before a push: the commits since the base (by default the upstream, or else `origin/trunk`; with neither, it stops and asks for the base), which files they changed, and which files git neither tracks nor ignores |
| `untracked_excludes.rb` | has git ignore, for the check's lints, the files git neither tracks nor ignores ([Files git doesn't track](#files-git-doesnt-track)) |
| `pre_push.rb` (`.githooks/pre-push`) | what git's pre-push hook does: runs `bin/check` on the commits a push sends, since the commit of the remote branch they go onto, and refuses the push when it fails |
| `check_steps.rb`, `chosen_tests.rb` | the steps of that check, each a command: the lint of each changed file, Steep and the RBS checks when typed code changes, REUSE, and Alibi; and each unit test file the change calls for, but the slow ones ([What each lint reads](#what-each-lint-reads), [Which unit tests the check runs](#which-unit-tests-the-check-runs)) |
| `.config/alibi/*.kdl` (`rake lint:alibi`) | the ways to switch a check off that Fledge bans, one alibi file for each, run by [Alibi](https://github.com/setdef/Alibi), which mise installs at the release `mise.toml` pins; a match that is truly needed has an alibi in its file, with its reason |
| `released_notes.rb` | the check that a push changes no released version's notes in `CHANGELOG.md`. A section put back as the commit that dated it wrote it passes, which `fast_check.rb` finds in git's history, so that a wrong edit that reached `trunk` can be undone |
| `conflict_markers.rb` (`rake lint:conflicts`, `.config/cutter.yml`) | the check that no merge conflict's markers are left in a file ([Conflict markers](#conflict-markers)) |
| `generated_file.rb` | how a file says that a program in `tasks/` writes it, and how an edit made in the file shows ([Files that a program writes](#files-that-a-program-writes)) |
| `lint_files.rb`, `ruby_header.rb`, `rbs_parity.rb` | the lint tasks: which files each linter reads, the Ruby header's form, and that every public method has an RBS signature |
| `parallel_runs.rb` | runs a CI leg's tests, or its builds of apps, in one process per CPU, the test files split by their seconds on trunk (`test/durations.yml`, which `test_durations.rb` writes from trunk's logs, or from a computer's own run of the unit tests with `--platform`), and the tests that need the desktop to themselves one at a time after the rest; runs the check's steps at once within its time limit; and prints each process's output whole when it ends |
| `process_tree.rb` | starts a command in a process group of its own, and ends it and everything it started when the run that started it is stopped |
| `test_tiers.rb` | splits the tests into the unit tier and `test/integration`, and refuses a unit test that reads a runtime a build left |
| `fixture_gems.rb` (`rake test:fixture_gems`) | the gems written for the tests, in `test/fixtures/gems`, which fixtures keep as `.gem` files in their `vendor/cache` and lock from a host no name server answers for (`gems.fledge.invalid`), or, for `real_gems`, in a `mirror` folder that `.github/scripts/gem-mirror.rb` serves behind a login, so that its build has to ask a gem server; the task builds them again from their sources and writes their SHA-256s into the fixtures' lockfiles, and `test/fixture_gems_test.rb` fails when a kept file no longer holds its source |
| `.github/workflows/pym.yml` | runs pym over `lib/` with the unit tier once a week, for a person to read ([Running pym](#running-pym)) |
| `adr_digest.rb` (`rake adr:digest`) | prints each ADR's title, problem, drivers, and chosen option |
| `windows_dlls.rb` | writes `lib/fledge/linkage/windows.yml`, the DLLs every Windows has, from a pinned list |

### Setting up

`mise run setup` installs the tools `mise.toml` pins that are missing, as `mise run` does before any task, and then runs `bundle install`. It does nothing else:

- **No lock around the installs.** Two setups at once had no recorded failure that the lock prevented.
- **No documentation.** Nothing in setup or the check reads it, and `rake rdoc` builds it.
- **No gems in the workspace.** A workflow that wants them elsewhere sets `BUNDLE_PATH` itself (`ci.yml`, `fast.yml`). Runs that shared one Ruby on one computer raced to install the Bundler a lockfile locks into that Ruby; no fixture's lockfile locks a Bundler, so a build of one uses the Ruby's and none installs one, and a `BUNDLE_PATH` setting prevents any other such race.
- **No `.gem` file of a locked Bundler.** A build of a fixture ships no Bundler, so it needs none ([Traps](#traps)).

`bin/check` runs that setup with `BUNDLE_FROZEN=true`, as CI's installs run, so a `Gemfile.lock` that Bundler would write another way fails the check before a push. A `bundle install` that isn't frozen rewrites such a file and passes, and the checks after it read the rewritten file, not the committed one. After a change to the `Gemfile` or `fledge.gemspec`, run `bin/setup`, which isn't frozen, and commit `Gemfile.lock`.

Rejected: a step of the check that runs `bundle install` frozen, or compares the file with what `bundle lock --print` writes. Both would run after setup had rewritten it.

### Tool downloads

The settings for a server that fails are under `[settings]` in `mise.toml`, with their reasons. They are in that file because every mise that installs from it reads them: a contributor's, a workflow's, and the ones `.github/scripts/alpine-checks.sh` and `glibc-app.sh` start in a container.

mise installs usage from a signed [packslip](https://mise.jdx.dev/dev-tools/packslip-resources.html), and fetches its completion scripts and CLI spec with it. No job reads them, and mise has no setting that leaves them out. One that it can't fetch is a warning, not a failed install.

Rejected:

- **`MISE_HTTP_RETRIES` in each workflow.** Every workflow and container script would repeat it, and a contributor's mise would keep three retries.
- **A cache of the installed tools.** It holds only what an earlier run downloaded, so a moved pin downloads as before.
- **A longer `http_timeout`.** Each try would wait longer on a connection that sends nothing, where the next try opens another.
- **mise's aqua backend for usage,** which fetches the archive alone. It checks the archive against the digest GitHub reports for it, where the packslip is signed by usage's release workflow.

### Which unit tests the check runs

The check ends in under a minute, setup included, so it runs only the unit tests that the change calls for (`chosen_tests.rb`): the unit test files changed, then the ones named for a changed file, then those that list the repository's files, then those that require a changed file, or mention its path or that of a Ruby file that requires it, and for a file of `lib/` those that name its constant.

The tests load all of `lib/` with `require "fledge"`, so a test seldom requires a file of `lib/` or mentions its path. Each file there is named for what it declares, so the check looks in the tests for that name, whatever its capitals (`mac_signing.rb`, `MacSigning`), with the module around it (`config/windows.rb`, `Config::Windows`), since `Windows` alone is in any test that says Windows. Where no test names it, as with a class that only one other uses, the check follows the files of `lib/` that use the name, until a test names one of theirs.

A test that lists files holds a rule about a set of them, such as that no two test files define one class, or that each workflow installs its tools one way. A new file, a file gone, and an edit can each break such a rule, and nothing in a change need name the test that holds it (issues 613 and 627). So every change runs each unit test file whose text both lists files (`Dir`, `Find`, `git ls-files`, or `LintFiles` and `TestTiers`, which list them for the lints and the test tasks) and names the repository (`ROOT`, `__dir__`, or the templates' folder). Each test starts in an empty folder, so it has no relative path to the repository. The words are looked for anywhere in the file, so the rule also takes a test that lists only a temporary folder and reads one file of the repository, at the cost of a test it didn't need.

Rejected:

- **Running them only when a file is added or removed, or a test file changes,** as the check did: an edit to a workflow passed the check and broke a test that reads every workflow.
- **Running those whose text names the changed file's folder or extension:** it guesses at each test's set, and a test that gives its set through a constant or a call would be missed with nothing to show it.
- **A list of each test's sets, kept by hand.** It would miss a set as soon as a test read a new one.
- **A record of which tests run each file of `lib/`,** measured by running them. It finds more tests than names do, and someone or something has to measure it again as the tests change, and keep it in the repository.

On 2026-12-26, `bin/check` took 15 seconds on x86_64 Linux with 24 threads for a change to one line of `lib/fledge.rb`, and 19 for one to `test/test_helper.rb`, and finished every test it chose. On x64 Windows 11 with 32 threads, the change to `test/test_helper.rb` took 52 seconds, and the time ran out with 10 test files unfinished.

For a file outside `lib/`, the rule of mentions follows `require_relative` and reads each test's text, so it misses a test that reaches the file another way: one that builds the path from parts, as `File.join` does, or one that reads a page or a data file through a program that knows where it is. The rule of constants misses a test that runs a file's code through another class. CI runs every test after the push.

A file whose seconds on any system, as `test/durations.yml` records them, are over `ChosenTests::SLOW` is left to CI, and the check names it. The same files are left out on every system, so a push meets the same check everywhere. A slow file stays a unit test, so pym verifies with it ([Running pym](#running-pym)). A change to a file such as `test/test_helper.rb` calls for every fast file, and on x64 Windows the time can run out before they all end. `tasks/test_durations.rb` writes the record from the logs of trunk's runs.

The check starts the lints first and then each test file, each in a process of its own, as many at once as the computer has processors. The lints ran one after another until a change to a file of `lib/` on x64 Windows left Steep, the RBS checks, and RDoc's coverage waiting behind 24 seconds of other lints when the time ran out.

Rejected:

- **Moving the slow files to `test/integration`, or splitting them, for the check's sake:** pym verifies `lib/` with the unit tests alone, so it would list what only they test as missed.
- **Letting the limit cut the slow files:** it would name the same files at most pushes from Windows.
- **Every unit test in several processes:** 34 to 69 seconds of tests alone on a Windows computer that does nothing else, and more on one that does (issue 423).
- **Reusing each file's pass on the systems that fork,** as the check did: it gives two kinds of check, and leaves Windows with every test.

### How long the check takes

The check ends within 60 seconds of `bin/check`'s start, however busy the computer is (`CheckTime`). When the time runs out, it stops what still runs, names what it didn't finish, and passes when nothing had failed, since CI runs everything after the push.

The time covers setup, reading git, choosing tests, and the steps, with the last 10 seconds kept for stopping. Setup that finds everything installed counts, and is ended with the rest. When `mise ls --missing` lists a tool or `bundle check` misses a gem, the check says so and counts from when setup ends: an install takes as long as the network does, and a check that ended during one would check nothing.

A setup or a reading of git that takes the whole time leaves every lint and test to CI.

Rejected:

- **A limit that fails the push:** a busy computer would then refuse a good one.
- **A limit on the steps alone:** what comes before them takes longer the busier the computer is.

### What each lint reads

A lint reads the changed files alone wherever a change to one file can't change what it finds in another, and everything wherever it can.

- **Steep** takes every type from `sig/`, so a file of `lib/` can break its own types alone. A change to `sig/` or the `Steepfile` checks every file, since checking the changed files misses a signature that is wrong for a caller elsewhere.
- **RBS parity** compares all of `lib/` with `sig/` for any change to either, and RBS validates the signatures only when they change.
- **REUSE** reads each changed file with `reuse lint-file`. A change to `REUSE.toml` or `LICENSES/`, or one that deletes or moves a file, runs `reuse lint`, since it can leave a license unused. An edit that removes a license's last user passes, and CI finds it.
- **RuboCop** is given every changed file and picks the Ruby among them (`--only-recognized-file-types`). Listing the files it inspects first, to give it only those, takes seconds on a busy computer.
- **RDoc's coverage and Alibi** read everything. A module reopened in several files is documented in one of them, and Alibi takes its files from its configuration.

Windows limits a command to 32,767 characters, so a list of files that would make one longer than 8,000 also has a tool read everything.

Rejected: Steep's daemon, which keeps a process running after the check, and leaving types to CI.

### Conflict markers

`git diff --check` finds the lines that Git writes around the two sides of a conflict, and the check before a push refuses a push that adds one, in any file that Git takes for text. A line of exactly seven `=`, as under a Markdown heading, counts as one. A file that has to hold such a line, such as a fixture, gets a `conflict-marker-size` other than 7 in `.gitattributes`. Git also uses that attribute for the length of the markers it writes in the file.

Cutter dates `CHANGELOG.md` before the run's first check, and nobody edits a dated section. So Cutter runs the same program on the changelog as its [`record-command`](https://github.com/setdef/Cutter/blob/ec38976c760b32d377d7d2c183455b301c24d24a/docs/reference/settings.md#record-command), and when that fails, it doesn't commit a release, and files an issue.

Rejected:

- **A pattern of Fledge's own for the lines.** It would need a list of the files that may have them, where Git has an attribute.
- **Failing on whatever `git diff --check` reports.** It also reports whitespace, such as the two spaces that break a line in Markdown.
- **Leaving the changelog to the check before a push.** A push without the hook, or one whose check ran out of time, would still have its section dated.

### Files that a program writes

A program in `tasks/` that writes a whole file of the repository puts its path in the file's first lines (`Generated by tasks/windows_dlls.rb`), and the SHA-256 of the lines above in the last one (`GeneratedFile.seal`). `test/generated_files_test.rb` finds the files by the first and holds them to the second. It lists the repository's files, so the check runs it for every change, and its failure says which program to change. When you write such a program, have it do both, and add its file to the test's list.

`docs/reference/licensing.md` has no SHA-256, because Cutter writes each release's version into it. The test writes the page again from the repository and compares. That also finds a page left behind by a change to its program or to `runtime/licenses.yml`.

Files that people edit too are left out: `test/durations.yml`, from which whoever deletes a test file takes its seconds, the pins that the watch moves, and the SHA-256s that Gradle checks (`verification-metadata.xml`).

Rejected:

- **Running each program and comparing.** Only the licensing page's reads nothing but the repository. The others need every platform's runtime, a file of delvewheel's, or GitHub's answer.
- **Refusing a change to the file unless its program changed too.** A program writes another file when only what it reads has changed, as each new runtime changes `runtime/audited.yml`.
- **A list of the files and their programs in the check.** Somebody who opens the file wouldn't see it.
- **A line in the check's output that fails nothing.** The push goes on, so nobody learns of the edit before it.
- **Running slow test files when the change is to what they test.** `test/licensing_page_test.rb` takes over 6 seconds on one system, and the one test of it that was needed takes a fraction of a second.

### Files git doesn't track

The check leaves out what git neither tracks nor ignores, and lists it, by folder where git tracks nothing in one. A folder of build output can hold thousands of such files, and choosing tests for each takes the time the tests need. Listing them means that a new file nobody has added is noticed, and the hook refuses a push while there is one.

Leaving them out of the changed files isn't enough, because a tool that reads the whole tree finds them there. RuboCop, shellcheck, RDoc, and Steep are given the files git tracks (`lint_files.rb`), and so are RBS parity and validation. REUSE and Alibi can't be given one, but each asks git what to ignore, so the check starts them with `core.excludesFile` set, through `GIT_CONFIG_COUNT`, to a file that lists these files after what the person's own excludes file does.

The tests don't get that variable: a test makes repositories of its own, where the patterns would apply too. The runtime proof (`bin/check --runtime`) reads untracked files, since it builds what is in the working tree.

Rejected:

- **Writing the patterns to `.git/info/exclude`:** a check that was killed would leave the clone ignoring the files.
- **A copy of the tracked files to check:** it costs time on every push, for files most checkouts don't hold.

### How a step runs

Each step is a command of its own and not a rake task run in the check's process, so that its output goes to a file and is printed whole when it ends, never among another's, and so that stopping the check can end it. A step that fails leaves the rest to run, and the check names the failed steps last. A test file prints its output only when it fails.

A unit test file runs with `--verbose`, as CI runs the unit tier, since a helper named `time` replaces `Minitest::Test#time`, which only the verbose report prints. A file also fails when Minitest's summary is missing from its output, since a test that calls `exit` ends the run with status 0 and the rest of CI's tests unrun. CI runs many files in each process, so a test that breaks only beside another file's passes the check. Rejected: the chosen files in one process, which is no faster on Windows beside other runs.

- **A stopped check ends what it started.** Each step starts in a process group of its own. A terminal sends Ctrl-C only to its foreground group, so the check's process ends the groups itself, with TERM and then, five seconds later, KILL; on Windows a group takes no signal, and one `taskkill /T /F` ends every tree, since 32 of them one after another took 28 seconds. A process that leaves its group, and SIGKILL of the check itself, leave what they started running.

### The check before every push

`.githooks/pre-push` is one line of `sh` that starts `tasks/pre_push.rb` with the Ruby `mise.toml` pins, through `mise x`, as `bin/check` is started. A clone turns it on with `git config core.hooksPath .githooks`. The hook has nothing to install beyond what `bin/check` already needs, and its logic is Ruby, so `test/pre_push_test.rb` runs it in a repository of its own on every system, and the one line of `sh` is the only part no test starts. Git for Windows runs a hook with its own `sh`.

- **The base is the commit the remote ref has now.** Git gives the hook that commit for each ref pushed, so a push after a rebase onto a `trunk` that moved is checked against the new `trunk`. `@{upstream}` and `origin/trunk`, which `bin/check` defaults to, name the old one until a fetch. For a ref the remote lacks, and for a commit this clone hasn't fetched, the hook leaves the base to `bin/check`'s default. Refs that go onto one commit are checked once.
- **A push of only tags and deletions has no commits to check.** The hook lets it go before it runs git or the check.
- **The check runs on the checkout, so the hook refuses a push the checkout doesn't match.** `bin/check` reads HEAD and the working tree. A pushed commit other than HEAD, or any change or untracked file the commits lack, would give a result about something else, and a result that passes for the wrong tree is worse than a refusal that names the cause.
- **The check starts without the repository variables git gives a hook.** Git sets `GIT_DIR` in a hook's environment, and every test that runs git in a repository of its own then fails with "must be run in a work tree". The hook unsets each variable `git rev-parse --local-env-vars` lists.
- **A failing check refuses the push.** `bin/check` prints which steps failed; the hook adds one line.

On 2026-12-22, a push through the hook took this long, after a warm setup, on computers that ran other work too:

| Computer | A change to `tasks/` and its tests (12 test files) | A change to `test/test_helper.rb` (185) | A change to `lib/fledge/platform.rb` (40) |
| - | - | - | - |
| x86_64 Linux under WSL2 | 4 s | 11 s | 15 s |
| x64 Windows 11, 32 threads | 21 s | 36 s | 34 s |

Rejected:

- **The logic in `sh`:** `test/pre_push_test.rb` would have no way to run it on Windows, and the base, the tags, and the refusals are the part a mistake costs a push for.
- **A worktree of the pushed commit, so that any ref can be pushed:** the check would need that worktree's own setup on every push of a ref that isn't checked out. Checking it out costs a push of a branch one command.
- **Always comparing with `origin/trunk`:** it is as old as the last fetch, which is the case the hook is for.
- **`bin/setup` turning the hook on:** `core.hooksPath` replaces `.git/hooks` for the clone, which a contributor may use for hooks of their own, and setup would change it unasked.

### What the check leaves to CI

The check runs no slow unit test file and no integration test (`test/integration`). CI runs both after the push, and a contributor runs by name the files a change calls for, as `mise x -- bundle exec rake test:integration TEST=test/integration/a_test.rb`. A change that only an integration test would catch passes the check and fails CI.

The tier is too slow for a check of about a minute where a phone's runtimes are built. On 2026-12-19, on an arm64 Mac shared with other runs, with the phones' runtimes, the integration lane of `bin/check` took 542 to 747 seconds for 6 files (#435), mostly in the tests that build an iOS app and run it in the Simulator, whose new device took 114 to 357 seconds to boot for the first time.

Rejected:

- **Running the integration tests whose inputs changed,** as the check did, with a record of each file's pass and the code it ran: its lane took the 542 to 747 seconds above, and the choosing, the recording, and the runtimes taken only when they matched the checkout's files were code that only that lane used.
- **Running integration tests until a time budget ends:** the same push would pass or fail by how busy the computer is.
- **Running them on Linux alone:** a push from a Mac and the same push from Linux would pass different checks, and the code that chooses and reuses passes would stay.


### Running pym

[pym](https://github.com/setdef/PokaYokeMutation) changes the code of `lib/` one change at a time, runs the unit tests on each change, and lists each change they miss. `.github/workflows/pym.yml` runs it over every file of `lib/` once a week, and the results are the log of each job. They're there to be read: nothing is recorded or compared with an earlier run, and what pym finds fails nothing.

- **The files are dealt out among a matrix of jobs.** All of `lib/` took about 43,000 CPU-seconds on x86_64 Linux on 2026-12-16, with pym 0.1.6, more than one job on GitHub's runners may take. Two jobs run at a time, which leaves the rest of the Free plan's 20 concurrent jobs to the runs of every setdef repository.
- **The job installs pym.** A release of pym is a gem for each platform that no RubyGems server holds, so the job downloads the one `.config/ci-pins.yml` pins, checked against its SHA-256, and installs it with `gem install`.
- **The unit tier alone.** pym's default patterns take every `*_test.rb` under `test/`, the integration tier's and the fixtures' with them.
- **A test that skips catches nothing,** even when its assertions ran before its `skip`, so the job installs every tool `mise.toml` pins, and a check that needs an optional tool is a test of its own, apart from the tests that say what the code does.
- **A test that fails at random counts as catching a change,** and so does a change that runs past pym's time limit, which a busy runner can bring about. Read a short list of misses with that in mind.
- **Each test starts in a scratch folder.** pym runs the tests with the checkout as the working directory, and a change to `lib/` can drop where the code was told to write: one that dropped tar's `-C` in `Archive.unpack` extracted an app's folder into the checkout ([issue 492](https://github.com/setdef/Fledge/issues/492)). `ScratchWorkingDirectory` in `test/test_helper.rb` enters an empty folder before each test and deletes it afterward. A test that reads the checkout by a relative path enters it first, as `test/test_task_test.rb` does.
- **A test can't start `bundle` from the environment pym gives it.** pym sets up Fledge's bundle in the process that forks the tests, with the Bundler in the Ruby's standard library, and Bundler then sets `RUBYOPT` and `BUNDLER_VERSION` for every process the tests start. When the Ruby has that version of Bundler both as a default gem and as an installed gem, a `bundle` started from there loads both copies and fails with "superclass mismatch for class Command" ([issue 523](https://github.com/setdef/Fledge/issues/523)). `test/parity_test.rb` reads the command its rake task would run and starts no `bundle`.

Rejected:

- **pym on each push, with a record in the repository of what the tests miss.** A run over the files a push reaches takes up to an hour, a change in timing or in a computer's tools fails a push that breaks nothing, and keeping the record true takes a run over all of `lib/`, a task to write it, and code that chooses, settles, and compares.
- **pym's `--andon`,** which fails a run over a miss rate. Nobody is asked to act on what pym finds.
- **Grouping the files by their lines or by measured time,** so that the jobs end together. It takes a job to plan and code to group, for a run nobody waits for.
- **A workflow that starts the run when GitHub's schedule doesn't.** GitHub starts scheduled runs late or not at all ([issue 490](https://github.com/setdef/Fledge/issues/490)). A week without a run loses that week's reading and nothing else, and `workflow_dispatch` starts one.
- **Line and branch coverage** (Ruby's `Coverage`, SimpleCov). It finds the code no test runs, and not the code whose tests pass whatever it does.

## Planning a run of CI

A run of `ci.yml` plans every leg in one job on Linux, then runs one job (a leg) on each of five kinds of runner, one matrix. [ADR 115](../adr/115.md) says why a run holds so few runners, and who decides what CI may use: read it before you add a job, a runner, or a check. A leg with nothing to do runs on Linux instead of on its own kind of runner, since all it does is hand on the runtimes earlier runs built. GitHub chooses a job's runner before the job's steps run, so the planning is a separate job.

| File | Role |
| - | - |
| `ci_plan.rb` | what a leg checks: on every push, the gate and the most used platforms' tests; on a releasing run, or one that moves the Ruby Fledge releases with, the rest; the apps whose files changed, of those a step builds; Fledge built as an app, on a releasing run's working legs and on every leg of a run that publishes a release; and nothing whose files are as they were in a run where it passed, naming that run; and which legs have nothing to do |
| `plan_base.rb` | the two commits the plan compares a run's with: the one whose changes since the run checks, and the last release |
| `judging_run.rb` | whether the run is one by which Cutter's build cop judges a commit, in which every leg does every check ([Runs by which the build cop judges a commit](#runs-by-which-the-build-cop-judges-a-commit)) |
| `covering_run.rb` | whether another run covers this one's checks, in which case this one cancels itself ([Runs that another run covers](#runs-that-another-run-covers)) |
| `red_branch.rb` | whether a branch is red, as Cutter judges it |
| `proving_branches.rb` | the branches whose green runs and passes a run goes by ([Runs on a release branch](#runs-on-a-release-branch)) |
| `unreleased_entries.rb` | the changelog's entries that are new since a commit, and which of them are breaking |
| `step_inputs.rb` | the files each check reads, listed by hand, and their digest at a commit, from git's object IDs, with the check's steps in `ci.yml` |
| `sealed_app.rb` | has this computer's rcodesign seal a Mac app, and on a Mac verifies and opens what each system sealed ([Sealed Mac apps](#sealed-mac-apps)) |
| `setup_program.rb` | has this computer's makensis write setup programs, and on x64 Windows compares each system's with NSIS's own ([Setup programs](#setup-programs)) |
| `cross_gems.rb` | compiles an app's C and C++ gems for another system, and runs the app on that system ([Gems compiled for another system](#gems-compiled-for-another-system)) |
| `passed_steps.rb` | finds the earlier run in which a check passed on the same files, by the artifact each pass uploads, and waits for an artifact another leg of the run uploads |
| `suspects.rb`, `suspects/*.rb` | for each check a run does, the commits that could have broken it, which the plan job writes in the run's summary, and a failed job of `fast.yml` in its own ([Which commits could have broken a check](#which-commits-could-have-broken-a-check)) |

musl Linux has no leg. Each glibc Linux leg builds the two runtimes of the musl Linux platform of its processor (`musl` in the leg's matrix entry) in Alpine after its own, and runs their tests and parity check in the pinned Alpine image (`.github/scripts/alpine-checks.sh`, which `.github/scripts/run-alpine-checks.sh` starts in a container; [Running the images](runtimes.md#running-the-images)), when the plan's `unit-` and `integration-` outputs for that platform say so: on a releasing run and one that moves Ruby, as for aarch64 Linux's and ARM64 Windows's. The same container runs ruby/spec in an app built on the platform's default runtime when the plan's `ruby-spec` output says so, as the glibc legs do, whether or not the tests are due. The x86_64 Linux leg audits both platforms' runtimes, as it audits every other platform's. Inside the container, mise's musl build, pinned in `.config/ci-pins.yml`, installs `usage` from `mise.toml`, since Alpine packages none, and the glibc mise of the runner doesn't run there.

Each platform's unit tests and its integration tests are two checks, each with a list of files. Any commit to `lib/` calls for both. A commit that repairs a test calls for its tier alone, so when a unit test expected the wrong words, the next release doesn't wait for the integration tests again, which are most of the 15 to 23 minutes that both tiers take on macOS and Windows. The unit tests go first in each leg, since they end within a minute or two.

Options that lost:

- **One check for each test file,** which would run only the files a commit calls for. A leg would record hundreds of passes, and each file would need a list of what it reads.
- **A sixth leg, on `ubuntu-24.04` with Alpine as its container.** It takes a second runner of a kind the run already holds, for steps the x86_64 Linux leg can run after its own ([ADR 115](../adr/115.md) allows one runner of each kind).
- **The tests on every push.** They add the Alpine tests' minutes to the leg every gate waits for, to check what a releasing run checks before any release.
- **Alpine's packaged mise.** Alpine 3.24's is older than the `min_version` that `mise.toml` sets, and can't read its `depends`.

### What a run is compared with

A push's event holds the commit before it, and comparing with that commit loses changes. GitHub keeps one run of `trunk` going and one waiting, and a newer push replaces the one that waits, so a commit in between may have no run. A red run ends before it has done all it planned. The plan therefore asks two questions of two commits:

- **What changed?** The apps, the move of Ruby, and the run of ruby/spec are planned from what changed since the commit of `trunk`'s newest green run that comes before this one. Each green run was compared with the green run before it, so together they leave no commit out, and no list of what is still to check has to be kept. After a red run the next run plans the same work again, until one passes.
- **Is something waiting to be released?** A run does a release's checks while the changelog lists an entry that the last release lacks, whichever push added it. Cutter releases only the commit that the run's prepare job made, and makes none while `trunk` is red or an earlier version isn't out. If a run in between checked less, it could turn `trunk` green with the fault still there, and the next release would fail on it. An entry counts under the dated heading of a version above the last release's too, since Cutter dates what a run releases before the run checks it. The test suites and the phone tests reuse a pass on the same files. A breaking release's build of `hello` has no pass to reuse, and runs each time.

A pull request's run answers both from the commit it merges into, since it releases nothing. The run of the tag `v1.0.0`, and `trunk`'s run of a commit whose subject starts `chore: release ` and a number, answer both from the last release, so that the commit a person is about to tag has passed everything the tag's run checks before the tag exists. The subject of a commit that Cutter makes for a release has a `v` before the number. No tag's run comes after that one, so it is compared as a push is. With no green run to compare with, the plan takes the last release, which calls for more. When GitHub's answer can't be read, or origin doesn't give the commit, the plan fails and says why, since a plan made from anything nearer would check less with nobody told. The plan job's summary gives both commits and the apps planned.

Rejected: comparing with the last run that started, which loses what a red run never reached; comparing everything with the last release, which would build each app changed since then in every run; and a recorded pass for each app, which needs a list of each app's files kept by hand, and can't answer for an entry in the changelog.

### Runs by which the build cop judges a commit

[Cutter's build cop](#keeping-trunk-green) tries a commit by starting a run on a `bisect/` branch, and takes a job that passed there for one that did its work. A plan made as for a push would leave checks out: the ones that wait for a releasing run, and the ones that passed before on the same files. A commit that breaks such a check would look good, and the cop could revert a good commit in its place. The same goes for the run that the cop starts on `trunk` once it has taken a commit back there. So in a run on a `bisect/` branch, or one that `workflow_dispatch` starts on a red branch, every leg does every check it has, whatever passed before. A run does the same when GitHub's answer doesn't show whether the branch is red.

Cutter starts other runs with `workflow_dispatch`, such as the one that releases what waited for a version to come out. On a green branch, those are planned as a push's are.

A run on a `bisect/` branch is planned with the code of the commit it tries. So a repair of the plan changes nothing about the runs that try commits before it.

Options that lost:

- **Repeating only what the failed run did.** It needs a record of each run's plan and of the code that made it, and code that finds and reads the right one, to save minutes in runs that are rare.
- **Every check in every run that isn't a push's,** as Cutter's guide has it. The runs that release what waited would hold a runner of each kind for every check too.

### Runs that another run covers

When Cutter has published a version, its release job starts a run with `workflow_dispatch` for what waited ([What a run does](https://github.com/setdef/Cutter/blob/ec38976c760b32d377d7d2c183455b301c24d24a/docs/reference/release.md#what-a-run-does)). A push's run of the same commits can be waiting in `trunk`'s concurrency group then, and it starts when the run that published ends. Cutter makes one version at a time, so the run whose `prepare` job comes first makes the next version and releases it. The other's makes none, yet it would do every check of a release. So would the run of a push that comes while that version is being checked, since `trunk`'s group is free again.

So a run whose `prepare` job made no version looks for a run that covers it (`covering_run.rb`), and cancels itself before it plans:

| The run's commit | What covers it |
| - | - |
| is in the version being checked | the run that made the version |
| comes after the version, and lists something new in the changelog | the run that Cutter starts once the version is out |
| comes after the version, and lists nothing new | no run, so it does its checks: Cutter starts none for a commit that it wouldn't release |

If the version doesn't come out, the build cop takes it back and starts a run on the branch, which has the canceled run's commits too. A run does its checks all the same when:

- **the branch is red,** since its commit may be the repair, or the build cop may have started it to judge a commit;
- **the run that made the version has failed once,** for the same reason, so a release that took a second attempt can still cost a second run's checks;
- **a person is about to tag its commit,** since [that commit's run has to pass](#100) before the tag exists;
- **somebody runs it again,** which is how to have the checks of a canceled run done;
- **GitHub doesn't answer, or doesn't cancel it.**

The run has to end as canceled. The plan compares later runs with the newest green one, and Cutter takes a green run for proof that the branch passes, so a run that passed with its checks left out would hide what it never checked. Both pass over a canceled run, as they do over one that a newer push replaced.

Options that lost:

- **One concurrency group for all of a branch's runs.** A push's run would replace one that the build cop started and that waits. The run for what waited would start only when the run that published has ended, about 2 minutes after the release, and after a release that took a second attempt, it would wait for a push's whole run.
- **Having the run that Cutter started cancel the push's.** The next push's run would then start at once, beside it, and do every check of what Cutter releases a run later.
- **A job that waits for the other run and passes or fails as it does.** It holds a runner for as long as that run takes.
- **A change to Cutter, so that it starts no run while a push's waits.** That release would start about 2 minutes later too, and a push during a run that Cutter started would still have a run beside it.

### Runs on a release branch

From 1.0.0 on, once a release from `trunk` is out, Cutter cherry-picks the fixes in it onto a branch for each older version that still gets them, such as `release/1.1`, and starts one run of `ci.yml` there ([Backports](https://github.com/setdef/Cutter/blob/ec38976c760b32d377d7d2c183455b301c24d24a/docs/reference/backports.md)). [The security policy](../../../SECURITY.md#which-versions-get-fixes) says which versions those are. Cutter leaves a commit on `trunk` that lists anything but a fix in the changelog, so commit a fix by itself.

The run is planned, checked, and released as `trunk`'s are, with these differences:

- **It is compared with the branch's newest green run.** The branch's first run has none, and is compared with `trunk`'s newest green run of a commit in the branch's history, or else with the last release there. A release branch begins at a release's commit, so `trunk`'s runs have checked all that came before it.
- **It reuses `trunk`'s passes and the branch's,** each on the same files. `trunk`'s runs, and those of other release branches, don't reuse the branch's.
- **It builds the documentation site from its own pages alone,** as every run of an older version's commit does, the build cop's on `bisect/` branches among them. A commit is an older version's when a release has a later minor version than any that the commit's `CHANGELOG.md` has a heading for. Cutter, too, keeps release branches only for minor versions below the newest. GitHub Pages has the site as `trunk`'s settings build it. The settings of an older version can turn a link of a later release into one that leads nowhere. The build cop would then take a fix back, or find that the commit before it fails too and revert nothing.
- **It leaves `trunk`'s caches as they are.** Only `trunk`'s runs save the downloads, Gradle's dependencies, and SDL3, since GitHub doesn't give a branch's caches to another branch. Only they delete stale caches, since an older version doesn't know the ones that later versions save.

What a fix costs, as runs that do a release's checks took on `trunk` on December 27 and 28, 2026 (three runs, of 289 to 360 runner-minutes, 93 to 128 of them on macOS):

| The fix goes to | Runs | Runner-minutes | On macOS | Runners held at once |
| - | - | - | - | - |
| `trunk` alone | 1 | 289 to 360 | 93 to 128 | 5, 1 of them a Mac |
| `trunk` and one older version | 2 | 580 to 720 | 190 to 260 | 10, 2 of them Macs |
| `trunk` and two older versions | 3 | 870 to 1,080 | 280 to 380 | 15 of the 20, 3 of the 5 Macs |

A release from `trunk` with several fixes takes one run for each older version, as a release with one does. Few of its checks can reuse a pass, since each version has its number in `lib/`, which the tests read. Its runtimes can, until 90 days after `trunk` built them, when GitHub deletes them, and the next run builds them all. Cutter starts the runs for the older versions together, and a run of `trunk` can go on beside them. A security fix can go to two older versions, and any other fix goes to one.

Two things don't reach an older version by themselves:

- **A repair of CI.** The run has the workflows and `tasks/` of its branch. Once GitHub retires a runner image that they name, or a server drops a download that they pin, every run there fails until a person cherry-picks the repair onto the branch, with `git cherry-pick -x`.
- **A move of a pin.** The pin watch moves `trunk`'s pins alone, and lists each move under Changed, so Cutter doesn't take it for a fix. An app built with an older version gets a newer Ruby when its project [chooses one](../../reference/fledge-kdl.md#ruby).

`installed.yml` checks the newest release by itself. For a release of an older version, a person starts it with the tag.

Options that lost:

- **Reusing no pass of `trunk`'s.** Each older version's run would build every runtime again, from files that `trunk`'s run built and tested.
- **Reusing a release branch's passes on `trunk`.** The files seldom match, since the versions differ, and `trunk`'s runs would rest on runs of older workflows.
- **Finding the last release by the branch's name.** The build cop tries a release branch's commits on `bisect/` branches, whose names don't give the version. `CHANGELOG.md` at the commit does.
- **No build of the site on a release branch.** A broken link in a fix's changelog entry would first show when the site is published, after the release.

### Which commits could have broken a check

A red run checked every commit since the last green one, and its page names only the newest. So the plan job's summary lists, for each check the run does, the commits since that check last passed that touch a file it reads. The check's last pass can be in a red run, which another check failed, and is found by the artifact that each pass uploads. The files are the ones in the check's list in `step_inputs.rb`. The gate, the Fledge app, the apps, and ruby/spec leave no such artifact, so every commit since the last green run is listed for them.

A job of `fast.yml` does one check, so it needs no list before it fails: a step that its failure starts asks GitHub in which earlier run the job passed, and lists every commit since, because the lints and the unit tests read nearly every file.

Options that lost:

- **A job after the checks, for a red run alone.** It would hold a runner, and say nothing until every leg had ended.
- **A step in each leg that a failure starts.** Each leg would fetch the history and ask GitHub for the runs again.
- **Bisecting, to name the one commit.** It takes a run for each half, while a list narrowed by files is often a few commits long.
- **The commits since the last green run, the same for every check.** After hours without a green run, that is every commit of those hours, for a check that passed 20 minutes ago as well.

A list can leave the commit at fault out when a check reads a file its list in `step_inputs.rb` lacks, or when a runtime it was given changed. The second has a list under the runtime's name.

A person who opens a red run sees the system in the job's name, and the check in the step's. Where one step runs several checks, as in Alpine or on an Android emulator, `.github/scripts/named-check.sh` runs each, and names the one that failed in an annotation on the run's page. The gate is one check, and its annotation names the rake task that failed.

### Fledge as an app

Each leg builds Fledge as a Fledge app on each of its platforms' default runtimes (`tasks/fledge_app.rb`), and has that app build `hello` with no Ruby in reach (`test/integration/fledge_app_test.rb`), when the plan's `fledge-app` output says so: on every leg in a run that publishes a release, and on a leg that does something else in any other releasing run, so that a fault shows before a release, on runners the run starts for its checks anyway. The app holds `lib/fledge/version.rb` and `Gemfile.lock`, which Cutter writes in the commit that the run checks, so each release takes one runner of each kind for it. Each app's archive and gems become the artifact `fledge-app-PLATFORM`, which the release-files job gathers when the plan's `release` output says so.

A test of this app says something of Fledge only if no server's answer can change its result ([issue 614](https://github.com/setdef/Fledge/issues/614): GitHub refused one clone of Ferro, and every test that builds the app failed). A job gets each thing the build would download in a step that names it, where Bundler and cargo try a failed request again, and the build then takes all of it from the computer (`tasks/app_downloads.rb`):

- **Gem files:** `bundle install` leaves each in RubyGems' cache, where `fledge build` looks before it asks a server. The test gives the build a proxy that nothing listens on, so a gem that isn't there fails it.
- **Git gems:** `bundle install` has cloned each repository. The build's git reads a copy of the locked revisions from that clone wherever it would ask the repository's URL (`url.<base>.insteadOf`), and may use no transport but a local file.
- **Crates:** an installed bundle from CI's cache has compiled nothing on the runner, and `cargo metadata`, which the notices come from, reads the crates of every system, more than a compile downloads. So every leg and container that builds the app runs `cargo fetch` first, and the build's cargo is offline.

The copy of the revisions is a repository of its own because Bundler's clone is shallow and keeps each locked revision under a ref that a clone leaves behind.

Options that lost:

- **A clone into Fledge's cache in a step of its own.** It downloads again what `bundle install` has, and it needs code that tries again.
- **`fledge build` taking a git gem from Bundler's cache,** as it takes a `.gem` file from RubyGems'. It would change what every developer's build reads, for the sake of Fledge's tests.
- **Copying Bundler's clone to where Fledge keeps its own.** It ties the tooling to the names of Fledge's cache, and a clone of a shallow clone lacks the revisions.
- **cargo left online, since it tries again.** A test's result would still depend on crates.io while it runs.

On glibc Linux the leg builds and tests the app in the manylinux image of the platform's default runtime (`.github/scripts/linux-runtime.sh PLATFORM app`, which runs `.github/scripts/glibc-app.sh` there), and on musl Linux in Alpine. A gem compiled where the app is built needs that computer's glibc: built on the runner, `ubuntu-24.04`, the x86_64 app needed glibc 2.34, where its runtime and the install guide say 2.28 ([issue 547](https://github.com/setdef/Fledge/issues/547)). The test compares the glibc in the app's `fledge.cfg` with the runtime's floor, so a leg that builds the app anywhere newer fails.

The image has a C compiler and binutils, and none of the other tools that build the app. The script installs `mise.toml`'s pins of Outfit's ruby, Rust, and libclang in the container, with the mise that `.config/ci-pins.yml` pins for musl Linux, a static program that runs on any glibc. So the app is compiled with the same Rust and libclang as on every other leg. Each app build downloads them again.

A gem of the app's whose extension is written in Rust, as `ferro-kdl`'s is, is compiled from the gem's source, whose folder has the notices of the gem but not those of the crates in the extension. So the app's build finds each such gem in the bundle, by the `Cargo.toml` beside the file that builds its extension, and writes `NOTICES.txt` and a `notices` folder into the project it stages (`tasks/extension_notices.rb`): for each crate `cargo tree` says the extension links, the license files of the crate's package; for Rust's standard library and the crates in it, the notices that Rust's toolchain has; and for what the C compiler links in, such as GCC's unwinder on musl Linux and x64 Windows, the texts of its license. They are copies from the versions that this computer's cargo and rustc compile with, so a move of a gem or of Rust brings its notices with it, and a crate with no license file, or under a license Outfit doesn't rule "both", fails the build. Alpine's Rust is another version than `mise.toml`'s, and Alpine packages its notices apart, as `rust-doc`. The test compares the notices with the paths of crates' sources that every compiled file with Rust in it records, which the notices weren't written from.

A gem whose package holds no license, as `elftools`' doesn't, would leave the app without a text its license asks for. Fledge keeps a copy from the gem's repository in `tasks/gem_notices/NAME-VERSION/`, which the app's build adds to the notices (`tasks/gem_notices.rb`), and a test fails for a gem of the app's that has a license in neither place. The folder names the version, so a move of the gem asks for the text again.

Rust's notices of its standard library list every crate of it for every system. One, `fortanix-sgx-abi`, is under the MPL-2.0, which Outfit rules "opt-in only". The library takes it only for `x86_64-fortanix-unknown-sgx` (`library/std/Cargo.toml`, Rust 1.100.1), so no app contains it, and `NOTICES.txt` says so.

Options that lost for the notices:

- **cargo-about** (0.9.3). It gathers license texts by comparing files with known licenses, and its scan has no rule for a `NOTICE` file, which the Apache-2.0 asks to go with `kdl`'s code. It knows nothing of the standard library or of what the C compiler links, and would be one more program to pin on each system, with a template and a configuration.
- **cargo-bundle-licenses** (5.0.0). It publishes no build for ARM64 Linux or ARM64 Windows, and covers crates alone.
- **Ferro's task,** which writes such a file for its precompiled gems. It is part of Ferro's repository and not of the gem, its license is the AGPL-3.0-or-later, and it covers crates alone.
- **A notices file kept in this repository, which a test holds to the crates.** Someone would write it again at each move of a Rust gem or of Rust, and it can't be right for two versions of Rust.

The app takes three gems, Ferro's two and `rake-compiler-dock`, from folders that its build puts beside the staged project (`tasks/gems_by_path.rb`), though the checkout's `Gemfile` takes them from git and from RubyGems.org. WinGet can't upgrade or remove a package that has a path too long for its folder, and says nothing when it leaves such a file out ([issue 684](https://github.com/setdef/Fledge/issues/684)); `tasks/winget_folder.rb` says how much room an archive has, and why. Where `fledge build` puts a gem from git or a gem server, these had longer paths, and `fledge` loads some of those files. It puts a gem from a folder outside the project in `app/vendor/cache`, in a folder with the name it has beside the project, which is short enough. The folders are outside the staged project because `fledge build` ships what a build leaves in a gem inside one, and Cargo leaves notes there with the paths of the build computer's folders. The build has Bundler write the staged lockfile again, and stops if that locks another gem or version than the checkout's.

A move of a gem or of the Ruby can bring a longer path, and the longest one in ARM64's archive, in the rdoc that Outfit's ruby carries, is one character short of the limit. So two checks in every run for `trunk` fail for the commit that brings one, whether or not the run builds the app. A unit test works out the paths of Fledge's files, of its gems', and of those of [the Ruby that runs the tests](#the-ruby-the-tools-run-on), which is from the release of Outfit's that the runtimes have. The pin watch runs that test on a move before it pushes one, so it holds back a move that brings such a path, as it does any that fails the gate. The gathering of the release's files reads the paths in the Windows runtimes, and, before a release, in the finished apps. When a gem's path is too long, add the gem to `GemsByPath::FOLDERS`. A path in the runtime takes a change in Outfit's ruby, or a shorter name for the archive's folder.

Options that lost for the image:

- **Mounting the runner's installed tools into the container.** The container would depend on where the computer that starts it keeps mise's and rustup's folders.
- **AlmaLinux's packages of Rust and clang.** `dnf` installs what AlmaLinux's repositories serve that day, and Fledge pins every external input.

Options that lost for the long paths:

- **Leaving the gems' tests and examples out.** Files that `fledge` loads, and Ferro's compiled extension, are too long themselves.
- **Ferro's gems laid out as a gem server's are.** That is 19 characters shorter for each, where ARM64 needs 36, and it leaves `rake-compiler-dock` as it is.
- **A shorter name for the archive's folder.** It isn't enough alone. With the option above it is one character too long, and it changes the folder that people and package managers find in the archive.
- **Shorter folders for every app that `fledge build` writes.** An app's gems are where Bundler puts them, and every developer's app would change.
- **`rake-compiler-dock` packed again without the files that are too long.** A changed gem under its published name and version misleads whoever checks it.
- **Files taken out of the built app.** The app that CI tested would be another.
- **An archive or a setup program for WinGet alone,** a second thing to build, test, and keep, beside the app that everyone else installs.
- **Shorter names in Ferro.** It would rename a gem's files for one app's sake, and `rake-compiler-dock` isn't Ferro's.

### Sealed Mac apps

On Linux and Windows, rcodesign seals a windowed Mac app where no `codesign` can judge it, and the tests of `fledge build` there stand in for rcodesign. So CI seals an app with the pinned rcodesign on each system that runs it: x86_64 and aarch64 Linux, each with glibc and with musl, and x64 and ARM64 Windows. The macOS leg takes the apps, and `codesign --verify --deep --strict` has to accept each one and `open` has to start it (`tasks/sealed_app.rb`). This check runs when its files change, a move of rcodesign's pin among them, in a releasing run or not, and Cutter releases nothing from a run that fails it.

The app is a bundle that the task lays out around `test/fixtures/sealed_app/program`, a committed arm64 Mach-O file, since none of those systems has a compiler for a Mac.

Options that lost:

- **rcodesign's macOS build on the Mac leg.** It shows what that build seals, and nothing of the builds that developers run.
- **The hashes of a seal that a Mac once accepted,** compared on each system. A release of rcodesign can write other bytes that `codesign` accepts too, so someone with a Mac would record them again before the pin watch's move could pass.
- **`fledge build --target arm64-darwin` on each system.** In Alpine it takes the whole bundle, whose `ferro-kdl` compiles with Rust and libclang, to reach the same two calls of rcodesign.
- **A program compiled on the Mac leg** and handed to the others. They would wait for the Mac leg, which waits for them.
- **A job of its own on a Mac,** which takes a second Mac runner in a run that gives each kind of runner one job.

### Setup programs

On macOS and Linux, `fledge build` writes a Windows app's setup program with a makensis that Fledge builds, and nothing there can run what it writes. So `tasks/setup_program.rb` has each makensis write the setup programs of one app, with each of the two compressors: the Mac's, and each Linux processor's on glibc and in Alpine. The x64 Windows leg writes them with NSIS's own `makensis.exe` and compares the bytes. The installers that the tests and `installed.yml` run on Windows then stand for them all. The check runs when its files change, a move of NSIS's or SCons' pin among them, and Cutter releases nothing from a run that fails it.

Options that lost:

- **The SHA-256 of each setup program, kept in the repository.** A move of NSIS changes the bytes, so a person would record them again before the pin watch's move could pass.
- **Installing each system's setup program on Windows.** It takes minutes for each, and finds only what one app shows.
- **Wine on the Linux legs.** It is one more input to pin, and isn't Windows.

### Gems compiled for another system

`fledge build --target` compiles gems with a toolchain that a pin moves, and only the target's system can say whether what it wrote loads. So the leg of one system builds `test/fixtures/cross_gems`, an app with a C gem and a C++ gem, for each platform of `CIPlan::CROSS_COMPILERS` (`tasks/cross_gems.rb`), and the platform's own leg runs the app with no compiler or DLL of the runner's on `PATH`. x86_64 Linux compiles for both Windows platforms, and arm64 macOS for the four Linux ones, of which the musl ones run in the pinned Alpine image. A build takes the runtimes, Outfit's rubies, llvm-mingw, and a Linux's system files from a folder, as a build takes them from `FLEDGE_RUNTIME_DIR`, and steps before it fill the folder.

A platform's leg records that its apps loaded, so each platform is compiled for and loaded again only when the files of its check (`StepInputs::CROSS_GEMS`) change, on every push that changes them, releasing or not. The files are the ones that decide what gets compiled and how, the pins of llvm-mingw, of the system files, and of the Ruby among them, and not all of `lib/`: a change elsewhere there would start an ARM64 Windows runner on almost every push. The compiling leg waits for each platform's runtime, and the platform's leg waits for the apps.

The test tier compiles a C++ gem with the real llvm-mingw too (`test/integration/cross_compile_test.rb`), which reads the compiled file and loads nothing.

Options that lost:

- **Compiling on a Windows leg for the other processor,** so that one system does it all. It shows nothing of a build on another system than the target's.
- **Loading the compiled files alone in the target runtime's Ruby.** The app is what a developer ships, and it needs no runtime, bundle, or gem on the loading leg.
- **Compiling for Linux on x86_64 Linux too.** It would be a build on the target's system, of another processor or C library, and the Mac's leg runs on every push as well.
- **A job of its own to load on Windows.** A run gives each kind of runner one job.
- **A C gem and a C++ gem from RubyGems.org,** such as sqlite3. A third party's release or server could turn the run red.

### Apps on another release's ruby

A project can have its apps built on another release of Outfit's rubies than the one that Fledge's kits were tested with ([Runtimes](runtimes.md#the-release-that-a-project-chose)). So that a change that breaks this turns `trunk` red, `test/integration/chosen_rubies_test.rb` builds a project on two such releases with `fledge build`, and `test/integration/phone_chosen_ruby_test.rb` with `fledge ios run` and `fledge android run`. The project has a gem to compile, and on a desktop a console and a windowed program. The tests are among each platform's integration tests: whatever changes the join or its callers changes what those tests read, so the plan needs no check of its own. Each phone takes its default runtime on one release and its opt-in runtime on the other, since a phone's build and run takes a minute and its two rubies differ in GMP alone.

The releases are `chosen-rubies` in `.config/ci-pins.yml`. One lays its files out as the tested release does, so that what differs is the build alone. The other is a preview, whose standard library is in another folder, so that the join has files to move. The pin watch leaves both alone: a pin that moved with `outfit` would join the kits with the rubies they were built on, and show nothing.

A kit's programs run the rubies of one line alone, so from the day `outfit` moves to a new line, such as 4.2, neither release fits. That move needs no person ([#297](https://github.com/setdef/Fledge/issues/297)), so the tests then skip and never fail. Each run of CI says in a warning on its page that nothing checks a chosen ruby, until a person pins two releases of the new line.

Options that lost:

- **The release before the one that `outfit` pins,** moved by the watch. What the test covers would depend on what Outfit released last.
- **Every release of Outfit's.** Each is 26 to 48 MB for a platform, and nearly all differ in nothing the join reads.
- **A made-up archive.** The unit tests have one. It can't show that a real libruby starts.

### Traps

- **Green means the whole run.** A run red only in its last job, such as Cutter's release, isn't compared with, though its checks passed, so the next run does that run's apps again.
- **A run can check newer files than its workflow has.** Cutter makes the commit for a release on `trunk`'s newest commit, which can come after the push that started the run, and GitHub runs the workflow of that push. So a check's digest takes its steps from the workflow that runs, and its files from the commit checked out (`StepInputs`). When the later push changed both a step and the script it calls, the run fails for that alone.
- **A check's files are listed by hand.** A check that reads a file its list leaves out is reused from an earlier run when only that file changed. Add the file to the check's list in `step_inputs.rb` when a check starts reading it.
- **A check's steps are found by what they mention.** A step of the legs counts as a check's when it mentions the plan's output for that kind of check, such as `integration-`; a step that runs a check without mentioning it is left out of the check's digest, and a change to it reuses the earlier pass.
- **Only trunk's runs count, and on a release branch, that branch's.** A pull request's run takes its workflow from the pull request, whose steps could upload any artifact, so a pass counts only from a run for one of those branches of this repository.
- **The legs can't wait for each other.** One matrix has no `needs` between its legs, so a leg that needs another's artifact, such as the Android runtime that a macOS or Windows leg builds an Android project with, waits until the run lists it, or until the job that uploads it has ended without it, and then fails, saying which job (`PassedSteps#wait`). A failure of any other kind in the other leg cancels the waiting one. The download after the wait passes `actions/download-artifact` the run's id and token, so that it reads the run's listing of artifacts, as the wait did: without them the action asks another service, which may not find the artifact of an earlier attempt, and a run that ran again lists one from each attempt, of which the action takes the newest. The token needs `actions: read`, which `ci.yml` grants its jobs.

## Keeping pins current

`pin-watch.yml` runs these once a day and waits on no other run: it moves each pin that is behind in a separate commit, checks what needs no run of CI, runs the gate a person runs before a push (`bin/check`, then `bundle exec rake`) on each commit, and pushes the commits that pass to `trunk`. The push starts a run of CI, which proves them, as it proves anyone's push. The gate takes minutes on the watch's runner, and the watch drops only the move that fails it, which would otherwise leave `trunk` red until someone reverted it. Cutter's build cop judges a move that turned that run red as it judges any commit. A move that changes what a runtime holds leaves the licensing record behind until that run passes ([License audit](license-audit.md), "Trunk's record trails the runtimes"). Proving each move on a branch first would hold a runner for as long as a full run of CI takes, and run CI again for each pin when moves fail together.

| File | Role |
| - | - |
| `runtime/upstreams.yml` | for each upstream, the pins it moves, where its releases are listed, and any hold, with its reason; last, the holds of reverted moves |
| `pins.rb` | the two files of pins, `runtime/sources.yml` and `.config/ci-pins.yml`, read as one mapping, and which of them holds a pin |
| `pin_watch.rb` | reads every upstream and reports a newer release in the pinned line as the next version and a newer line as news, withholds a release that lacks files the pin needs, and fails for an unreadable upstream, an overdue hold, or a line that has ended |
| `pin_watch/file_set.rb` | the files of a release that a pin takes whole, as Outfit's releases hold them: what each file is apart from the Ruby in its name, which files a release lacks, the SHA-256s in its `SHA256SUMS`, and whether a move changes the line of Ruby |
| `pin_watch/asset_names.rb` | the files a pin downloads as a GitHub release's assets (a URL under `/releases/download/`), each by a name with the pin's version in it, and which of them a release lacks, for every GitHub upstream except Outfit's, whose files `pin_watch/file_set.rb` reads |
| `pin_move.rb` | moves a pin to a new release: rewrites each pin, its SHA-256, its license entries, the pages that give Outfit's Bundler, the Bundler and the carried gems that `Gemfile.lock` and the examples lock, and the changelog, from the upstream's digest, its `SHA256SUMS`, or a download, and writes the commit message with its `Pin-moved` trailer |
| `pin_check.rb` | before a move is committed, downloads each file it pinned and holds it to its SHA-256, holds each ruby to the oldest system Fledge's apps support (`pin_check/oldest_system.rb`), reads Outfit's set in a builder's archive it pinned, and checks that the license map's entries for the pin name the new release, and that the Gradle verification metadata holds the new release of a pin Gradle checks (`verified` in `upstreams.yml`), which a person seeds on each system first |
| `pin_hold.rb` | holds a pin back from the release a reverted move took it to, from trunk's history |
| `download_cache.rb` | CI's cache of pinned downloads, kept apart by pin, with mirrors tried in order |

A runtime's inputs are pinned in `runtime/sources.yml`, which `RuntimeBuilder::Key` reads whole, so a move there builds every runtime again. What only CI's checks run, such as the mise that installs `usage` in Alpine, is pinned in `.config/ci-pins.yml`, which no key reads, and the watch and the move read the two as one mapping, each top-level key in one file. The file is outside `.github`, since the push job refuses a move that changes a file there, and outside `runtime/`, all of which the key reads.

Options that lost:

- **Every pin in `runtime/sources.yml`.** A move of a tool no runtime holds, which mise releases every day or two, would build every runtime on every leg.
- **A key that reads only part of `runtime/sources.yml`.** It changes what every runtime's key covers, for tools no runtime holds.

### A pin that takes a release's files whole

`outfit` is one release of outfit-rb/builds. Each release holds Ruby's newest release, previews and release candidates included: for every platform that built on the day Outfit made it, a ruby, its notices, and its SBOM (`ruby-4.1.0.macos.tar.gz`, `.notices.txt`, `.spdx.json`), and a `SHA256SUMS` that lists every file. The watch moves the pin to each newer release with no person in the path, a new `TEENY` of Ruby included, as it moves every other pin. Two things differ, and `files` and `breaking` in `runtime/upstreams.yml` carry them.

- **A file's name holds its Ruby.** A release of another Ruby has other names, so a move can't write them by replacing the old release's version in the old name. It gives each file of the pin the file of the release it moves to that is the same thing (`macos.tar.gz`, the file's role), and the SHA-256 that `SHA256SUMS` lists for it. Every move of a pin of this kind passes `pin_check.rb`, which downloads each file and holds it to the SHA-256 the move took.
- **A release can lack a platform.** outfit-rb/builds-dev's v0.1.1 has 44 of the 45 files that v0.1.0 has, without `ruby-4.1.0-dev.macos_optin.spdx.json` (read from its releases' listing on 2026-12-13). A pin moved to such a release would have no file for the platform, and the runtimes built from `trunk` would lose it.

**Why outfit-rb/builds and not outfit-rb/builds-dev,** which builds Ruby's master every day: an app's Ruby is then one that Ruby's maintainers released, RubyGems counts `4.1.0.preview2` as newer than `4.1.0.dev`, so a gem that requires the preview installs, and the pin reaches 4.1.0 and each release after it with no other change. The price is that a fix on master waits for Ruby's next release.

**What the watch does with a release that lacks a file the pin holds, or that has no `SHA256SUMS`:** it takes none such. It reports the release as withheld, with the files it lacks, and takes the newest later release that has every file of the pin, so a release that lacks a platform is skipped when a newer one has it. When it has taken none, and the oldest release it withholds is more than `PinWatch::HELD_DAYS` old, the watch fails, which calls a person, as an overdue hold does. Only the files the pin holds count: a platform the pin has no file for can be missing, and a release with more platforms than the pin has is taken.

Rejected, against "every commit on trunk still builds an app on the runtimes it has" and "no person in the path" (issue 377):

- **Moving the pin and letting the platform go.** The runtime for it would stop building, and removing a platform is a decision with a breaking entry, as musl Linux's was, which a person makes.
- **Moving each platform to the newest release that has it.** The pin holds one release, and the rubies of one release are built together. A pin of mixed releases would put one release's revision of Ruby on one platform and another's on the rest.
- **Failing the watch for the missing file at once.** That puts a person in the path of every day Outfit's builds miss a platform, for a gap that a later release may fill. The watch calls a person only after `HELD_DAYS`, the time it gives any pin held for a person.
- **Holding the pin until a person moves it,** which is the path the requirement removes.
- **Comparing with every platform any earlier release had,** instead of the pin's files. A platform the pin has no file for would then withhold every release for as long as one earlier release had it.

**Which moves are breaking:** the entry for the move in `CHANGELOG.md` starts with `**Breaking:**` when the line of Ruby that any of the pin's files holds changes, that is, the first two numbers of the Ruby in the names (4.1 to 4.2), since a new `MINOR` of Ruby is a breaking change to Fledge's apps under Semantic Versioning. The rule and its reason are `breaking` in `runtime/upstreams.yml`, and the entry gives the reason. A move to a new `TEENY`, to a release candidate, or from one to its release, is a plain entry. A breaking release of Outfit that doesn't change the line is a plain entry too, since it isn't breaking for Fledge's users, as issue 377 says.

Rejected:

- **Marking every move breaking.** The release it joins would then be breaking for each patch of Ruby, and for each build Outfit makes of one Ruby.
- **Reading the line from Outfit's SBOM or notices.** It needs a reading of their format for what each file's name already says.
- **Marking none, and leaving a person to add the entry.** That puts a person in the path of each new line.

What the rule can't see: a move that also raises the oldest system an app runs on. Nothing in a release's listing or `SHA256SUMS` says so, so the rule would give such a move a plain entry.

**A ruby that needs a newer system than Fledge's apps support** stops its move in the watch. `pin_check.rb` has downloaded each archive the move pins by then, so it unpacks each and reads what its files say they need (`Fledge::OldestSystem`):

| Platform | What the check reads | Held to |
| - | - | - |
| Linux with glibc | the glibc each ELF file needs, by the versions of the symbols it takes | `Platform::LINUX_FLOORS`, for each kind of runtime |
| Linux with musl | the symbols each ELF file takes, since musl's have no versions ([The floor of a musl runtime](runtimes.md#the-floor-of-a-musl-runtime)) | `Platform::MUSL_MINIMUM` |
| macOS, iOS | the oldest version in each Mach-O file's `LC_BUILD_VERSION` | `Platform::MACOS_MINIMUM`, `OldestSystem::IOS` |
| Android | `minSdkVersion` in the AAR's manifest, which Gradle compares with an app's `minSdk`; Gradle takes an AAR that has none, such as v0.3.10's, in any app | `OldestSystem::ANDROID_API` |

A file that needs a newer system fails the move, and the watch calls a person. Fledge supports the platforms that Outfit's rubies support ([#569](https://github.com/setdef/Fledge/issues/569)), since an app can't run where its ruby doesn't. So that person follows Outfit: before the move, they raise the minimum wherever Fledge gives it, in the documents too, list it in `CHANGELOG.md` as breaking, for glibc change the image in the `manylinux` pin, and for musl write the list of that release's symbols.

Rejected:

- **Leaving it to CI,** where the build of a glibc runtime refuses the same files, the license audit a macOS file, and Gradle an Android app. The failure is then `trunk`'s, and ends in a revert, as it did for outfit-rb/builds-dev v0.2.6 (714a088f) and for outfit-rb/builds v0.4.1 ([#570](https://github.com/setdef/Fledge/issues/570)).
- **Reading the glibc from the SBOM,** which lists the start files of the glibc a ruby was linked against. It is a number in a package whose name is Outfit's prose, and it says what the ruby was built with and not what its files need.
- **Moving the floor with the pin and writing a breaking entry.** An app loses the people whose systems are older, so a person learns of it before a release does it, and writes what a developer does about it. A glibc floor's image is also a pin of its own.

The check reads nothing of a ruby for Windows. The headers of Outfit's PE files give the linker's defaults, Windows 4.0 and subsystem 5.2 (read from the x64 rubies of v0.3.10 and v0.4.2).

**The Bundler of Outfit's rubies.** README.md and `docs/tutorial.md` name the Bundler that every desktop runtime holds, and the tutorial has a developer install it, which is the one in Outfit's rubies. The `outfit-ruby-source` pin records it as `bundler`, and a move of `outfit` writes the version that the release's SBOMs list for the package `bundler (default gem)` into the pin, into every page that `source.bundler.pages` in `runtime/upstreams.yml` lists, and into `Gemfile.lock`. It reads them with the SBOMs it already reads for the revision of Ruby, and stops, as it does for a revision, when an SBOM lacks Bundler or two of them list different versions. `test/bundler_pages_test.rb` fails when a page gives another version, so a page edited by hand can't drift from the record.

Fledge's own `Gemfile.lock` locks that Bundler too, under `BUNDLED WITH` and in `CHECKSUMS`, and the move writes the new version in both places (`source.bundler.lockfile`). The checksum is the SHA-256 of the release's `.gem` file on RubyGems.org (`source.bundler.gem`), which the move downloads and hashes as it does a source archive: Bundler checks it when a developer's Bundler switches to the locked one, and the lockfile's old checksum would fail that check. A move that leaves Bundler as it is downloads nothing. `test/fixture_lockfiles_test.rb` fails when `Gemfile.lock` locks another Bundler than the pin records. The fixtures lock none ([Traps](#traps)), so a move leaves them as they are.

A page gives the version on every line that names Bundler (`Bundler`, `bundle _4.1.2_`, `BUNDLED WITH`). The move rewrites the old version where a version on such a line equals it, and the test requires every version on such a line to be the recorded one, so a line that names Bundler beside a version of something else fails the test until it is reworded.

**The gems of Fledge and its examples.** An example is what a developer copies, and Fledge refuses a gem that its runtime carries at another version when the locked one doesn't compile there, as fiddle doesn't ([#555](https://github.com/setdef/Fledge/issues/555)). Fledge's own app is built on the runtimes too, and a ruby that carries another fiddle than `Gemfile.lock` locks would compile the locked one in `bundle install`, which needs libffi's headers. A move of `outfit` therefore writes, into `Gemfile.lock` and each example's, and into its `Gemfile` where that pins one, the version of each gem that the app ships (its default group and what that needs), that the release's SBOMs list, and that the lockfile locks at another one, with the SHA-256 of its gem file on RubyGems.org (`source.lockfiles`). A gem that only a development or test group asks for stays as its developer chose it, since no build compiles it. The move stops, and says so, when a version it would write needs a gem that the lockfile lacks. The tests' fixtures stay as they are committed, and each check builds a copy locked to what its runtime carries (`tasks/carried_gems.rb`).

Rejected:

- **A relocked copy in the check alone,** as for the fixtures. The check would pass while the published example fails.
- **A person who edits the examples after each move.** That puts a person in the path of every release of Ruby that brings another version.

**The builder of Outfit's release.** The ruby/spec check on a phone or a musl Linux platform needs Outfit's set of examples that may fail, which Outfit's builder keeps per release (parity.md, "ruby/spec"). The `outfit-build-tools` pin is the builder's archive at the commit that the release's `.github/workflows/ci.yml` calls `rubies.yml` at, or checks the builder out at, as v1.0.0's does to gather rubies that earlier runs built, and a move of `outfit` writes that commit, its archive's URL, and the archive's SHA-256 into it (`build_tools` in `runtime/upstreams.yml`). The move reads the workflow of the release it moves to, at its tag in outfit-rb/builds, and stops when the workflow names no commit that way, or more than one.

The builder is free to change how it keeps the set in any release, so `pin_check.rb` reads the set in the archive a move pins, as the ruby/spec check does (`RubySpec::OutfitSet#may_fail`), and a set it can't read stops the move. The gate can't do that: its tests reach nothing on the internet.

Rejected:

- **Dropping the `bundler` entry from `Gemfile.lock`'s `CHECKSUMS` and moving only `BUNDLED WITH`.** A Bundler that switches to the locked one would install it with no checksum to hold it to, to save one download in each move.
- **Reading `lib/bundler/version.rb` from the source archive of the revision.** The move downloads that archive for its SHA-256, but reading a member of it needs gzip and tar code that the SBOM, which says what the built ruby holds, makes unnecessary.
- **A pattern for each phrase a page gives the version in.** A reworded step would escape it, and the move would leave that page behind.

#### Traps

- **A move finds a SHA-256 outside `runtime/sources.yml` by its old value.** The move writes each file's URL and SHA-256 on the lines of the mapping that holds the file's `url`, so files that share a SHA-256 (v0.1.0 of outfit-rb/builds-dev lists one for the notices of both of Android's rubies) each take the SHA-256 that `SHA256SUMS` lists for them. A license entry or a settings file listed under `licenses` or `also` in `runtime/upstreams.yml` has no such mapping, so the move replaces the old SHA-256 wherever that file holds it. If two files shared a SHA-256 and one of those files recorded it, both would get the same new SHA-256. No such file records the SHA-256 of a file of `outfit` today.
- **The listing says what a release holds, and `SHA256SUMS` what the move writes.** A release whose listing has a file that its `SHA256SUMS` lacks passes the watch and stops the move, which fails the watch for a person.
- **A plain move after a breaking one leaves the entry breaking.** A second move before a release joins the entry for the pin, which keeps the version it moved from, and the entry keeps its reason.

### The Ruby the tools run on

Fledge's tools, its tests, and every job of CI run on the Ruby pinned in `mise.toml`, `http:outfit-ruby`: Outfit's default ruby from the release of the `outfit` pin, on Linux, an arm64 Mac, and Windows, at the URLs and SHA-256s that `runtime/sources.yml` holds for the same files. `outfit`'s `also` in `runtime/upstreams.yml` lists `mise.toml`, so the move of `outfit` replaces those URLs and SHA-256s and the version there too, in the commit that moves the runtimes. A new release of Ruby therefore reaches the tools when it reaches the runtimes, and `fledge build` in the tests runs on the Ruby of the runtime it takes, which is the Ruby the Fledge app carries too ([Fledge as an app](#fledge-as-an-app)). A workflow installs that Ruby with `.github/scripts/mise-install.sh ruby`, where the argument `ruby` stands for whichever tool holds this system's Ruby, so a job that checks out an older tag, whose `mise.toml` pins mise's core `ruby`, or RubyInstaller's head build on Windows, installs it with the same command. On Windows, the MSYS2 that `mise.toml` pins compiles gems' C for that Ruby, as RubyInstaller's devkit does for RubyInstaller's Ruby, and Fledge's builds find it by `MSYS2_PATH`, as RubyInstaller does. In Alpine, the image's Ruby runs the tools, since Outfit's Linux ruby links glibc.

`installed.yml` and `package-managers.yml` install Fledge as the app its release publishes, which carries its own Ruby, so `package-managers.yml` installs no Ruby, and `installed.yml` installs the pinned one only for the `bundle install` of `my_cool_app`'s own gems.

outfit-rb/build-tools runs its tasks on Outfit's ruby the same way, on the same systems, as `http:outfit-ruby` in its `mise.toml`, and a person moves that pin there. Here the pin watch moves it, since it is the runtimes' Ruby.

Options that lost, against "a new release of Ruby reaches a release of Fledge with no person in the path, unless a test fails" (issue 297):

- **`ruby/setup-ruby`, given the version `mise.toml` pins.** Each release of the action lists the Rubies it can install in `ruby-builder-versions.json`, and Fledge pins one commit of it. At d04e0ade (v1.349.0), `validateRubyEngineAndVersion` takes, for a version the list lacks, the newest entry that starts with that version and a `-`: given 4.1.0 it installs 4.1.0-preview2, and given 4.1.1 it fails. Moving the action's pin is a change under `.github`, which the pin watch's push job refuses ([The watch job and the push job](#the-watch-job-and-the-push-job)), so each new Ruby waited for a person.
- **The pin watch moving the action's pin.** Its token would need to write workflows, which no job beside the checkout's code may hold (#348).
- **mise's core `ruby`, from jdx/ruby's prebuilt builds, compiled where none exists.** jdx/ruby published 4.1.0-preview2 on 2026-12-10 at 18:07 UTC, 45 hours after Ruby's tarball (2026-12-08, 20:44 UTC). Until such a build exists, mise compiles Ruby on every leg, about five minutes a leg, and stalls the leg's other downloads while it does (#353, #358). It also installs a build whose SHA-256 appears nowhere in the repository.
- **mise's core `ruby` with `ruby.precompiled_url` set to a URL of Outfit's release.** mise 2026.10.11 checks neither a checksum nor an attestation for a URL template (its `settings.toml`, `ruby.precompiled_url`), and the pin would hold Ruby's version while the URL holds Outfit's release, two values the move would have to keep in step.
- **RubyInstaller's head build on Windows,** the Ruby that `README.md` told a Windows developer to use, while the gem was a way to install Fledge and RubyInstaller had no release of the runtimes' line. It is a daily build of Ruby's master, which moves to the next minor version on the day Ruby releases one: master became 4.1.0 at 2025-12-25 23:59 UTC (ruby/ruby 010dcf8556, "Development of 4.1.0 started."), the day Ruby released 4.0.0. `fledge build` refuses a Ruby of another minor version than its runtime's, so from its first build after that day, every Windows job would fail until a person pinned a RubyInstaller release. Its URL also serves a new file each day, which no SHA-256 can pin.
- **A RubyInstaller release pinned in `mise.toml`, which the pin watch moves.** RubyInstaller hasn't published a preview or a release candidate of any Ruby (its releases, read on 2026-12-19), so until a line's first release the pin could only hold the head build, and the move from it to a release is one the pin watch has no code for. Each December the pin would then wait for RubyInstaller, with every Windows job failing: Ruby released 4.0.0 on 2025-12-25, and RubyInstaller published 4.0.0-1 on 2025-12-27 at 13:40 UTC.
- **RubyInstaller's newest release of the runtimes' line, chosen as each job starts,** through mise's core `ruby` or `ruby/setup-ruby`. Nothing pins it, it leaves the same gap each December, and mise 2026.10.11 installs only RubyInstaller's x64 builds (`ruby_common.rs`, `rubyinstaller_asset_name`), so ARM64 Windows would need another way.

What it costs: a release of Outfit that breaks Fledge's tools fails the move as one that breaks a runtime does, and its revert takes the tools' Ruby back with the runtimes. Outfit doesn't build a ruby for an Intel Mac, so mise doesn't install a Ruby there. 

### Starting the watch for a release of Outfit

Fledge releases a version with a new release of Ruby at most a day after Ruby publishes it (issue 297), and Ruby reaches Fledge through a release of Outfit. A daily run can't meet that: a release published just after a run waits a day for the next, and CI's run of the move and the release take an hour or more after that. GitHub also starts scheduled runs late or not at all. In December 2026 it started the pin watch's runs, scheduled for 06:37 UTC, as much as 20 hours late, and started 6 runs of the build cop's twice-hourly schedule from 14 to 17 December.

`outfit-watch.yml` runs each time a run of CI on `trunk` ends, and each hour. `.github/scripts/outfit-watch.sh` compares outfit-rb/builds' newest release with the `outfit` pin on `trunk` and, when they differ, starts a run of `pin-watch.yml` with `workflow_dispatch`, which a run's own token may start. It starts none while a run of the pin watch is under way, or when one started after the release and less than 3 hours ago, so a release the watch can't take yet, such as one that lacks a platform, costs at most 8 runs of the watch a day. The check reads two answers from GitHub's API and runs nothing from the checkout's tools or an upstream, so its token may start workflows.

Options that lost:

- **Running the pin watch more often on its schedule.** GitHub drops scheduled runs, whatever their frequency, and each run of the watch sets up the whole checkout for minutes and moves every pin, so each failing upstream would fail it, and call a person, that many more times.
- **Starting the pin watch itself when a run of CI ends.** It would set up the checkout after every run of CI, about 50 on a busy day, to find nothing to move. And a run of the pin watch that found Outfit current would still take the place of a scheduled run waiting in the `pin-watch` concurrency group.
- **A dispatch from outfit-rb/builds when it publishes a release.** It would start the watch within minutes on any day, but it needs a token in that repository that may start workflows in this one.

What it can't do: on a day when nobody pushes to `trunk`, only the schedules start it, and GitHub may start none of them for most of a day.

### The watch job and the push job

GitHub doesn't start a workflow run for a push made with a run's `GITHUB_TOKEN` ("Triggering a workflow" in GitHub's documentation), so the moves go to `trunk` with a token of the release App, the one `ci.yml` gives Cutter to tag releases with. No process may hold that token on a runner where code from the checkout or an upstream runs ([#348](https://github.com/setdef/Fledge/issues/348)): the tasks, `bin/check`, `rake`, the gems, and the tools mise installs. Unsetting the variable doesn't keep the token from them, since a child process can read its parent's `/proc/PID/environ`, and a Linux runner gives every process passwordless `sudo`. Each job on a GitHub-hosted runner with more than one CPU, such as `ubuntu-24.04`, gets a new virtual machine, so the token stays on a runner of its own:

- **The watch job** runs `.github/scripts/pin-watch.sh` with the run's own token and in no environment. It holds, watches, moves, and runs the gate, and then, if `trunk`'s tip is still the commit it made the moves on, hands them on as an artifact: a git bundle of the moves and that commit's SHA. If `trunk` moved meanwhile, it starts over on the new tip, because the gate passed each move on the commit it was made on. The issues for held pins stay in this job, which has the token that may write them.
- **The push job** runs in the `release` environment, whose secrets include the App's private key, and runs only scripts written in `pin-watch.yml` and actions pinned by SHA, never a file from its checkout or a tool. It takes the moves from the bundle, refuses them if `trunk` doesn't hold their base or if they change a file under `.github`, mints a token that may write contents alone, and pushes without force. If `trunk` moved after the watch handed the moves on, git rebases them onto its tip first, and a conflict fails the job; the next day's watch makes the moves again on whatever `trunk` holds then.

The token may write contents and nothing else, so it can't push a change to a workflow. The leg of `ci.yml` that installs Rust reads Rust's release from `mise.toml` as it runs, so that a move of Rust leaves the workflows as they are, and `test/pin_move_test.rb` fails when `runtime/upstreams.yml` lists a file under `.github` for a move to rewrite.

#### Traps

- **The push job's steps stay inline.** A step that runs a script from the checkout, or Ruby, Bundler, `rake`, or mise, puts code from the repository beside the token. `test/workflow_pin_watch_test.rb` refuses one.
- **A rebased move wasn't gated on the new tip.** The watch starts over when `trunk` moved before it hands the moves on, so only the minutes between the two jobs go unchecked, and the run of CI the push starts proves the rebased commits.
- **The gate's tests inherit the job's environment.** The watch runs `bin/check` and `rake` with the environment the job gives it, and the tests that run `pin-watch.sh` start it from that environment, so `test/integration/pin_watch_script_test.rb` clears the variables the script reads (`PIN_WATCH_PUSH`, `GITHUB_STEP_SUMMARY`). A run with `push: false` sets the first, and every test that expects a hand-off fails under it.
- **A failed gate's output outlasts the job's log.** Minitest prints each failure before the lines that follow it, so the last 80 lines of the gate's output can hold no failure. The script prints each failed step and each Minitest failure or error first, keeps the whole output in `tmp/pin-gates-failed`, and the job uploads that folder with `pin-watch.json`.
- **A refused move's issue comes back.** The watch opens one whenever none is open for the pin and version, so closing it by hand lasts until the next run refuses the move again. A hold ends it, since the watch tries no held pin.
- **The issues can run ahead of `trunk`.** The watch job opens and closes them from the moves it hands on, so when the push fails, an issue may name a hold that `trunk` doesn't have yet, until the next day's run.

#### What the push job doesn't check

The push job doesn't judge what the moves change outside `.github`. The watch job's own token reads contents and writes issues, so the push job's token is the only one that can push, and its push starts the run of CI that proves the moves.

### Known vulnerabilities

`vulnerability-watch.yml` runs `vulnerability_watch.rb` once a day, after the pin watch, and keeps one issue for each known vulnerability that affects a pin whose code ships (`ships` in `runtime/upstreams.yml`), titled "Known vulnerability in NAME: RECORD", with the pinned version, the record, and the release that fixes it. It moves no pin. The pin watch moves a pin to the newest release in its line, which carries the fix once its upstream releases one, and a person moves a held pin. A record that OSV publishes under a CVE and GitHub under an advisory gets one issue, titled with the CVE.

Most pins are C libraries and tools that no package manager installs, so the watch asks about each pin wherever OSV or GitHub can match its version:

| Source | Pins | Asked by |
| - | - | - |
| OSV's records of a git repository | every upstream whose releases GitHub lists, and those whose `advisories` has a `git` repository (Rust, NSIS, Gradle) | the pinned release's tag, which OSV matches against the range of commits in each record |
| OSV's records of an Alpine branch | each Alpine package that ships | its apk version |
| OSV's records of a package | the Android Gradle plugin, as Maven's `com.android.tools.build:gradle` | its version |
| the security advisories a project publishes on GitHub | every upstream whose repository is on GitHub | each advisory's range and patched version |

The advisories a project publishes on GitHub are a separate source because OSV holds none whose package is in no ecosystem it reads: OSV holds none of libffi's 103 advisories, nor squashfuse's GHSA-jg98-58rj-3mcc.

osv-scanner reads an SBOM, and each runtime's license audit writes one, but osv-scanner skips a package with no package URL or CPE, which is every component of the audit's SBOM, and OSV maps no type of package URL to a git repository's records. The SBOM also lists only what a runtime carries, and only a build of a runtime writes it, while the compilers that build a runtime are pins too. Given the version of each pin, osv-scanner would add only the queries to OSV, and none of GitHub's advisories.

| File | Role |
| - | - |
| `vulnerability_watch.rb` | asks every source for each shipped pin's version, merges a record that two sources publish under ids each lists as the other's alias, and finds the release past the pin that the record does not affect |
| `vulnerability_watch/issues.rb` | opens, updates, and closes the issues through `github_api.rb` |
| `runtime/upstreams.yml`, `advisories` | where to ask about each upstream whose releases GitHub doesn't list, or why no source covers it |

#### What the watch doesn't cover

- **The gems Ruby carries.** Their versions are written only in the release's files, which the watch doesn't read.
- **A record OSV can't match.** A record with no range of commits or versions reaches no query: OSV holds libyaml's CVE-2014-2525, fixed in 0.1.6, with none, so a query of 0.1.5's tag doesn't find it.
- **Pins with no source:** the manylinux images, the NDK, Xcode, and the CA certificates. `advisories`' `none` says why for each.
- **Pins that don't ship,** and the unwatched ones.
- **NVD's matches by CPE.** A CVE whose record OSV converts with no range of commits stays unseen, though NVD may match it to a CPE.

#### Traps

- **A closed issue stays closed.** The watch never opens an issue again once anyone closes it, so closing one is how a person says its record doesn't apply. Close one only then.
- **The fixing release comes from the upstream's listing.** For a record of a repository, the watch names the oldest release past the pin whose tag OSV doesn't list as affected, among the releases the upstream lists. Rust's channel lists only its newest release, so for a fix of Rust the watch names that release, which may not be the first with the fix.
- **A GitHub advisory's range may leave its top open.** libfuse's GHSA-x669-v3mq-r358 gives `>= 3.18.0` and 3.18.2 as patched, so the watch counts a version past the patched version of its minor line as fixed.

## Pinning actions and reusable workflows

| File | Role |
| - | - |
| `workflow_pins.rb` (`rake workflow_pins:pin[OWNER/REPO,TAG]`) | asks GitHub which commit a tag points to, records the repository, tag, and commit in `.config/workflow-pins.yml`, and moves every pin of that repository in `.github/workflows/*.yml`, `.github/actions/**`, and `.config/cutter.yml` to it; `test/workflow_pins_test.rb` fails on any pin that is not the commit the record holds for its repository |

GitHub resolves a `uses:` ref only to a commit, and the SHA of an annotated tag's own object has a commit's form, so nothing offline can tell the two apart by looking at the pin. A run of `ci.yml` that pinned one ended at startup (#311). The task is the one place that asks, and writes the answer down; the test reads only files, so no test or gate depends on GitHub being reachable.

- **One tag for each repository.** The record holds one tag per `OWNER/REPO`, so every `uses:` of a repository, whatever its path (`actions/cache/save`), names the same commit.
- **A pin is written by the task, not by hand.** Moving a pin by hand fails the test, whether it names a tag, a branch, or a tag object's SHA.

## Keeping trunk green

`.github/workflows/build-cop.yml` calls Cutter's build cop, at the commit `ci.yml` pins Cutter at. When a run on `trunk` or a release branch fails, the cop runs its failed jobs again, bisects the batch of commits the run tested, and reverts the commit that fails them (Cutter's `docs/reference/build-cop.md`). It first takes back the commit that Cutter made for a release, if the run had one. Fledge keeps no code that bisects or reverts, since it releases through Cutter already.

The cop goes by what each job did, so what `ci.yml` does with its jobs decides what the cop can tell:

- **A leg leaves work out,** and passes. The plan leaves nothing out of the runs that the cop judges a commit by ([Runs by which the build cop judges a commit](#runs-by-which-the-build-cop-judges-a-commit)).
- **A failing leg cancels the others.** Cutter's reference asks for `fail-fast: false`, and [ADR 115](../adr/115.md) has a failure let go of the run's runners. A canceled leg says nothing to the cop, which runs it again, twice at most, and then files an issue. So a commit with faults on two systems can take it longer.
- **A leg never gets a runner.** The cop runs it again for up to 24 hours. `runnerless.yml` does the same for the workflows that the cop doesn't follow, so that no job is run again by both.
- **A release branch often has no passing run to compare with.** The cop reads the runs that began in the last 3 days, and takes a branch's passing run from that branch's runs alone (Cutter 3.1.0: `lib/cutter/build_cop/inputs.rb`, lines 18 and 48, and `lib/cutter/github/workflow_runs.rb`, line 25). The first run of a branch that Cutter cuts is the one with the fixes on it (`lib/cutter/uncut_line.rb`), and an older version can go longer than 3 days between fixes. When the cop reads no earlier run of the branch in which the failed job passed, it files an issue and reverts nothing (`lib/cutter/build_cop/unbased.rb`), so a person finds the commit.
- **A leg fails because the one it waits for never got a runner.** The cop takes that for a failure like any other, and tries the commit before. It reverts a commit for that only if a runner was missing at each of three tries of the commit, and one was free when it tried the commit before.

| File | Role |
| - | - |
| `ci_runs.rb`, `github_api.rb` | find a commit's green run, and talk to GitHub's API with retries |
| `runnerless_runs.rb` | runs again a run of `fast.yml` or `ruby-spec.yml` whose only red jobs never got a runner, a bounded number of times. It leaves a run that a newer one of its workflow stands in for. |
| `stale_caches.rb` | deletes the Actions cache entries no step reads any more: each whose key no step writes, and each but the newest of one step on one platform and branch, since GitHub keeps 10 GiB a repository and evicts the least recently used entry, live or not |

## The documentation site

[RDoculous](https://rdoculous.setdef.com/docs/) builds the site from the Markdown at the root and in `docs/`, for `trunk` and for each release tag it has pages for. `.config/rdoculous/config.kdl`, as `trunk` has it, applies to all of them, and a release can't be edited. So a setting that leaves a page out can leave a link in an old release leading nowhere, which stops the build, and a dated section of `CHANGELOG.md` that links to a heading keeps working only while the heading's old name is an `<a id="…"></a>` beside it.

**On your computer.** After you move or rename a page, a heading, or a file that a page links to, commit and run `mise x -- ruby bin/build-site`. It builds the site from that commit and the release tags into `tmp/site`, and fails for a link that leads nowhere. RDoculous has builds for Linux and Windows, so on a Mac the command needs Docker: it runs the Linux build in a container, which downloads RDoculous each time.

| File | Role |
| - | - |
| `docs_site.rb` (`bin/build-site`) | builds the site with the release of RDoculous that `.config/workflow-pins.yml` records, so a move of the pin moves the release that CI and contributors build with; with `--fetch-releases`, first fetches the release tags the commit's site has pages for ([Runs on a release branch](#runs-on-a-release-branch)) |
| `.github/workflows/docs.yml` | has GitHub build and publish the site with RDoculous's workflow |

**CI's build.** The x86_64 Linux leg builds the site when the files of its check (`StepInputs::SITE`) change. That list is shorter than the repository, so `test/docs_site_inputs_test.rb` fails when a page links to a file that isn't in it.

**Publishing.** `ci.yml`'s job "Documentation site" starts `docs.yml` once a release is published. It is skipped in every other run, and its failure leaves the run green, so `tasks/ci_runs.rb` leaves it out when it judges whether a run is green. A failure to publish shows as a failed run of `docs.yml`. Start that workflow again from the Actions tab.

Options that lost:

- **RDoculous's workflow as a job of `ci.yml`.** A job that calls a reusable workflow can't set `continue-on-error`, so a failure to publish would turn the run red, and Cutter's build cop judges red runs.
- **`docs.yml` on each push to `trunk`.** A push that releases nothing would take a runner to publish. A change of the settings reaches the GitHub Pages copy at the next release, or when a person starts the workflow.
- **`on: release` or `on: push: tags`.** GitHub doesn't start a workflow for a release or a tag that a run makes with its token.
- **RDoculous in `mise.toml`.** The pin would be in two files, and every contributor's setup on Linux and Windows would download it.

## Releasing

| File | Role |
| - | - |
| `rake release` | refuses: no task here publishes to RubyGems.org |
| `release_files.rb` | gathers what a release publishes from a run's kits, the SBOMs, NOTICES, and source bundles beside them, and its licensing page, and refuses a set that isn't exactly the release's, that lacks a kit's runtime, or that has a path too long for WinGet in Fledge's app ([Fledge as an app](#fledge-as-an-app)); and, in a run Cutter releases from, each desktop platform's Fledge app, under the names `fledge build` gives its archive, `fledge-PLATFORM.tar.gz` or `.zip`, and its gem, `fledge-VERSION-PLATFORM.gem`, with one copy of the gem for computers with no build, `fledge-VERSION.gem`, which every leg writes and which has to be the same file from each. [Cutter's job pushes the gems to RubyGems.org](#the-gem-on-rubygemsorg). |

Cutter makes every release, in the run of `ci.yml` that tested the commit ([ADR 113](../adr/113.md)), and Fledge has no second way to make one. A second publisher would need its own copy of what Cutter checks, names, and records, and nobody would notice it break, since no release would go through it.

A run's first job, `prepare`, commits the next version and its dated heading to `trunk`, and every other job checks that commit out. A checkout without its `ref` has the files before it, and nothing fails to say so, so `test/workflow_release_test.rb` looks for one. After a change to `ci.yml` or `.config/cutter.yml`, run [`cutter lint`](https://github.com/setdef/Cutter/blob/ec38976c760b32d377d7d2c183455b301c24d24a/docs/reference/cli.md#cutter-lint), from the release of Cutter that the workflows pin.

When a job fails, the build cop runs it again, and if it fails again, takes Cutter's commit back, so the version stays free and the entries are under Unreleased again. When Cutter holds a release for another reason, the summary of the run says which, and an issue says what a person has to do.

#### The gem on RubyGems.org

`gem install fledge` installs the Fledge app: a gem of each desktop platform that holds the folder its archive holds, with a command that starts it, written by `fledge build` as any app's is (`packages { rubygems "fledge" }`, in `tasks/fledge_app.rb`'s project). So the gem runs the files CI tested, on any Ruby that runs `gem`. A gem of Fledge's source lost: it needs the Ruby that Fledge does, and `ferro-kdl` and `ferro-usage_lib`, which RubyGems.org doesn't have, and it would be a second Fledge to test on each platform.

The gemspec's `allowed_push_host` and `rake release`'s refusal stay, since they keep a gem of the source from being pushed. Only Cutter's workflow pushes, from the files of a published release.

RubyGems.org trusts Cutter's workflow to push `fledge`, which `cutter connect rubygems` set up, so no key is stored. A pushed version can't be replaced.

The gem for computers with no build ([Desktop apps](desktop-apps.md#a-gem-for-computers-with-no-build)) has to reach RubyGems.org after the platforms' gems, or somebody whose platform has a build gets it. Cutter pushes it only once RubyGems.org has each of the release's other `fledge` gems ([Gems for several platforms](https://github.com/setdef/Cutter/blob/ec38976c760b32d377d7d2c183455b301c24d24a/docs/reference/rubygems.md#gems-for-several-platforms)). While one is missing, Cutter files an issue, and running the job again pushes what RubyGems.org lacks. Cutter waits only for the gems that the release has, so `release_files.rb` refuses a release that lacks a platform's gem.

#### 1.0.0

Cutter never picks 1.0.0. A person tags a commit `v1.0.0`, and Cutter publishes it from the run of `ci.yml` that the tag's push starts. Pushing that tag takes an account that GitHub's ruleset "Release 1.0.0" lets create it. `ci.yml` runs for no other tag, so a tag of another version that a person pushes releases nothing; Cutter makes those tags itself.

Rulesets keep a pushed `v1.0.0` from being moved or deleted, so a tag on the wrong commit, or on a commit with a fault, uses 1.0.0 up. The steps prove the commit on `trunk` before the tag exists: `trunk`'s run of a commit whose subject starts `chore: release ` plans the same checks as the tag's run ([What a run is compared with](#what-a-run-is-compared-with)), so what fails in the tag's run alone is most likely outside the commit. They are the steps of [Cutter's guide](https://github.com/setdef/Cutter/blob/ec38976c760b32d377d7d2c183455b301c24d24a/docs/how-to/release-1.0.md), with what Fledge adds to them.

1. **Push one commit that states and dates 1.0.0.** Start from the tip of `trunk`, once the last version that Cutter committed there is out: `git describe --tags "$(git log -1 --format=%H --grep='^chore: release v' origin/trunk)"` prints that version's tag and nothing after it. Change two things:

   - In `CHANGELOG.md`, list what 1.0.0 promises, which includes [fixes for older versions](../../../SECURITY.md#which-versions-get-fixes), give the entries under `## [Unreleased]` the heading `## [1.0.0] - ` and today's date, and leave an empty `## [Unreleased]` above it. Add its link at the end of the file, as the other releases have one.
   - In the files that `.config/cutter.yml` lists, write 1.0.0:

     ```sh
     ruby -Ilib -rfledge/version -ryaml -e '
       files = YAML.safe_load_file(".config/cutter.yml").fetch("version-files")
       files.map { |file| file.fetch("path") }.uniq.each do |path|
         File.binwrite(path, File.binread(path).gsub(Fledge::VERSION, "1.0.0"))
       end'
     ```

   Read the diff, since the command replaces the old version wherever it stands in those files, and run `cutter lint`. Commit with the subject `chore: release 1.0.0`, run the checks, and push it as the last commit of the push, with no tag. That subject gives the commit's run a concurrency group of its own, so no newer push replaces the run while it waits. From then on, Cutter releases nothing from `trunk` until 1.0.0 is out.

2. **Wait until that commit's run passes.**

   ```sh
   git fetch origin
   commit=$(git log -1 --format=%H --grep='^chore: release 1\.0\.0$' origin/trunk)
   gh run list --workflow ci.yml --branch trunk --commit "$commit"
   ```

   The run has to be this commit's, since a later commit's checks less. When it fails for a cause outside the commit, run its failed jobs again. When it finds a fault, nothing is used up. If the build cop has reverted the commit, push the fix, and start again from step 1. If it hasn't, push the fix, then a second commit with the same subject (`git commit --allow-empty` makes one), and wait for that commit's run.

3. **Tag that commit, and push the tag alone.** Check first that `git ls-remote --tags origin v1.0.0` prints nothing. The last line pushes only an annotated tag, the one kind Cutter releases, and only if it is on the commit whose run passed:

   ```sh
   git tag -a v1.0.0 -m "v1.0.0" "$commit"
   [ "$(git cat-file -t v1.0.0)" = tag ] && [ "$(git rev-parse 'v1.0.0^{commit}')" = "$commit" ] && git push origin v1.0.0
   ```

   When the push doesn't happen, delete the tag from your clone with `git tag -d v1.0.0` before you try again.

4. **See that GitHub shows the release.** `gh release view v1.0.0` lists its files. Cutter then releases what has been pushed to `trunk` since, and creates the branch `stable`, which it keeps at the highest release.

Older versions get fixes with no further step, from the first fix that Cutter releases after 1.1.0 is out ([Runs on a release branch](#runs-on-a-release-branch)). `.config/cutter.yml` has no `backports` setting, so Cutter goes by its default policy, which `SECURITY.md` describes to users. A move to another release of Cutter can change the default: in 2.11.0's, the last minor version below 1.0.0 got security fixes until 1.1.0. So when you move Cutter's pin, compare [the default](https://github.com/setdef/Cutter/blob/ec38976c760b32d377d7d2c183455b301c24d24a/docs/reference/backports.md#which-versions-take-fixes) with `SECURITY.md`.

Leave `trunk` the default branch, though Cutter's guide says how to make `stable` the default. GitHub runs a scheduled or `workflow_run` workflow from the newest commit on the default branch, so the build cop, the pin watch, and the other scheduled workflows would run as the last release has them: a fix to one would wait for a release, and a change that touches no changelog entry may never get one. Those that check out `trunk` would run trunk's scripts under that older workflow. The `release` environment's branch rule would also have to allow `stable`, which the build cop's and the pin watch's runs would be refused without. Workflows name `trunk` in their concurrency groups, so they don't depend on which branch is the default ([#405](https://github.com/setdef/Fledge/issues/405)).

##### When the tag's run publishes nothing

Cutter releases nothing from `trunk` while `v1.0.0` has no published release.

```sh
gh run list --workflow ci.yml --branch v1.0.0
gh run view RUN --json jobs --jq '.jobs[] | [.databaseId, .name, .conclusion] | @tsv'
```

The first command gives the run's ID, `RUN` in the others, and the second gives each job's ID, `JOB`. A job run again uses the same commit and tag. GitHub allows it for 30 days after the run first started, 50 times at most ([Re-running workflows and jobs](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs)).

| What happened | What to do |
| - | - |
| A job failed for a cause outside the commit, such as a download or a runner that stopped | `gh run rerun RUN --failed`, which runs the failed and canceled jobs again, then the jobs that need them, Cutter's among them |
| A job was canceled because no runner took it | The same command. The build cop runs such jobs again for a branch's runs, never for a tag's. |
| Every job passed, and GitHub has no release | Cutter stopped, which turns no job red, so `--failed` finds nothing to run. The summary of the job `release / release` says why, and so does an issue titled "Cutter can't finish the release of `v1.0.0`". Put right what it says, then run that job again: `gh run rerun --job JOB`. Once the artifact `release-files` has expired, three days after the run, run the job "The release's files" again instead; Cutter's job follows it. |
| The same check fails again because of the commit, or Cutter's reason is in the commit or the tag | 1.0.0 is used up. Push the fix, and have Cutter count on from a later version, as below. |

Once 1.0.0 is used up, the rulesets keep anyone from deleting `v1.0.0`, and Cutter doesn't publish any other tag that a person pushes. It waits for the release of `v1.0.0` only while that is `trunk`'s highest tag. So once the fix's run on `trunk` has passed, push an annotated tag `v1.0.1` on its commit, as in step 3. Cutter doesn't publish it, either. The next push to `trunk` releases what waits, under the version that the changelog calls for after 1.0.1, with everything since the last published release in its notes.

## Traps

- **GitHub's API is shared.** These tools ask GitHub about runs and releases; each retries on failures on GitHub's side, a few times, then stops with what GitHub answered, and never retries a request GitHub refused as wrong.
- **A pin's move is reverted as any commit is.** A move the pin watch commits is none of the commits Cutter's build cop never reverts (Cutter's `docs/reference/build-cop.md`, "What it never reverts"), so the cop reverts a move that turned trunk red.
- **A hold lives in the history.** `pin_hold.rb` reads the holds from the reverts on `trunk` (a revert of a commit with a `Pin-moved` trailer, and the red run that Cutter's build cop links in its revert) and writes `upstreams.yml`'s list from them each day, so a hold needs no record kept anywhere else, and a revert of the move that cleared a hold brings the hold back. `pin_move.rb` refuses the release that a hold in the list gives, so a person who moves the pin there, once the reason for the revert is gone, takes that line out first. The watch doesn't write it again, since the pin has reached the release. The list is last in `upstreams.yml` because the watch writes it whole.
- **A check reads what git tracks.** What a build writes into the working copy, such as the gems that `examples/lota_pop` unpacks under `vendor/cache`, is not Fledge's code, and no check reads it. RDoc, RuboCop, RubyCritic, and Steep take their files from `git ls-files` (`lint_files.rb`), and RuboCop still decides which of those it inspects, so its `Exclude` keeps its meaning. `reuse lint` reads the working copy, so only `.gitignore` keeps a build's output out of its report.
- **A fixture keeps its gems' files, not a recipe for them.** Building a `.gem` again on another computer or another RubyGems can give other bytes, and a lockfile checks each gem by its SHA-256, so the fixtures keep the files `rake test:fixture_gems` built. When Bundler has to ask a server for any gem a lockfile locks, it asks every source, `gems.fledge.invalid` too, and fails; so a fixture moves all its gems at once, a gem Ruby carries among them, such as rake, which Bundler installs again into a `BUNDLE_PATH`.
- **A fixture locks no Bundler.** No fixture's `Gemfile.lock` has a `BUNDLED WITH` or a `bundler` entry in `CHECKSUMS`, so a build of one ships the Bundler that every runtime's Ruby carries as a default gem, whichever release of Outfit's rubies the pin holds, and a move of the pin leaves the fixtures as they are (`test/fixture_lockfiles_test.rb`). A build of such a fixture needs no `.gem` file of a Bundler, and `bundle install` downloads none. Bundler doesn't write `BUNDLED WITH` back into such a lockfile when `bundle install` runs on it, frozen or not (Bundler 4.1.1, read on 2026-12-20 on arm64 macOS with `bundle install --local` on a copy of `test/fixtures/my_cool_app`). `test/fixtures/bundled_with` locks 4.0.20, to test that a build ships the locked Bundler, and keeps that Bundler's `.gem` file in its `vendor/cache`, where `fledge build` finds it first and the parity check installs it before `bundle install` (`Parity.bundler_gem`). `FixtureGems.kept` leaves that file out, since it is a release of Bundler and no gem written for the tests, and the lockfile test checks its SHA-256.
- **Pins live in several files.** A move rewrites every place `upstreams.yml` lists for its pin, and `test/pin_move_test.rb` checks that each movable pin is named where the move will look.
