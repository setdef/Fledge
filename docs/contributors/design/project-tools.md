# Project tools

`tasks/` holds Fledge's tooling: the checks before a push, the jobs that keep pins current and `trunk` green, and the steps of a release. None of it ships in the gem. Most of it runs in CI; [CONTRIBUTING.md](../../../CONTRIBUTING.md) says which commands a contributor runs.

## Setting up and checking

| File | Role |
| - | - |
| `setup.rb` (`bin/setup`) | installs the tools `mise.toml` pins and the bundle, quietly, under a lock so two setups don't race, and builds the docs; on CI, puts the gems in the workspace |
| `bundler_gem.rb` | run by setup under `bundle exec`: leaves the locked Bundler's `.gem` file in a cache of RubyGems' path |
| `fast_check.rb` (`bin/check`, `rake check`) | the check before a push: the commits since the base (by default the upstream, or else `origin/trunk`; with neither, it stops and asks for the base), which files they changed, and whether the check runs the integration tests |
| `pre_push.rb` (`.githooks/pre-push`) | what git's pre-push hook does: runs `bin/check` on the commits a push sends, since the commit of the remote branch they go onto, and refuses the push when it fails |
| `check_steps.rb` | the steps of that check, each a command: the unit tests in one lane, or those whose pass no longer holds; in a second, one after another, the lint of each changed file, Steep and the RBS checks when typed code changes, REUSE, Alibi, and the package check; in a third, the integration tests; and, once those have ended, each integration test that needs the desktop to itself, one at a time |
| `checkout_runtimes.rb` | which runtimes in `tmp/runtime` the check's integration tests take: those built from the checkout's files |
| `test_passes.rb`, `source_digest.rb` | which test files of a tier passed on this computer, with the code and files each used, and which of them the check runs again ([Reusing a pass](#reusing-a-pass), [Reusing a unit test file's pass](#reusing-a-unit-test-files-pass)) |
| `used_code.rb`, `used_code_tests.rb` | loaded into each Ruby of the check's tests: which Ruby files of the repository a process loads, reads, and runs methods of, whether it starts a process about the repository, and which test file it ran for |
| `unit_check.rb`, `file_forks.rb` | the step that runs the unit test files whose pass no longer holds, where Ruby can fork; `file_forks.rb` runs each test file it is given in a process of its own, forked from one that has loaded `test/test_helper.rb`, and gives the counts of them all at the end, as `rake test` does for one process |
| `integration_check.rb`, `skip_summary.rb`, `skip_line.rb` | the step that runs the check's integration test files through `rake test:integration`, and list at the end of that run each file whose tests skipped, how many, and the message each skipped with, so the person pushing knows that only CI runs them; `test/test_helper.rb` loads `skip_summary.rb` when `FLEDGE_SKIP_SUMMARY` is set; `skip_line.rb` is the line, which the check also prints for each file it reuses ([Reusing a pass](#reusing-a-pass)) |
| `.config/alibi/*.kdl` (`rake lint:alibi`) | the ways to switch a check off that Fledge bans, one alibi file for each, run by [Alibi](https://github.com/setdef/Alibi), which mise installs at the release `mise.toml` pins; a match that is truly needed has an alibi in its file, with its reason |
| `lint_files.rb`, `ruby_header.rb`, `rbs_parity.rb` | the lint tasks: which files each linter reads, the Ruby header's form, and that every public method has an RBS signature |
| `parallel_runs.rb` | runs a CI leg's tests, or its builds of apps, in one process per CPU, the test files split by their seconds on trunk (`test/durations.yml`, which `test_durations.rb` writes from trunk's logs), and the tests that need the desktop to themselves one at a time after the rest; runs the check's lanes; and prints each process's output whole when it ends |
| `process_tree.rb` | starts a command in a process group of its own, and ends it and everything it started when the run that started it is stopped |
| `test_tiers.rb` | splits the tests into the unit tier and `test/integration`, and refuses a unit test that reads a runtime a build left |
| `fixture_gems.rb` (`rake test:fixture_gems`) | the gems written for the tests, in `test/fixtures/gems`, which fixtures keep as `.gem` files in their `vendor/cache` and lock from a host no name server answers for (`gems.fledge.invalid`), or, for `real_gems`, in a `mirror` folder that `.github/scripts/gem-mirror.rb` serves behind a login, so that its build has to ask a gem server; the task builds them again from their sources and writes their SHA-256s into the fixtures' lockfiles, and `test/fixture_gems_test.rb` fails when a kept file no longer holds its source |
| `pym.rb` | runs pym, the command of [setdef/PokaYokeMutation](https://github.com/setdef/PokaYokeMutation), from the gem `mise.toml` pins, over files of `lib/` with the unit tier, and reads the changes the tests miss from its clear-text log |
| `misses.rb` (`rake misses`) | holds each file of `lib/` to `test/misses.yml`, the record of what the unit tests miss: chooses the files a change can have made worse, verifies them with pym, several at a time before a push, fails for each that got worse, and writes the record |
| `adr_digest.rb` (`rake adr:digest`) | prints each ADR's title, problem, drivers, and chosen option |
| `windows_dlls.rb` | writes `lib/fledge/linkage/windows.yml`, the DLLs every Windows has, from a pinned list |

### How the check takes about as long as its longest lane

The unit tests take as long as the lints together, and the steps use little of the computer beyond one processor, so `rake check` runs them in lanes at once: the unit tests; every lint, the type checks, and the package check, one after another; and, when the check runs any, the integration tests. Starting every step at once would be no faster, since the longest lane still sets the time, and would put eight processes on the computer a person is typing on. Running the unit tests in several processes costs that computer the same, and the tests share their process's environment and folder. Where Ruby can fork, the unit lane runs only the files whose pass no longer holds ([Reusing a unit test file's pass](#reusing-a-unit-test-files-pass)).

Each step is a command of its own and not a rake task run in the check's process, so that its output goes to a file and is printed whole when it ends, never among another's, and so that stopping the check can end it. A step that fails leaves the rest of its lane and the other lanes to run, and the check names the failed steps last.

- **A stopped check ends what it started.** Each step starts in a process group of its own. A terminal sends Ctrl-C only to its foreground group, so the check's process ends the groups itself, with TERM and then, five seconds later, KILL; on Windows a group takes no signal, and `taskkill /T /F` ends the tree. A process that leaves its group, and SIGKILL of the check itself, leave what they started running.
- **A long list of files goes to rake.** RuboCop names each changed file on its command line, and Windows limits a command to 32,767 characters, so a list longer than 8,000 characters has RuboCop's rake task inspect every file git tracks, as it does when RuboCop's configuration changes.

### The check before every push

`.githooks/pre-push` is one line of `sh` that starts `tasks/pre_push.rb` with the Ruby `mise.toml` pins, through `mise x`, as `bin/check` is started. A clone turns it on with `git config core.hooksPath .githooks`. The hook has nothing to install beyond what `bin/check` already needs, and its logic is Ruby, so `test/pre_push_test.rb` runs it in a repository of its own on every system, and the one line of `sh` is the only part no test starts. Git for Windows runs a hook with its own `sh`.

- **The base is the commit the remote ref has now.** Git gives the hook that commit for each ref pushed, so a push after a rebase onto a `trunk` that moved is checked against the new `trunk`. `@{upstream}` and `origin/trunk`, which `bin/check` defaults to, name the old one until a fetch. For a ref the remote lacks, and for a commit this clone hasn't fetched, the hook leaves the base to `bin/check`'s default. Refs that go onto one commit are checked once.
- **A push of only tags and deletions has no commits to check.** The hook lets it go before it runs git or the check.
- **The check runs on the checkout, so the hook refuses a push the checkout doesn't match.** `bin/check` reads HEAD and the working tree. A pushed commit other than HEAD, or any change or untracked file the commits lack, would give a result about something else, and a result that passes for the wrong tree is worse than a refusal that names the cause.
- **The check starts without the repository variables git gives a hook.** Git sets `GIT_DIR` in a hook's environment, and every test that runs git in a repository of its own then fails with "must be run in a work tree". The hook unsets each variable `git rev-parse --local-env-vars` lists.
- **A failing check refuses the push.** `bin/check` prints which steps failed; the hook adds one line.

On 2026-12-16, a push through the hook to a local remote, in a fresh workspace with setup included, took 49 seconds on an x86_64 Linux computer and 275 seconds on a Windows one, and the check passed on both.

Rejected:

- **The logic in `sh`:** `test/pre_push_test.rb` would have no way to run it on Windows, and the base, the tags, and the refusals are the part a mistake costs a push for.
- **A worktree of the pushed commit, so that any ref can be pushed:** the check would need that worktree's own setup, and the `tmp/runtime` the integration tests read, on every push of a ref that isn't checked out. Checking it out costs a push of a branch one command.
- **Always comparing with `origin/trunk`:** it is as old as the last fetch, which is the case the hook is for.
- **`bin/setup` turning the hook on:** `core.hooksPath` replaces `.git/hooks` for the clone, which a contributor may use for hooks of their own, and setup would change it unasked.

### Which integration tests the check runs

The check runs the integration tier, unless every file the commits and the working tree change is on `FastCheck::UNREAD`, a list of files and folders that tests never read, such as the contributor rules, the lint settings, and the design documents. A change that touches only those leaves the integration tests unrun. Of the tier, it runs only the files whose last pass on this computer no longer holds ([Reusing a pass](#reusing-a-pass)). The integration test files in `ParallelRuns::ALONE` need the desktop to themselves, so they leave the lane and run one at a time after every lane has ended, as they do in CI. The files in `ParallelRuns::APART` run in a lane of their own beside the integration lane. `mobile_extensions_project_test.rb` is the only one: its tests that write whole phone projects took 48 of the 95 seconds of the phone extension tests on CI's arm64 macOS leg (run 49261817099), so apart from the file of compiles, the check waits for the longer of two files instead of their sum. CI's steps run their files in one process. Without a runtime in `tmp/runtime`, the tier took 39 seconds on an x86_64 Linux computer, where the check's other lanes took about 24, and 248 seconds on an arm64 Mac.

`test/integration/integration_reads_test.rb` fails when an integration test reads a path on the list, and `test/support/integration_reads.rb` finds the reads from the code. The search starts at the code every integration test runs (the tests, `test/support/`, `test/test_helper.rb`, `lib/`, and `exe/`). It follows each string that holds the path of another tracked file to that file: a `require_relative`, a path such as `"../../tasks/pin_hold"`, or the name of a script that `File.join` assembles from parts. A path counts as read when the search reaches it as a file, or when a string outside a comment, in a file the search reaches, holds it.

That finds too much. A fixture repository's `README.md` counts as a read of the project's `README.md`, so `README.md` isn't on the list, and neither are `CHANGELOG.md`, `LICENSES/`, and `sig/`, for the same kind of mention. A change to such a file costs a run of the tier, which is the safe error. It finds too little where code assembles a path from pieces that no string holds, as `Dir.glob` over the repository's root would; no integration test does.

A record of the files a run opens can't prove a path unread, because a skipped test reads nothing: on an x86_64 Linux computer without a runtime, 193 of the tier's 392 tests skipped. As a check of the list, not its proof, none of the list's paths was opened in that run (`atime`, set back on every tracked file before it).

Rejected:

- **A list of the code the tests load,** or of what each test reads: either list falls behind each time a test starts reading another file, which is how #424 happened (`.github/scripts/ruby-pin.sh`, since removed, `runtime/sources.yml`, `docs/reference/`, `mise.toml`, and `.github/workflows/ruby-spec.yml`), and then the check passes a commit that the gate fails, with nothing to say so. A list of paths that tests never read falls behind the other way: a test that starts reading one fails `integration_reads_test.rb` the next time the tests run.
- **Splitting the tier** into the tests that read only code and the tests that read other files: each split needs a list of which test reads what, which falls behind the same way, and more code.
- **Running the tier after the other two lanes:** on Linux the check would take about 70 seconds instead of about 46.
- **Splitting the tier across every processor,** as CI's legs do: it puts a process per processor on the computer a person is typing on. Running one file apart makes the check start two processes of integration tests.
- **A map of which code each test runs, kept in the repository or made by CI:** a map made elsewhere falls behind each commit that reaches trunk after it, and fetching CI's would make the check reach the network. A record kept where the test passed holds for every test it reuses ([Reusing a pass](#reusing-a-pass)).
- **Following each test file's `require`s:** every one reaches all of `lib/` through the test helper, and no `require` shows code a test runs in a child process. (The search above follows them to find reads, not to choose tests.)
- **Running the tests that call a method the change removes or edits:** it chooses tests by reading the diff, and misses every test that reaches the method through other code.

Each integration test file says for itself whether this computer can run it: a test skips with a message that names what is missing, and the skip is how the check learns what it could not run. No list holds what each file needs, so no list can fall behind the files. Two consequences follow. A test that fails for a missing runtime or tool, instead of skipping, fails the check on every computer without it. And the `FLEDGE_REQUIRE_*` variables, which CI sets so that a skip fails, do the same to the check on a computer where someone sets one.

#### Reusing a pass

The check runs an integration test file again only when an input of it changed since the file last passed on this computer (`TestPasses`), as a build tool runs a step again only when its inputs change. Ekstazi chooses Java's tests the same way. Each integration step loads `used_code.rb` into every Ruby it starts, through RUBYOPT, which each `fledge build` a test starts inherits, and its Minitest plugin keys what runs in a test's process to the test's file. The step names the plugin first among the files that `rake test:integration` loads, so nothing the unit tests load changes; a test that runs tests in a child process keeps what they run as its own use, since the plugin keys nothing in a process a test started. For each file whose every test passed or skipped, the check keeps in `tmp/integration-passes.json`:

- each Ruby file of the repository that its processes loaded, with a digest of the file's outline, which is every token outside its methods and the name of each method, and of each method they ran (`SourceDigest`), so an edit inside a method runs only the files that ran it, a method added, removed, or renamed runs every file that loaded its file, and a comment runs none;
- each Ruby file they read as text, by git's object ID, as Fledge reads `native_build/msys2.rb` and `exe/fledge`;
- how many tests the file has, and how many of them skipped for each message, which the plugin in `used_code_tests.rb` notes as each test ends, so that the check prints a reused file's skips as it prints a run file's, after its steps end, and a record without them counts as no pass;
- one digest of every other file the check reads, its rest;
- a digest of the runtimes it took, the Ruby, PATH, and each variable whose name starts with `FLEDGE_`, so that a pass with skips stands only while no `FLEDGE_REQUIRE_*` variable has changed.

A Ruby file that some record shows loaded is code, and the check leaves it out of the rest of each test that didn't load it, so an edit inside one test file's tests runs that file alone, and a test added to it runs every file that ran in the same process. Every other file, such as a fixture, a template, or a script only a shell runs, is in every test's rest, so an edit to it runs every file. The rest of a test that lists a folder that holds a Ruby file keeps all of it, since a file gone from there changes what the test finds. A new file is in every rest.

Ruby splits RUBYOPT at spaces and doesn't read quotes in it, so in a checkout whose path contains a space, the check doesn't record what the tests use, and runs every file.

Coverage of whole files can't narrow anything: every test loads all of `lib/` through `lib/fledge.rb`. Coverage of methods can. On arm64 macOS on 2026-12-17, at 3cec6195, with the default, opt-in, and iOS runtimes, each integration test file ran in a separate process, with every Ruby recording the methods it ran, and none failed. The files took 2,071 seconds together; the 8 that ran a method of `mobile_extensions.rb` took 736 of them, and `built_app_test.rb` (475) and `native_build_test.rb` (246) ran none.

What a record misses, which CI's run of every test after the push catches:

- **A Ruby without the check's RUBYOPT:** a child a test starts with another environment (`unsetenv_others`, or another RUBYOPT), and a runtime's Ruby, which `used_code.rb` leaves alone. A file that only such a child loads is in every rest, since no record shows it loaded. A file that one test loads where the record sees it, and another test only where it doesn't, is missing from the second test's record.
- **A read that `used_code.rb` doesn't wrap:** a shell, `git`, or `tar` reading a Ruby file, or Ruby reading one by a call other than `IO.read`, `binread`, `readlines`, `foreach`, and `open`, and `File.new`, `File.open`, and `Kernel#open`.
- **A tool that changes in place,** such as Xcode, with PATH as it was, and an environment variable that doesn't start with `FLEDGE_`, such as `CC` or `ANDROID_HOME`.
- **What a process keeps from one test for the next:** a test that takes what an earlier test of its process computed and kept, such as an archive that `FakeRuntime.pack` packed once, doesn't run the methods that computed it, so an edit inside one of them runs only the file whose test computed it in the recorded run.
- **A test that passed by chance:** its pass stands until an input changes.

Rejected:

- **The printed lines in the record, instead of the counts and messages:** a reused file would print the wording of whichever check wrote its record.
- **A record of what each test reads, by `atime`:** a lane's reads land on the files every other lane reads at the same time, and the unit tests load all of `lib/`.
- **One record for a file's tests together, from one process per file:** the check would start a Ruby, Bundler, and Fledge for each of about 70 files.
- **crystalball and test_impact:** both select RSpec's examples, and neither sees a child process.

#### Reusing a unit test file's pass

Where Ruby can fork, the check keeps a pass for each unit test file in `tmp/unit-passes.json`, as it keeps one for each integration test file, and runs a unit test file again only when an input of it changed since the file last passed on this computer (`UnitCheck`). On Windows, whose Ruby can't fork, and in a checkout whose path holds a space, the unit lane runs every file through `rake test`.

**Each file runs in a process of its own.** `rake test` runs every file in one process, and a test there can take what a test of another file computed and kept. `FakeRuntime.pack` packs each archive once for every test after it, so the record of the file whose test packed it first would list `Archive.pack`, the records of the others wouldn't, and an edit inside `Archive.pack` would run that one file. `file_forks.rb` loads `test/test_helper.rb`, and with it `lib/`, then forks a process for each file, one after another, which loads the file and runs its tests through Minitest. A record then lists everything its file's tests ran, and what the forking process loaded counts for every file. A file that loads another test file for its classes, as `test_readers_test.rb` does, runs only the classes it defines. On an arm64 Mac at a 1-minute load of 14 to 24 on 2026-12-19, the unit tier took 172.5 seconds forked one file at a time and 173 through `rake test`. On an x86_64 Linux computer at a load under 1 that day, it took 29.1 seconds through `rake test`, 33.4 forked, and 39.7 forked with the record of the code each file used. Reading that record into the passes took 2.1 seconds, and choosing the files with nothing changed 1.8. Every unit test loads all of `lib/`, so the whole tier runs again after any change to a file that isn't code, or to a Ruby file outside its methods; an edit inside a method runs the files that ran it.

On 2026-12-19, `bin/check` after an edit inside `Fledge::MobileExtensions.rake?`, with every pass recorded and no runtime, ran 44 of the 211 unit test files on an x86_64 Linux computer at a load under 2, in 18 seconds where the whole tier had taken 30, and the check took 24 and 25 seconds where it had taken 33 and 34. On an arm64 Mac at a 1-minute load of 12 to 31, it ran 45 files in 75 and 95 seconds where the whole tier had taken 156 and 129, and the check took 84 and 105 seconds where it had taken 162 and 134. Two of the files ran the edited method; the others are tests held to every file (below), 8 that list a folder holding Ruby and 32 that start git or a script in the repository.

**What a unit test's record misses,** of the list above:

- **A read that `used_code.rb` doesn't wrap** happens in unit tests: `line_endings_test.rb` has git read every file's bytes (`git ls-files --eol`), and `ruby_warnings_test.rb` has Ruby compile every file of `tasks/` without loading it. So a unit test whose processes listed a folder of the repository that holds a Ruby file, or started a process in the repository or named a path in it to one, keeps every file in its rest, code included, and any change runs it. A process started in another folder, about other files, doesn't count, or every test that runs git in a repository of its own, or `tar` on a fake runtime, would. Neither does the Ruby the record is for, started with the record's variables, which writes down what it loads, reads, lists, and starts itself, under the same test. `File.new` and `Kernel#open` count as reads, as IO's methods do. Ruby reading in C a file whose folder the test didn't list, through `Prism.parse_file`, `RubyVM::InstructionSequence.compile_file`, or `IO.sysopen`, goes unseen; no unit test does that.
- **A Ruby without the check's RUBYOPT:** a unit test that starts one, such as `time_zones_test.rb`, which runs a fixture's `main.rb` with `unsetenv_others`, runs data or a copy it read, which its record lists. Such a Ruby given a path in the repository counts as a process about the repository. One that reaches the repository's code through a variable it inherits goes unseen.
- **What a process keeps from one test for the next** stays within a file, and the file's record lists what each of its tests ran.
- **A tool that changes in place**, and a variable whose name doesn't start with `FLEDGE_`, go unseen as they do for the integration tests. Neither is a change a push makes.
- **A test that passed by chance:** its pass stands until an input changes.
- **git's history:** a test that has git read the repository's commits, and not its files, sees what no rest holds; the unit tests read the history only of repositories they make.

Unit tests also read files that no integration test reads, such as `.config/workflow-pins.yml`, so the record of the unit tests' passes counts those files in every test's rest. `test/integration/unit_check_test.rb` holds the check to all of this: in a repository of its own, whose tests reach their code through a cache, data, git, and Ruby compiling a folder, every file whose tests fail after a change is a file the check runs again.

**What Bundler does as it sets up a process counts for no test.** `bundle exec` has every Ruby it starts load `bundler/setup`, which reads `Gemfile`, `Gemfile.lock`, and `fledge.gemspec`, finds the gemspecs and the folders of manual pages by their names, and runs the gemspec, which lists the gem's files with `git ls-files` in the repository. Without this, every test would count as one that listed the repository and started a process in it. The files it reads are in every test's rest, and a file added to the repository or removed from it already runs every test that could find it.

**What the check can't see:** a test that leaves state in its process for another file's tests. `rake test`, which CI runs after the push, runs every file in one process in a random order, so a change that makes one file's tests leave behind what breaks another file's fails the gate and passes the check.

Rejected:

- **The integration tests' record over `rake test`'s one process,** which a spike tried: it reuses a pass that an edit inside a method that fills a cache, such as `Archive.pack`, made wrong, and it leaves out of each rest the files that unit tests read and integration tests don't. It also took 53 to 65 seconds to choose the files and 91 to 105 to record them on a loaded arm64 Mac, since each record's rest gathered every record's code anew and each Ruby file's methods took a pass over all of its tokens each.
- **A process started anew for each file:** Ruby, Bundler, and Fledge would load once for each of 211 files.
- **Clearing the caches between files:** a list of the caches falls behind each time `lib/` or a test adds one, and the check then passes a push that the gate fails.
- **Holding each file to everything its process ran before it:** a file would run again after an edit inside any method that a file before it ran, and the last file after an edit inside any method at all.
- **Holding to every file a test that starts any process:** a run of the unit tier starts git 1,102 times and `tar` about 1,000 times (issue 435), and every test that starts one would run again after every change.
- **The unit tests in several processes** (issue 435): the loaded Mac has no idle processors for them.
- **A part of the record for each test,** as the integration step first wrote: for the unit tier it took 5,345 parts and 63 MB, and 9 seconds of a 56-second run on x86_64 Linux. A pass is kept for a file, so a part for each file holds all the record needs.
- **Leaving out only what the forking process lists and starts:** each Ruby a test starts under `bundle exec` sets up Bundler too, and the test would count as one that started git in the repository.
- **Leaving out every listing and start with Bundler's code on the stack:** a test that has Bundler run a command, as `Bundler.with_unbundled_env { system(...) }` does, would go unseen.
- **Keeping in a test's rest only the data it read:** `File.exist?` and `File.size` read what a file is without opening it, so a test's verdict can rest on a file no record shows it read.

### Which runtimes the check's integration tests take

Git ignores `tmp/`, so a runtime that an earlier commit's build left in `tmp/runtime` stays through a checkout of another commit and through `git clean -fd`, and an integration test that took it would pass or fail by that build. The check takes a runtime only when the key its build recorded (`RuntimeBuilder::Key`) matches the checkout's files in every input that comes from them: the pins, the rest of `runtime/`, the build tasks, and the code of `lib/` they load. It names each other runtime it leaves out, and the tests that need one skip. The integration steps get `FLEDGE_RUNTIME_DIR` set to a folder in `tmp/` that holds a hard link to each runtime the check takes, and the check removes the folder when it ends. That folder takes the place of any `FLEDGE_RUNTIME_DIR` the person running the check has set, since a folder they named holds runtimes the check can't trace to the checkout either.

The key's build and toolchain stay out of the comparison, because they describe the computer that built the runtime. A glibc Linux runtime builds in the manylinux image, so its key lists the version of that image's compiler, which the computer running the check doesn't have.

Rejected:

- **Building the runtime in the check,** as `RuntimeBuilder#call` would when the key differs: a build takes minutes and downloads about a hundred megabytes, so every push after a change to the runtime's inputs would wait for one.
- **Failing the check** when `tmp/runtime` holds a runtime built from other files: a push would still be refused for a runtime it didn't build, until someone built or deleted it.
- **Deleting that runtime:** a check would delete files a person built, and a runtime that matches another commit's files, such as a branch the person goes back to, would have to be built again.
- **Recording the commit a runtime was built at, and comparing it with HEAD:** every commit has a new hash, so a commit that changes only the documentation would leave out a runtime that its files still match.
- **Comparing the whole key,** build and toolchain included: on Linux the image's toolchain isn't the computer's, so the check would leave out every glibc runtime built there.
- **Comparing the key in each test:** 19 integration test files read `tmp/runtime`, and each would repeat the comparison.
- **Copies in the folder:** each check would copy every runtime archive, 24 to 50 MB each in v0.29.0's release. A hard link works only within one file system, so the folder is in `tmp/`, beside `tmp/runtime`.
- **An empty `FLEDGE_RUNTIME_DIR`** whenever any runtime in `tmp/runtime` is left out: after `rake runtime` builds a platform's default runtime again, its opt-in runtime is still built from the old files, and the check would leave out both.

### Running pym

pym's release is a gem for each platform, which carries the Ruby that pym runs on, in an app Fledge built. `pym.rb` unpacks the gem under `tmp/pym`, in a folder named for its SHA-256, and starts its executable with the Ruby `mise.toml` pins, outside Bundler's environment, so that pym sets up Fledge's bundle as it does any project's. `gem install` would write into the pinned Ruby's gems, which every workspace on a computer shares. pym's releases have no gem for an Intel Mac, where `FLEDGE_PYM` is empty and `pym.rb` says so.

- **The tests get back the PATH that started pym.** Fledge's launcher puts an app's Ruby first on PATH (`runtime/launcher/bundler.c`), and pym hands that PATH to the processes that run the tests. Under it, a test that runs `ruby` or `bundle` by name, or restores the environment from before Bundler, started pym's Ruby: in pym 0.1.6's run of the tests on the unchanged code, on x86_64 Linux on 2026-12-16, `ParityTest` failed every time, and `WorkflowInstalledTest` on one computer of two. `pym.rb` passes the PATH as `FLEDGE_TESTS_PATH`, and `test/test_helper.rb` sets PATH and Bundler's recorded PATH from it. With that, the 2,116 unit tests passed.
- **The misses come from the clear-text log.** pym doesn't write its JSON log for a run that stops after the tests' first run (`--green-rabbit-test-only`), and lists the changes no test runs in its clear-text log in the form it gives a full run's misses, which its documentation describes. One reader serves both kinds of run.
- **Each test starts in a scratch folder.** pym builds its changes into a copy of the code in a temporary folder, and runs the tests with the checkout as the working directory. A change to `Archive.unpack` that dropped tar's `-C` made tar extract an app's folder there, and on x86_64 Linux on 2026-12-17 `rake misses` left `Spiel-x86_64-linux/` untracked in the checkout (#492), which the pre-push hook refuses. `ScratchWorkingDirectory` in `test/test_helper.rb` enters an empty folder before each test and deletes it afterward, so a relative path lands there. A test that reads the checkout by a relative path enters it first, as `test/test_task_test.rb` does.
- **One unpacking at a time.** `rake misses` and CI's step verify the first files while the green rabbit test runs over all of `lib/` in a thread, and both ask the one `Pym::Tool` for its command. On a checkout with no `tmp/pym` yet, two unpackings removed each other's `.partial` folder, and `Gem::Package` refused with "installing into parent path" (trunk's CI run of 1bab4723, x86_64 Linux). `Tool` unpacks under a mutex. On arm64 macOS on 2026-12-17, in a fresh workspace at fdcbb21d, the race ended in `Errno::ENOENT` from `File.rename` in the green rabbit test's thread instead. `rake misses` raised it only after it had verified the files the push touches, since `Check#chosen` reads the thread's result then. At 80f00d50, a run in a fresh workspace went past that point, to the files the green rabbit test chooses, until its 55-minute time limit ended it.
- **The unit tier alone.** pym's default patterns take every `*_test.rb` under `test/`, the integration tier's and the fixtures' with them.

### What lib/'s tests miss

`misses.rb` holds each file of `lib/` to `test/misses.yml`, the record of what the unit tests miss there, as pym finds it. A miss is a change pym makes that no test runs (NoControls) or that every test running it passes (FalselyAccepted); CONTRIBUTING.md's 100% is a file whose entry lists none. `rake misses` runs the check on the commits since the base and the working tree, as CI does but without static changes ("What `rake misses` leaves out"), and writes the record; a step of `ci.yml`'s x86_64 Linux leg runs it on each push, held to the record at the commit of trunk's newest green run, the plan's base, and `.github/workflows/misses.yml` on every file of `lib/` each day, held to the record at trunk's tip.

**What a file's entry holds.** Each miss as `[status, construct, code, change]`: the first line pym shows of the code and of its change, and no line number, so that an edit above a miss leaves its entry alone. Two misses of one file can share that form, and the entry lists it twice. The entry also lists the test files whose tests run the file's code, from pym's JSON log, which is how a change to a test file finds the files it can reach. A static change runs through every test, so the list leaves static changes out, or every file would list every test file. Under `static`, the entry lists the misses in static code again, so that CI's step can tell the person whose push changed one to run the check with static changes ("What `rake misses` leaves out"). Under `unsure`, it lists each change whose tests end in `Timeout` or `RuntimeError` even with longer time limits, such as a change that never ends, by its construct and the first line of its code and of its change ("A busy computer can end a change with `Timeout`").

**What fails.**

- A file with more misses than the record at the base gives it. The base is the commit the push is compared with, never the record the push brings, so raising the record in the same push changes nothing. The message gives each miss the base's entry lacks, with its line. A file the base lacks is new, and has none.
- A file whose misses aren't what pym measured, though no worse: one that improved, or one whose misses changed for as many others. `rake misses` writes it, and it goes in the same push. The message lists the misses and test files that differ, so a person can read what CI's runner measured without that runner. A difference in the test files alone fails nothing: the list chooses the tests that verify a file, and a file that shows more misses under them is verified again with every unit test, so a stale list can cost time and can't pass a miss. A difference in the changes listed under `unsure` alone fails nothing either.
- An entry for a file gone from `lib/`.

The count, and not the list, is what can't grow: renaming a variable on a line that holds a miss replaces that miss with another, which is no worse, and the entry follows.

**Which files a push can have made worse.** pym runs the tests once over every file of `lib/` (`--green-rabbit-test-only`), which takes as long as the unit tier, about 40 seconds, and finds every change no test runs, in every file. The check verifies in full the files that:

- the push changes;
- the push changes the entry of;
- a test file the push changes reaches, by the base's record;
- show other changes that no test runs than the base's record lists, in either direction.

The first three need nothing from that first run: the third comes from the base's record. `rake misses` verifies them while that run goes on (`Check#phases`), and the fourth once it has ended. CI's step verifies the first two while it goes on (`Check#chosen`) and the rest after it, surest first, so that its budget, `Misses::Budget`, skips the files only a changed test file reaches before those whose unrun code moved. That first run is one process, and the verifications take the other processors.

A full verification with every unit test runs each change through the tests that run its code, and each static change (one in code that runs as its file loads, such as a constant) through all 2,116 unit tests in a fresh process. On x86_64 Linux on 2026-12-16, with pym 0.1.6, a static change took 30 to 65 seconds and any other change under 2, and all of `lib/` took about 43,000 CPU-seconds in 15 processes at once, so a full check of every push would take each push hours of runners. The step runs pym with a process for each of the runner's CPUs, late in the leg, after the steps whose output another leg waits for, so only this leg grows. A run of `ci.yml` holds one job for each kind of runner (issue 307, requirement 1), since every setdef repository shares the Free plan's 20 concurrent jobs, so the files can't be spread over runners of their own. The step has a fixed budget instead, `Misses::Budget`: in each of trunk's 25 green runs before 2026-12-16 the slowest leg, arm64 macOS each time, finished 26 to 66 minutes after the x86_64 Linux leg, so 20 minutes of the step keep the leg within it. Within the budget pym verifies one file at a time, surest first: the files the push changes, those whose entry it changes, those whose unrun code moved, then those only a changed test file reaches (`Selection#prioritized`). It starts a file only while its guessed time, 45 seconds plus 1.5 for each line, fits what is left, and stops a verification still running when the budget ends. On `ubuntu-24.04` on 2026-12-16, the tests' first run over all of `lib/` took 55 seconds, `runtimes.rb` (416 lines) 118, and `linkage.rb` (555 lines, with 59 static changes) 826: a file's time follows its static changes more than its lines, so the guess takes the heaviest rate measured, and skips a file that would have fitted rather than start one the budget stops. Each file it skips, the step's summary names, and `misses.yml` verifies it that day; the step never fails for want of time. A push that changes nothing pym reads (`Misses::MEASURED`) runs no pym.

**Which tests verify a file.** Only a test that runs a change's code can reject it, and a file's entry lists the test files whose tests run its code. `rake misses` and the push's step verify each file in a separate run of pym, with the test files of its entry at the base, those of the entry of each file of `lib/` the push changes, whose code can now lead a test into this one's, and the unit test files the push changes (`Misses::Controls`). A static change is the exception: it runs as its file loads, so any test can reject it, and the entry doesn't list the test files that do. A file with more misses under those test files than the base's record gives it is verified again with every unit test, and that result stands; a file with no more is no worse under every unit test, since more tests can only reject more. A push that changes anything else a test reads, such as a test helper, a fixture, `Gemfile.lock`, or a template in `lib/`, can change what any test runs, so the check then verifies each file with every unit test, as it does a file left with none of those test files. On a 16-CPU x86_64 Linux computer on 2026-12-17, with pym 0.2.1 in 15 processes, `runtime_contents.rb` took 173 seconds with every unit test and 64 with its entry's 8 test files, `platform.rb` 82 and 39, and `sbom.rb` 41 and 8; every change got the same status both ways, and each static change that a test rejected, one of the entry's test files rejected.

**What `rake misses` leaves out.** Static changes. Each takes a process of its own that loads every unit test, so `rake misses` gives pym `--ignore-static` (`Misses::Check`, `without_static: true`), and CI's step and the daily run, which don't, hold static changes to the record after the push. A push that adds a static miss fails only in CI's step, which gives the miss's line. A push that removes one fails only there too, and the step says to run `rake "misses[,static]"`, the check with static changes, before the next push. pym's JSON log of a run with `--ignore-static` lists each static change with the status `Ignored`, its place, and its replacement, from which `Pym::Report` shows the change as the clear-text log would. `rake misses` keeps each miss of the base that is one of those changes, and lists it under `static` (`Entry#with_left_out`). On 2026-12-19, in 25 runs over the 9 files that a comment in `runtime_contents_test.rb` reaches, on two x86_64 Linux computers with pym 0.2.7, `Pym::Report` showed each of 4,004 misses as the clear-text log did, and each of the 27 misses of the base that the runs lacked in 6 of those files was a change pym had left out.

On a 24-thread x86_64 Linux computer on 2026-12-19, with pym 0.2.7 over every unit test, a verification of one file took 32 seconds with neither `--ignore-static` nor `--max-test-runner-reuse 20`, 29 with `--ignore-static`, and 28 with both for `sbom.rb`; 55, 34, and 33 for `platform.rb`; 107, 43, and 42 for `runtime_contents.rb`; and 60, 31, and 30 for `run_paths.rb`. In those four files, `--ignore-static` left each file's other misses as they were, and `--max-test-runner-reuse` saved a second or less, so the time saved is the static changes'. `lib/fledge/entry.rb` showed 8 to 10 misses in ten runs, with each combination of the options, and 4 in an eleventh that shared the computer with another run, so no difference in its count between the options can be told from the difference between two runs of one.

**Several files at a time.** `rake misses` verifies the files of each set four at a time (`Check::AT_ONCE`), in lanes (`Misses::Lanes`). A verification runs its tests once, in one process, before it runs any change, and runs its last changes in fewer processes than it has, so verifications one after another left 71 to 76% of a 24-thread computer's processors idle on average. Each lane takes the next file, the longest first, until none is left, and starts pym with its share of the processes that one verification runs by default (`Misses.shares`): together the lanes run as many as one verification did, beside the tests' first run over all of `lib/`. pym writes its JSON log to `reports/mutation/mutation.json` in the folder it starts in, and runs the tests there, so each lane starts pym in a copy of the checkout under `tmp/misses/` (`Misses::Copy`): the files git lists in the working tree, as they are there, `.bundle`, and a `.git` file with the path of the checkout's repository. CI's step verifies one file at a time, since its budget starts, skips, and stops each file's verification on its own.

On a 24-thread x86_64 Linux computer on 2026-12-19, with pym 0.2.7, `rake misses` for a comment added to `runtime_contents_test.rb`, which reaches 9 files, took 66 to 69 seconds in seven runs of nine, and 77 and 86 in the other two, where the same check with one file after another took 137 to 157 there; for a comment added to `runtime_contents.rb`, it took 48 to 49 seconds. There the tests' first run over all of `lib/` sets the time: in the runs of four lanes before the design was built, it took 62 to 65 seconds beside them, and they ended 4 to 7 seconds after it. On a 16-thread x86_64 Linux computer (WSL2) the same day, the check took 103 to 133 seconds in three runs, against 225 to 235 with one file after another, and kept 66 to 72% of the computer's processors busy on average.

Each of the 9 files had the same misses in 20 of 21 runs of lanes, those of two and three lanes among them, as in 15 of 18 runs one after another. In the other four, one of lanes and three one after another, one to three files showed fewer misses, `runtime_contents.rb` or `entry.rb` among them. Those runs didn't keep their logs; in later runs that kept them, each miss a file lost had got `Timeout` ("A busy computer can end a change with `Timeout`").

A copy holds only what git lists. A unit test that reads a file git ignores, such as a build's output, fails in a copy, so pym's first run of the tests fails there, and `rake misses` stops with pym's message; on an x86_64 Linux computer on 2026-12-19, every unit test passed in a copy. A test that writes to the checkout's repository with git writes to it from a copy too.

**A busy computer can end a change with `Timeout`.** pym gives each change a time limit of 1.5 times what its tests took in the green rabbit test, which runs alone, plus 5 seconds and what that run took outside its tests. It runs many changes at once, which slows each, and a change past its limit gets `Timeout`, which counts as detected (pym's reference, "Timeout" and "timeout-ms"). On a 24-thread x86_64 Linux computer on 2026-12-19, with pym 0.2.7, `runtime_contents.rb`'s changes whose tests took 5.2 to 5.7 seconds in nine verifications one file at a time got `Timeout` at their 8.5-second limit in a tenth, in which the computer's load rose from 11 to 21 and the median change took three times as long: 52 changes, 21 of them misses in the other nine. With eight more busy processes there, one of eight runs of lanes lost 4 of that file's misses the same way. A change that never ends gets `Timeout` too: in a verification of every file of `lib/` on that computer, 51 changes in 16 files did, none of them a miss of the record.

So a change that a run ends with `Timeout`, or `RuntimeError` (its process ended before its tests did), is in doubt, unless the base's entry lists it under `unsure`. The check verifies the files that have such a change again, in one run, with five times the green rabbit test's time and 30 seconds more (`Pym::Verification::LONGER_LIMITS`), and takes each doubted change's status from that run (`Check#settled`, `Entry#with_settled`): a miss there is a miss, and a change that run ends unsure too goes under `unsure`, so that the next check doesn't run it again. A file's run with its controls is settled before its count is held to the base's ("Which tests verify a file"), since a change a busy computer ends with `Timeout` there can be a miss that only another test file rejects. A change that never ends runs past any limit, and one that a test rejects is rejected however long it runs. `rake misses`, CI's step, and `misses.yml`'s daily run settle every run of pym this way, the daily run a group of files at a time (`Check#judge`), so each judges a change by its status at the longer limits, whatever the load of the computer it runs on. A change that a push adds, which a busy computer ends with `Timeout` though its tests pass it, fails `rake misses` as it fails CI's step; a change whose tests pass it, and that a push slows past the default limit, is missed in both; and a miss of the record that a busy runner ends with `Timeout` stays a miss in the daily run.

On the 24-thread computer, with eight more busy processes, in one of ten runs of lanes for the 9 files above, the first run of `runtime_contents.rb` gave 7 changes `Timeout` and lost 2 misses. In the run with longer limits, every change ended before its limit, both misses were found, and the run took 73 seconds, so that check took 188 seconds, against 102 to 115 for the other nine. Each of the ten wrote the record as it was. Of 25 runs on those two computers without the added processes, the one in which the load rose from 11 to 21 would have verified `runtime_contents.rb` a second time, and the other 24 wouldn't have verified any file again. On a 16-thread x86_64 Linux computer (WSL2) on 2026-12-19, with pym 0.2.7, one run with longer limits over the 16 files whose 51 changes got `Timeout` in the verification of every file of `lib/` gave 49 of those changes `Timeout` again, at limits of 30 to 69 seconds, and found each file's misses as the record lists them. Those changes ran past the longer limits, as a change that never ends does, and they are what `unsure` is for: without the list, each check of a push that reaches one of those files would verify it twice, `phone_run.rb` with nine changes that each take 30 seconds there. On a 24-thread x86_64 Linux computer the same day, the check for a test of `runtime_contents.rb` with one assertion taken out, which reaches 9 files, failed `runtime_contents.rb` with 61 misses where the record allows 59, and wrote the same record, both with pym's limits and with the first run of each file limited to pym's overhead alone, as on a computer too busy to finish any change in time (247 and 187 seconds).

What this can't see: a computer busy enough to slow a change past the longer limits too; and a change the base lists under `unsure` that a push makes end, slowly enough that a busy computer still ends it with `Timeout` where another finds it missed. A file's list fills when `rake misses` verifies the file; until then, each check that verifies it runs its changes that never end a second time.

Rejected:

- **Keeping such a miss without a second run:** a change that a push's tests make run forever is detected in CI's step, and `rake misses` would write it as a miss at every run. `lib/` has more than 20 loops.
- **Doubting only the misses of the base,** as the check did before: a change that a push adds, or one it slows past the default limit, then counted as detected on a busy computer and as missed on another, so `rake misses` could pass a push that CI's step failed.
- **Verifying again a file with any change past its limit,** with no list of the changes that never end: 16 files would run twice on every push that reaches them, for the 49 changes above.
- **Counting a change that ends with `Timeout` as missed:** a busy computer also ends changes that a test rejects, which would then count as new misses.
- **Verifying again any file that finds fewer misses than the base:** it runs again for each miss a push's tests do reject, and at the same limits a computer busy enough to end a change once can end it again.
- **Longer limits for every verification,** CI's step and the daily run included: each check would judge every change as it does now, and each change that never ends would take 30 seconds or more in every run that reaches its file.
- **Holding each entry's `unsure` list to what a check measures,** as its misses are held: the list only spares a check a second run, and the daily run would fail for each of the 16 files until `rake misses` had verified it.
- **Fewer processes at once:** each verification would take longer; one process each made the 9 files take 301 and 312 seconds on the 16-thread computer.
- **Asking pym to run a change past its limit again before it gives `Timeout`:** pym's reference says a `Timeout` from a change's one run is final, and that a busy machine causes it, which is pym working as it says. pym 0.2.7 can't verify some changes of a file without the rest either (`scope` takes files), so the second run verifies whole files.

**A run of many files at once finds fewer misses.** On 2026-12-19 a run of pym 0.2.7 over every file of `lib/` found 20 misses in `runtime_contents.rb`, where a run of the file alone found 49, and the record it wrote listed 302 fewer misses than the record before it. pym's reference says that red rabbits that run at once slow each other, and that one whose tests run past their time limit gets `Timeout`, which counts as detected. The record is measured in the groups `misses.yml` uses (`Misses.shards`, 2,500 lines), never in one run of everything.

What that choice can't see: a change to one file that leaves a test unable to tell when another file is wrong, when the other file's code still runs; and a change to a test helper, which reaches every file. Verifying a file with fewer test files than every unit test adds two: a static change that only a test file outside them rejects, in a file whose count of misses stays the same because it lost another miss in the same push; and a test file outside them that starts running the file's code through code that runs as another file loads. In each, the check writes into the record a miss that every unit test rejects. `misses.yml` verifies every file each day, in groups of 2,500 lines, two groups at a time at most, and fails for any file that differs from the record, worse or better. The limit keeps the daily run from taking the runners other setdef repositories' runs wait for, out of the Free plan's 20; at two at once, all of `lib/` takes a few hours, which a daily run has.

**A day's run starts even when GitHub's schedule doesn't.** GitHub listed `misses.yml` as active from 2026-12-15 and started no run of its schedule through 2026-12-17, and in December 2026 started other scheduled workflows of this repository late or not at all (issue 490). A file that no push reaches is verified only by this run, so a missing run leaves a file's drift unseen. `misses-watch.yml` runs each time a run of CI on `trunk` ends, and each hour. `.github/scripts/misses-watch.sh` reads the time of day from `misses.yml`'s schedule and, 3 hours after the latest such time, starts `misses.yml` with `workflow_dispatch`, which the workflow's token may start, unless a run of any kind started since that time or one is still under way. The 3 hours give GitHub's schedule time to start the day's run, so two runs seldom start for one day. Each such start leaves a warning on the watch's run, so a day that GitHub's schedule missed shows there.

**A test that skips isn't a control.** pym leaves a skipped test out of the tests that run a file's code, even when the test's assertions ran before its `skip`. A file's misses then depend on which tools are installed where pym ran. `test/desktop_entry_test.rb` asserted what a desktop entry holds for folders, then skipped when `desktop-file-validate` wasn't installed. The x86_64 Linux leg's check has no such tool, so pym found three changes at line 119 of `desktop_entry.rb` that no test runs, and five more that the other tests accepted, which the computers that measured the record, with the tool, didn't. On arm64 macOS on 2026-12-16, pym 0.1.6's first run over that file found three `NoControls` without the tool and none with a stub of it first on PATH. A check of an optional tool is a test of its own, so that the tests that say what the code does never skip and the record is the same wherever the tool is or isn't. A skip for a system (`long_path_test.rb`'s Windows-only 8.3 names) is another matter: the record is of the systems the check runs on, and CONTRIBUTING.md has such a test pass the system in. The record is measured with the tools of the x86_64 Linux leg, so `misses.yml` sets up every tool `mise.toml` pins for Linux, the Ruby among them (`.github/actions/misses-setup`), llvm-mingw among them, whose bin folder mise sets `FLEDGE_LLVM` to. On 2026-12-17 its run installed only Ruby and pym, `FLEDGE_LLVM` was empty, the tests of compiled files skipped, and `binary.rb`, `shipped_libraries.rb`, `linkage.rb`, and `objdump.rb` measured about twice their record, mostly `NoControls` (issue 503). A tool added to `mise.toml` reaches the leg and the daily run alike, so no second list of tools needs keeping.

**A test can't leave an order to the file system.** `Dir.children`, and `tar` given a folder, list it in the order the file system gives, and Linux can give one folder's entries in opposite orders on two computers' ext4 disks. A change that only the other order shows is then a miss on one computer and caught on the other. On 2026-12-17, with pym 0.1.6, `runtime_contents.rb`'s `description = name if true` passed the tests on the x86_64 Linux computer whose `tar` put `RUBY_DESCRIPTION` last in the test's archive, and failed them on the one that put it first. A test that needs an order sets it: `assembly_test.rb` lists the folder backwards, and `runtime_contents_test.rb` gives `tar` the folder's entries one by one, in the order it needs.

**A test can't leave Bundler's root to the folders above it.** With BUNDLE_GEMFILE unset, Bundler takes for its root the nearest folder, from the working folder up, that holds a Gemfile or a `.bundle` folder other than HOME's. A test that runs Bundler in a temporary folder then gets whatever lies above that folder on the computer that runs it. On 2026-12-17, pym 0.2.1's change of `app.rb`'s `ENV.fetch("BUNDLE_GEMFILE", nil)` to `ENV.fetch("", nil)` unset BUNDLE_GEMFILE once `app.rb` had read a gemspec, and `build_from_test.rb`'s tests then raised `Bundler::GemfileNotFound` on macOS, where nothing above the temporary folder counted, and passed on an x86_64 Linux computer whose temporary folder had a `.bundle` folder above it, outside HOME. CI's runner rejected the change, and two x86_64 Linux computers measured it as a miss. A test that depends on BUNDLE_GEMFILE checks it: `app_test.rb` checks the variable after `App.at`.

**At a base from before the record existed,** the check holds the push to the record it brings, since the base has none to hold it to.

**A test can't start `bundle` from the environment pym gives it.** pym sets up Fledge's bundle in the process that forks the tests, with the Bundler in the Ruby's standard library, and Bundler then sets `RUBYOPT=-r<standard library>/bundler/setup` and `BUNDLER_VERSION` for every process the tests start. A `bundle` started from there activates the Bundler gem of that version. When the Ruby has that version both as its default gem and as an installed gem, the installed gem's files are a second copy of the standard library's, both copies load Thor's `Command`, and the second load raises "superclass mismatch for class Command". On 2026-12-19, on x86_64 Linux with Ruby 4.1.0-preview2, `ParityTest#test_the_rake_task_passes_the_kind_of_runtime_to_the_check` (which ran `bundle exec rake`) failed that way under pym and passed run alone, in a Ruby with Bundler 4.1.1 as its default gem and as an installed gem (and 4.1.2 and 4.0.22 installed). In a Ruby with 4.1.1 as its default gem only (and 4.1.2, 4.0.22, and 4.0.20 installed), it passed under pym too (issue 523). The test now loads `tasks/parity.rake` into a Rake application of its own and reads the command the task would run, as `test_task_test.rb` does; `runtime_builder_test.rb` tests the refusal that command leads to.

**A test that fails at random fails the check.** A static change runs through all of the unit tests, many processes at once, so a test that fails under load marks it detected, and its file shows as one that improved. On 2026-12-16 one of two verifications of `mac_signing.rb` found one miss fewer than the other, because `GemMirrorTest` lost its port to another process. Fix such a test, as CONTRIBUTING.md says; the record is right as it stands.

Rejected:

- **Line and branch coverage** (Ruby's `Coverage`, SimpleCov): it finds the code no test runs, and not the code whose tests pass whatever it does, which issue 192 counts as untested too.
- **A miss rate for each file:** adding tested code lowers a rate while the misses stay, so a file could gain untested code and pass.
- **pym's `--andon`:** one rate for the whole run, and none for a file.
- **Line numbers in the entries:** every edit above a miss would rewrite the entry, and two pushes that edit one file would clash in the record.
- **`# pym permit` comments for each miss:** pym then counts a miss as excused, which is for a change no test can reject, and the distance to 100% would vanish from the count.
- **Verifying all of `lib/` on each push:** about 43,000 CPU-seconds, hours on the leg's runner.
- **Jobs of their own beside the legs,** a group of files on each runner: a run would hold more runners than one for each kind, and more the more files a push reaches.
- **No budget, or a longer one:** a push that reaches many files would hold the leg for hours, or fail the step and turn trunk red for a push nothing is wrong with.
- **Leaving out the files only a changed test file reaches:** the budget has room for them on most pushes, and they are where a weakened test shows.
- **pym's `incremental`:** pym 0.2.7 reuses a stored result only while the files the tests loaded, every file of `lib/` among them, the options, `concurrency` among them, and the Ruby and its path are as they were when it stored the result; after a change to test files alone, it reuses the results of the changes whose tests are all in test files that didn't change (its documentation, "About reusing stored results"). The results would have to come from an earlier verification with the same Ruby at the same path, and the first `rake misses` after a rebase onto a `trunk` that changed any file of `lib/` has none to reuse.
- **One file after another,** as `rake misses` did before: 137 to 157 seconds on the 24-thread computer for the 9 files a comment in `runtime_contents_test.rb` reaches, and 203 to 235 on the 16-thread one, where the 9 verifications took 161 seconds in two runs, 5 to 33 a file.
- **One run of pym for all the files a push reaches, with all their test files:** on the 24-thread computer, three runs of the 9 files took 65, 89, and 67 seconds, and in two of them changes that the tests accept got `Timeout`, which counts as detected: `archive.rb` showed 49 misses where the runs one file at a time found 64, `command.rb` 12 against 21, `entry.rb` 6 against 10, and `license_policy.rb` 2 and 4 against 5.
- **Every file at once, with the processes shared equally:** each of the 9 files had one process on the 16-thread computer, and `runtime_contents.rb` took 251 to 260 seconds with one, against 33 with 15, so the check took 301 and 312 seconds.
- **Every file at once, each with every processor:** with 23 processes each on the 24-thread computer, and `--max-test-runner-reuse 20`, which `rake misses` gave pym then, changes got `Timeout`, and the counts fell, by different amounts in each of three runs.
- **Two or three files at a time:** 78 to 80 and 74 to 75 seconds on the 24-thread computer, against 67 to 71 for four in runs beside them.
- **Listing in each entry the test file that rejected each static change:** each static change would run through a test file that rejects it, and a change to that test file would select the file. But every entry whose static changes a test file outside its list rejects would change, and the daily run would fail for each until a verification of all of `lib/` with every unit test, about 43,000 CPU-seconds, wrote the record again.
- **Leaving static changes out of CI's step and the daily run too:** nothing would hold them to the record.
- **Keeping the misses that an entry lists under `static`,** as `rake misses` did before: the runs that wrote the lists didn't find every static miss, and a miss the list lacked left the record. On 2026-12-19, cb92c8d7 recorded `app.rb`, `config/libraries.rb`, `config/linux.rb`, and `config/windows.rb` without 19 static misses, none of them on a list, and CI's step then failed on three of those files (run 50506217956). The 9 files above had 27 static misses, and their lists had 7.
- **Completing the static lists:** it takes a run of every static change in `lib/`, about 43,000 CPU-seconds, and a list stays complete only while every run that writes it finds every static miss.
- **Reusing test processes (`--max-test-runner-reuse 20`) in a file's first verification:** it saved a second or less in the four files above, and pym's reference says a change can get another status than in a process of its own. A first verification could then stand only when it finds the misses the record lists. On a 24-thread x86_64 Linux computer on 2026-12-19, at 4aab42e6, 6 of 9 files differed from the record in that verification and ran a second pass with every unit test, each taking 29 to 44 seconds. Four found fewer misses than the record, which lagged. `command.rb` found 19 where the record lists 21, and `entry.rb` 9 where it lists 10.
- **Verifying every file of `lib/` in one run to write the record:** see "A run of many files at once finds fewer misses".
- **Verifying only the changes on the lines a push changes:** pym 0.2.1 verifies whole files, and a change to one line can change what the tests do to the code of another.
- **A second trigger in `misses.yml` itself, when a run of CI ends:** each run of CI would start a run of `misses.yml` that finds a day's run done and ends, and a run that waits in the `Misses` concurrency group replaces the scheduled one that waits there.
- **Dropping `misses.yml`'s schedule for the watch alone:** the schedule starts the run at a fixed time on the days GitHub keeps it, and keeping it costs a second run only when GitHub starts the schedule more than 3 hours late.
- **Noticing a missed day without starting a run:** the file left unverified stays unverified until someone acts, which the requirement that the check runs every day doesn't allow.

## Planning a run of CI

A run of `ci.yml` plans every leg in one job on Linux, then runs one job on each of five kinds of runner, one matrix. A leg with nothing to do runs on Linux instead of on its own kind of runner, since all it does is hand on the runtimes earlier runs built. GitHub chooses a job's runner before the job's steps run, so the planning is a separate job.

| File | Role |
| - | - |
| `ci_plan.rb` | what a leg checks: on every push, the gate and the most used platforms' tests; on a releasing run, or one that moves the Ruby Fledge releases with, the rest; the apps whose files changed, of those a step builds; Fledge built as an app, on a releasing run's working legs and on every leg of a run whose files state the release's version; and nothing whose files are as they were in a run where it passed, naming that run; and which legs have nothing to do |
| `plan_base.rb` | the two commits the plan compares a run's with: the one whose changes since the run checks, and the last release |
| `unreleased_entries.rb` | the changelog's entries that are new since a commit, and which of them are breaking |
| `step_inputs.rb` | the files each check reads, listed by hand, and their digest at a commit, from git's object IDs, with the check's steps in `ci.yml` |
| `passed_steps.rb` | finds the run for trunk in which a check passed on the same files, by the artifact each pass uploads, and waits for an artifact another leg of the run uploads |

musl Linux has no leg. Each glibc Linux leg builds the two runtimes of the musl Linux platform of its processor (`musl` in the leg's matrix entry) in Alpine after its own, and runs their tests and parity check in the pinned Alpine image (`.github/scripts/alpine-checks.sh`, which `.github/scripts/run-alpine-checks.sh` starts in a container; [Running the images](runtimes.md#running-the-images)), when the plan's `tests-` output for that platform says so: on a releasing run and one that moves Ruby, as for aarch64 Linux's and ARM64 Windows's. The same container runs ruby/spec in an app built on the platform's default runtime when the plan's `ruby-spec` output says so, as the glibc legs do, whether or not the tests are due. The x86_64 Linux leg audits both platforms' runtimes, as it audits every other platform's. Inside the container, mise's musl build, pinned in `.config/ci-pins.yml`, installs `usage` from `mise.toml`, since Alpine packages none, and the glibc mise of the runner doesn't run there.

Options that lost:

- **A sixth leg, on `ubuntu-24.04` with Alpine as its container.** It takes a second runner of a kind the run already holds, for steps the x86_64 Linux leg can run after its own (issue 307 gives each kind of runner one job).
- **The tests on every push.** They add the Alpine tests' minutes to the leg every gate waits for, to check what a releasing run checks before any release.
- **Alpine's packaged mise.** Alpine 3.24's is older than the `min_version` that `mise.toml` sets, and can't read its `depends`.

### What a run is compared with

A push's event holds the commit before it, and comparing with that commit loses changes. GitHub keeps one run of `trunk` going and one waiting, and a newer push replaces the one that waits, so a commit in between may have no run. A red run ends before it has done all it planned. The plan therefore asks two questions of two commits:

- **What changed?** The apps, the move of Ruby, and the run of ruby/spec are planned from what changed since the commit of `trunk`'s newest green run that comes before this one. Each green run was compared with the green run before it, so together they leave no commit out, and no list of what is still to check has to be kept. After a red run the next run plans the same work again, until one passes.
- **Would this commit be released?** Cutter releases from any passing run what the changelog lists since the last release, whichever push added it, so a run does a release's checks while the last release lacks an entry, though its commits add none. The test suites and the phone tests reuse a pass on the same files. A breaking release's build of `hello` has no pass to reuse, and runs each time.

A pull request's run answers both from the commit it merges into, since it releases nothing. The run of the tag `v1.0.0`, and `trunk`'s run of a commit whose subject starts `chore: release `, answer both from the last release, so that the commit a person is about to tag has passed everything the tag's run checks before the tag exists. The commits Cutter makes for its releases have other subjects (`chore: write`, `chore: record`), and their runs repeat nothing, but for the Fledge app ([Fledge as an app](#fledge-as-an-app)). With no green run to compare with, the plan takes the last release, which calls for more. When GitHub's answer can't be read, or origin doesn't give the commit, the plan fails and says why, since a plan made from anything nearer would check less with nobody told. The plan job's summary gives both commits and the apps planned.

Rejected: comparing with the last run that started, which loses what a red run never reached; comparing everything with the last release, which would build each app changed since then in every run; and a recorded pass for each app, which needs a list of each app's files kept by hand, and can't answer for an entry in the changelog.

### Fledge as an app

Each leg builds Fledge as a Fledge app on each of its platforms' default runtimes (`tasks/fledge_app.rb`), and has that app build `hello` with no Ruby in reach (`test/integration/fledge_app_test.rb`), when the plan's `fledge-app` output says so: on every leg in a run whose commit Cutter releases from, and on a leg that does something else in any other releasing run, so that a fault shows before a release, on runners the run starts for its checks anyway. Cutter releases a commit whose files state the release's version: the commit that writes it, and, when that commit's run fails, the next commit whose run passes, whatever its subject. The plan reads the version from `lib/fledge/version.rb`, so that every leg builds the app in such a run. Each app's archive becomes the artifact `fledge-app-PLATFORM`, which the release-files job gathers in a run Cutter releases from, when the plan's `release` output says so. A version commit's run checks nothing its parent's run didn't, and takes every runtime from that run, but it still builds the app, on every leg's own kind of runner, since the app holds `lib/fledge/version.rb` and `Gemfile.lock`, which that commit writes: each release takes one runner of each kind for that.

Options that lost:

- **Building the app in the parent's run, with the version Cutter will write.** The app would hold files that no commit holds, and the release would publish an app that wasn't built from the released commit.
- **Writing the version into an app the parent's run built.** It changes a built app's files after the build, which a signature would no longer cover, and `fledge.cfg` would name the version that built it.

### Traps

- **Green means the whole run.** A run red only in its last job, such as Cutter's release, isn't compared with, though its checks passed, so the next run does that run's apps again.
- **A check's files are listed by hand.** A check that reads a file its list leaves out is reused from an earlier run when only that file changed. Add the file to the check's list in `step_inputs.rb` when a check starts reading it.
- **A check's steps are found by what they mention.** A step of the legs counts as a check's when it mentions the plan's output for that kind of check, such as `tests-`; a step that runs a check without mentioning it is left out of the check's digest, and a change to it reuses the earlier pass.
- **Only trunk's runs count.** A pull request's run takes its workflow from the pull request, whose steps could upload any artifact, so a pass counts only from a run for trunk of this repository.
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
| `pin_move.rb` | moves a pin to a new release: rewrites each pin, its SHA-256, its license entries, the pages that give Outfit's Bundler, and the changelog, from the upstream's digest, its `SHA256SUMS`, or a download, and writes the commit message with its `Pin-moved` trailer |
| `pin_check.rb` | before a move is committed, downloads each file it pinned and holds it to its SHA-256, holds each Linux ruby to its runtime's glibc floor, and checks that the license map's entries for the pin name the new release, and that the Gradle verification metadata holds the new release of a pin Gradle checks (`verified` in `upstreams.yml`), which a person seeds on each system first |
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

**A ruby that needs a newer glibc than its runtime's floor** stops its move in the watch. `pin_check.rb` has downloaded each archive the move pins by then, so it unpacks those of the Linux platforms and reads which glibc each ELF file needs, as the runtime's build does (`RuntimeBuilder::GlibcRuntime`). A file that needs a newer one than `Platform::LINUX_FLOORS` has for that runtime fails the move, and the watch calls a person. That person decides whether apps may lose the older systems, and changes the floor, its image in the `manylinux` pin, the documents, and `CHANGELOG.md` before the move.

Rejected:

- **Leaving it to the build of the runtime,** which refuses the same files. The watch's runner is x86_64 and a runtime builds only on its platform, so the failure is CI's, on `trunk`, and ends in a revert, as it did for outfit-rb/builds-dev v0.2.6 (714a088f).
- **Reading the glibc from the SBOM,** which lists the start files of the glibc a ruby was linked against. It is a number in a package whose name is Outfit's prose, and it says what the ruby was built with and not what its files need.
- **Moving the floor with the pin and writing a breaking entry.** Which systems Fledge supports is the maintainer's decision, and the floor's image is a pin of its own.

The check can't see a macOS ruby that needs a newer macOS, or a phone's that needs a newer system. The license audit refuses the first, in CI.

**The Bundler of Outfit's rubies.** README.md, README.rdoc, and `docs/tutorial.md` have a developer install the Bundler that every desktop runtime holds, which is the one in Outfit's rubies. The `outfit-ruby-source` pin records it as `bundler`, and a move of `outfit` writes the version that the release's SBOMs list for the package `bundler (default gem)` into the pin and into every page that `source.bundler.pages` in `runtime/upstreams.yml` lists. It reads them with the SBOMs it already reads for the revision of Ruby, and stops, as it does for a revision, when an SBOM lacks Bundler or two of them list different versions. `test/bundler_pages_test.rb` fails when a page gives another version, so a page edited by hand can't drift from the record.

A page gives the version on every line that names Bundler (`Bundler`, `bundle _4.1.2_`, `BUNDLED WITH`). The move rewrites the old version where a version on such a line equals it, and the test requires every version on such a line to be the recorded one, so a line that names Bundler beside a version of something else fails the test until it is reworded.

**The builder of Outfit's release.** The ruby/spec check on a phone needs Outfit's set of examples that may fail, which Outfit's builder keeps per release (parity.md, "ruby/spec"). The `outfit-build-tools` pin is the builder's archive at the commit that the release's `.github/workflows/ci.yml` calls `rubies.yml` at, and a move of `outfit` writes that commit, its archive's URL, and the archive's SHA-256 into it (`build_tools` in `runtime/upstreams.yml`). The move reads the workflow of the release it moves to, at its tag in outfit-rb/builds, and stops when the workflow calls `rubies.yml` at no commit or at more than one.

Rejected:

- **Reading `lib/bundler/version.rb` from the source archive of the revision.** The move downloads that archive for its SHA-256, but reading a member of it needs gzip and tar code that the SBOM, which says what the built ruby holds, makes unnecessary.
- **A pattern for each phrase a page gives the version in.** A reworded step would escape it, and the move would leave that page behind.

#### Traps

- **A move finds a SHA-256 outside `runtime/sources.yml` by its old value.** The move writes each file's URL and SHA-256 on the lines of the mapping that holds the file's `url`, so files that share a SHA-256 (v0.1.0 of outfit-rb/builds-dev lists one for the notices of both of Android's rubies) each take the SHA-256 that `SHA256SUMS` lists for them. A license entry or a settings file listed under `licenses` or `also` in `runtime/upstreams.yml` has no such mapping, so the move replaces the old SHA-256 wherever that file holds it. If two files shared a SHA-256 and one of those files recorded it, both would get the same new SHA-256. No such file records the SHA-256 of a file of `outfit` today.
- **The listing says what a release holds, and `SHA256SUMS` what the move writes.** A release whose listing has a file that its `SHA256SUMS` lacks passes the watch and stops the move, which fails the watch for a person.
- **A plain move after a breaking one leaves the entry breaking.** A second move before a release joins the entry for the pin, which keeps the version it moved from, and the entry keeps its reason.

### The Ruby the tools run on

Fledge's tools, its tests, and every job of CI run on the Ruby pinned in `mise.toml`, `http:outfit-ruby`: Outfit's default ruby from the release of the `outfit` pin, on Linux, an arm64 Mac, and Windows, at the URLs and SHA-256s that `runtime/sources.yml` holds for the same files. `outfit`'s `also` in `runtime/upstreams.yml` lists `mise.toml`, so the move of `outfit` replaces those URLs and SHA-256s and the version there too, in the commit that moves the runtimes. A new release of Ruby therefore reaches the tools when it reaches the runtimes, and `fledge build` in the tests runs on the Ruby of the runtime it takes, which is the Ruby the Fledge app carries too ([Fledge as an app](#fledge-as-an-app)). A workflow installs that Ruby with `.github/scripts/mise-install.sh ruby`, where the argument `ruby` stands for whichever tool holds this system's Ruby, so a job that checks out an older tag, whose `mise.toml` pins mise's core `ruby`, or RubyInstaller's head build on Windows, installs it with the same command. On Windows, the MSYS2 that `mise.toml` pins compiles gems' C for that Ruby, as RubyInstaller's devkit does for RubyInstaller's Ruby, and Fledge's builds find it by `MSYS2_PATH`, as RubyInstaller does. In Alpine, the image's Ruby runs the tools, since Outfit's Linux ruby links glibc.

`installed.yml` and `package-managers.yml` install Fledge from a release's tag with Bundler, as `README.md` tells a developer to, so on Windows they take the Ruby that `README.md` tells a Windows developer to use, RubyInstaller's head build, from `ruby/setup-ruby`. Both change when Fledge is installed only as its app (issue 217).

outfit-rb/build-tools runs its tasks on Outfit's ruby the same way, on the same systems, as `http:outfit-ruby` in its `mise.toml`, and a person moves that pin there. Here the pin watch moves it, since it is the runtimes' Ruby.

Options that lost, against "a new release of Ruby reaches a release of Fledge with no person in the path, unless a test fails" (issue 297):

- **`ruby/setup-ruby`, given the version `mise.toml` pins.** Each release of the action lists the Rubies it can install in `ruby-builder-versions.json`, and Fledge pins one commit of it. At d04e0ade (v1.349.0), `validateRubyEngineAndVersion` takes, for a version the list lacks, the newest entry that starts with that version and a `-`: given 4.1.0 it installs 4.1.0-preview2, and given 4.1.1 it fails. Moving the action's pin is a change under `.github`, which the pin watch's push job refuses ([The watch job and the push job](#the-watch-job-and-the-push-job)), so each new Ruby waited for a person.
- **The pin watch moving the action's pin.** Its token would need to write workflows, which no job beside the checkout's code may hold (#348).
- **mise's core `ruby`, from jdx/ruby's prebuilt builds, compiled where none exists.** jdx/ruby published 4.1.0-preview2 on 2026-12-10 at 18:07 UTC, 45 hours after Ruby's tarball (2026-12-08, 20:44 UTC). Until such a build exists, mise compiles Ruby on every leg, about five minutes a leg, and stalls the leg's other downloads while it does (#353, #358). It also installs a build whose SHA-256 appears nowhere in the repository.
- **mise's core `ruby` with `ruby.precompiled_url` set to a URL of Outfit's release.** mise 2026.10.11 checks neither a checksum nor an attestation for a URL template (its `settings.toml`, `ruby.precompiled_url`), and the pin would hold Ruby's version while the URL holds Outfit's release, two values the move would have to keep in step.
- **RubyInstaller's head build on Windows,** the Ruby that `README.md` tells a Windows developer to use while RubyInstaller has no release of the runtimes' line. It is a daily build of Ruby's master, which moves to the next minor version on the day Ruby releases one: master became 4.1.0 at 2025-12-25 23:59 UTC (ruby/ruby 010dcf8556, "Development of 4.1.0 started."), the day Ruby released 4.0.0. `fledge build` refuses a Ruby of another minor version than its runtime's, so from its first build after that day, every Windows job would fail until a person pinned a RubyInstaller release. Its URL also serves a new file each day, which no SHA-256 can pin.
- **A RubyInstaller release pinned in `mise.toml`, which the pin watch moves.** RubyInstaller hasn't published a preview or a release candidate of any Ruby (its releases, read on 2026-12-19), so until a line's first release the pin could only hold the head build, and the move from it to a release is one the pin watch has no code for. Each December the pin would then wait for RubyInstaller, with every Windows job failing: Ruby released 4.0.0 on 2025-12-25, and RubyInstaller published 4.0.0-1 on 2025-12-27 at 13:40 UTC.
- **RubyInstaller's newest release of the runtimes' line, chosen as each job starts,** through mise's core `ruby` or `ruby/setup-ruby`. Nothing pins it, it leaves the same gap each December, and mise 2026.10.11 installs only RubyInstaller's x64 builds (`ruby_common.rs`, `rubyinstaller_asset_name`), so ARM64 Windows would need another way.

What it costs: a release of Outfit that breaks Fledge's tools fails the move as one that breaks a runtime does, and its revert takes the tools' Ruby back with the runtimes. Outfit doesn't build a ruby for an Intel Mac, so mise doesn't install a Ruby there. On Windows, CI's legs run Fledge on Outfit's ruby while a developer who follows `README.md` runs it on RubyInstaller's, which differs from Outfit's as [Differences from `ruby main.rb`](../../reference/differences.md) lists for Windows, until issue 217 makes the Fledge app the one way to install Fledge.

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
- **A failed gate's output outlasts the job's log.** The gate's output ends with the integration tests' lines for each file whose tests skipped, after the failures, so its last 80 lines can hold no failure. The script prints each failed step and each Minitest failure or error first, keeps the whole output in `tmp/pin-gates-failed`, and the job uploads that folder with `pin-watch.json`.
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

`.github/workflows/build-cop.yml` calls Cutter's build cop, at the commit `ci.yml` pins Cutter at, which runs a red run's failed jobs again, bisects the batch of commits the run tested, and reverts the commit that fails them (Cutter's `docs/reference/build-cop.md`). Fledge keeps no code that bisects or reverts: it releases through Cutter already, and Cutter's cop leaves trunk alone once a newer run passes. The cop's revert is off, so each of its runs only says in its summary what it would do.

| File | Role |
| - | - |
| `ci_runs.rb`, `github_api.rb` | find a commit's green run, and talk to GitHub's API with retries |
| `runnerless_runs.rb` | runs again a run whose only red jobs never got a runner, or that failed because a job it waited for never got one, a bounded number of times. A job that fail-fast cancelled doesn't count among the red jobs, since the leg that failed is red itself. |
| `stale_caches.rb` | deletes the Actions cache entries no step reads any more: each whose key no step writes, and each but the newest of one step on one platform and branch, since GitHub keeps 10 GiB a repository and evicts the least recently used entry, live or not |

## Releasing

| File | Role |
| - | - |
| `rake release` | refuses: no task here publishes to RubyGems.org |
| `release_files.rb` | gathers what a release publishes from a run's runtimes and its licensing page, and refuses a set that isn't exactly the release's; and, in a run Cutter releases from, each desktop platform's Fledge app, under the name `fledge build` gives its archive, `fledge-PLATFORM.tar.gz` or `.zip`. A release publishes no gem, as setdef's other apps built with Fledge publish none: Fledge is installed as its app. |

Cutter makes every release, in the run of `ci.yml` that tested the commit ([ADR 109](../adr/109.md)), and Fledge has no second way to make one. A second publisher would need its own copy of what Cutter checks, names, and records, and nobody would notice it break, since no release would go through it. When Cutter holds a release, put right what it reports, or run the failed jobs again, and a later run releases the commit's changes.

#### 1.0.0

Cutter never picks 1.0.0. A person tags a commit `v1.0.0`, and Cutter publishes it from the run of `ci.yml` that the tag's push starts. Pushing that tag takes an account that GitHub's ruleset "Release 1.0.0" lets create it. `ci.yml` runs for no other tag, so a tag of another version that a person pushes releases nothing; Cutter makes those tags itself.

Rulesets keep a pushed `v1.0.0` from being moved or deleted, so a tag on the wrong commit, or on a commit with a fault, uses 1.0.0 up. The steps prove the commit on `trunk` before the tag exists: `trunk`'s run of a commit whose subject starts `chore: release ` plans the same checks as the tag's run ([What a run is compared with](#what-a-run-is-compared-with)), so what fails in the tag's run alone is most likely outside the commit. [Cutter's guide](https://github.com/setdef/Cutter/blob/d18468e4de9540fa0c3c67c99206486e75879760/docs/how-to/release-1.0.md) pushes the commit and the tag together instead. Then a refused push and a rebase leave the tag on a commit that isn't on `trunk`, and the first run to check the commit may be the tag's.

1. **Push one commit that states 1.0.0.** Start from the tip of `trunk`, and change three things:

   - In `CHANGELOG.md`, list what 1.0.0 promises under `## [Unreleased]`.
   - In `.config/cutter.yml`, add the line `release-without-tag: false` after `title`.
   - In the files that `.config/cutter.yml` lists, write 1.0.0:

     ```sh
     ruby -Ilib -rfledge/version -ryaml -e '
       files = YAML.safe_load_file(".config/cutter.yml").fetch("version-files")
       files.map { |file| file.fetch("path") }.uniq.each do |path|
         File.binwrite(path, File.binread(path).gsub(Fledge::VERSION, "1.0.0"))
       end'
     ```

   Read the diff, since the command replaces the old version wherever it stands in those files. Commit with the subject `chore: release 1.0.0`, run the checks, and push it as the last commit of the push, with no tag. That subject gives the commit's run a concurrency group of its own, so no newer push replaces the run while it waits. Cutter releases nothing from this commit or a later one: it never lowers the version that the files state, and with the setting it releases only what a person tags. A run of an earlier commit may still release a `0.X.Y`, and 1.0.0 can follow it.

2. **Wait until that commit's run passes.**

   ```sh
   git fetch origin
   commit=$(git log -1 --format=%H --grep='^chore: release 1\.0\.0$' origin/trunk)
   gh run list --workflow ci.yml --branch trunk --commit "$commit"
   ```

   The run has to be this commit's, since a later commit's checks less. When it fails for a cause outside the commit, run its failed jobs again. When it finds a fault, nothing is used up: push the fix, then a second commit with the same subject (`git commit --allow-empty` makes one), and wait for that commit's run.

3. **Tag that commit, and push the tag alone.** Check first that `git ls-remote --tags origin v1.0.0` prints nothing. The last line pushes only an annotated tag, the one kind Cutter releases, and only if it is on the commit whose run passed:

   ```sh
   git tag -a v1.0.0 -m "v1.0.0" "$commit"
   [ "$(git cat-file -t v1.0.0)" = tag ] && [ "$(git rev-parse 'v1.0.0^{commit}')" = "$commit" ] && git push origin v1.0.0
   ```

   When the push doesn't happen, delete the tag from your clone with `git tag -d v1.0.0` before you try again.

4. **Once GitHub shows the release, let Cutter release from `trunk` again.** `gh release view v1.0.0` lists its files. On the tip of `trunk`, look for version commits that Cutter made since the tag:

   ```sh
   git log --oneline --grep='^chore: write v' v1.0.0..HEAD
   ```

   If it lists any, the version files state more than 1.0.0. Put them back:

   ```sh
   git revert --no-commit $(git log --format=%H --grep='^chore: write v' v1.0.0..HEAD)
   ```

   Take the line `release-without-tag: false` out, and push both changes as one commit. Cutter makes a version commit when a run of `trunk` passes after the tag is pushed and before 1.0.0 is published. It takes the next version from the tag, and writes 1.1.0, or 2.0.0 when an entry is breaking, whatever the setting says. Left there, that version would hold back the 1.0.1 that the next fix calls for, since Cutter never lowers one.

Leave `trunk` the default branch, though Cutter's guide ends by making `stable` the default. GitHub runs a scheduled or `workflow_run` workflow from the newest commit on the default branch, so the build cop, the pin watch, and the other scheduled workflows would run as the last release has them: a fix to one would wait for a release, and a change that touches no changelog entry may never get one. Those that check out `trunk` would run trunk's scripts under that older workflow. The `release` environment's branch rule would also have to allow `stable`, which the build cop's and the pin watch's runs would be refused without. Workflows name `trunk` in their concurrency groups, so they don't depend on which branch is the default ([#405](https://github.com/setdef/Fledge/issues/405)).

##### When the tag's run publishes nothing

Keep the setting in until 1.0.0 is published or given up. Without it, the next commit that passes on `trunk` goes out as 1.1.0 or 2.0.0.

```sh
gh run list --workflow ci.yml --branch v1.0.0
gh run view RUN --json jobs --jq '.jobs[] | [.databaseId, .name, .conclusion] | @tsv'
```

The first command gives the run's ID, `RUN` in the others, and the second gives each job's ID, `JOB`. A job run again uses the same commit and tag. GitHub allows it for 30 days after the run first started, 50 times at most ([Re-running workflows and jobs](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs)).

| What happened | What to do |
| - | - |
| A job failed for a cause outside the commit, such as a download or a runner that stopped | `gh run rerun RUN --failed`, which runs the failed and canceled jobs again, then the jobs that need them, Cutter's among them |
| A job was canceled because no runner took it | The same command. `runnerless.yml` runs such jobs again for `trunk`'s runs only, never for a tag's. |
| Every job passed, and GitHub has no release | Cutter stopped, which turns no job red, so `--failed` finds nothing to run. The summary of the job `release / release` says why, and so does an issue titled "Cutter can't finish the release of `v1.0.0`". Put right what it says, then run that job again: `gh run rerun --job JOB`. Once the artifact `release-files` has expired, three days after the run, run the job "The release's files" again instead; Cutter's job follows it. |
| GitHub has the release, and `CHANGELOG.md` on `trunk` has no heading for 1.0.0 | Nothing. The next run of `trunk` that passes records it. |
| The same check fails again because of the commit, or Cutter's reason is in the commit or the tag | 1.0.0 is used up. Push the fix, and take the setting out in the same push. Cutter then releases everything new since the last published release, as 1.1.0, or as 2.0.0 when an entry is breaking. It refuses a tag `v1.0.1`, which the changelog doesn't call for. |

## Traps

- **GitHub's API is shared.** These tools ask GitHub about runs and releases; each retries on failures on GitHub's side, a few times, then stops with what GitHub answered, and never retries a request GitHub refused as wrong.
- **A pin's move is reverted as any commit is.** A move the pin watch commits is none of the commits Cutter's build cop never reverts (Cutter's `docs/reference/build-cop.md`, "What it never reverts"), so with its revert on, the cop reverts a move that turned trunk red.
- **A hold lives in the history.** `pin_hold.rb` reads the holds from the reverts on `trunk` (a revert of a commit with a `Pin-moved` trailer, and the red run that Cutter's build cop links in its revert) and writes `upstreams.yml`'s list from them each day, so a hold needs no record kept anywhere else, and a revert of the move that cleared a hold brings the hold back. The list is last in `upstreams.yml` because the watch writes it whole.
- **A check reads what git tracks.** What a build writes into the working copy, such as the gems that `examples/lota_pop` unpacks under `vendor/cache`, is not Fledge's code, and no check reads it. RDoc, RuboCop, RubyCritic, and Steep take their files from `git ls-files` (`lint_files.rb`), and RuboCop still decides which of those it inspects, so its `Exclude` keeps its meaning. `reuse lint` reads the working copy, so only `.gitignore` keeps a build's output out of its report.
- **A fixture keeps its gems' files, not a recipe for them.** Building a `.gem` again on another computer or another RubyGems can give other bytes, and a lockfile checks each gem by its SHA-256, so the fixtures keep the files `rake test:fixture_gems` built. When Bundler has to ask a server for any gem a lockfile locks, it asks every source, `gems.fledge.invalid` too, and fails; so a fixture moves all its gems at once, a gem Ruby carries among them, such as rake, which Bundler installs again into a `BUNDLE_PATH`.
- **A fixture locks the Bundler that Fledge does.** Every fixture's `BUNDLED WITH` holds the version that Fledge's `Gemfile.lock` holds, with the same checksum (`test/fixture_lockfiles_test.rb`). No runtime's Ruby ships that Bundler, so a build of a fixture ships it, and takes its `.gem` file from RubyGems' caches, where Fledge's setup leaves it (`bundler_gem.rb`). Under a Ruby that lacks it, `bundle install` downloads it from RubyGems.org before it installs anything, so the parity check installs it from that file first (`Parity.bundler_gem`). The bundle's install leaves the file in the path only when the Ruby doesn't already hold that Bundler. mise's Ruby is shared by every workspace of a computer, and with the gems in the workspace (`BUNDLE_PATH`, as on CI) `bundle exec`'s path is the workspace's folder alone, so a new workspace on a computer whose Ruby holds the Bundler runs it from the Ruby, and the `.gem` file is in the Ruby's cache only. Setup copies it into the first folder of the path. It makes no request: when no `.gem` file of that Bundler exists on the computer, it stops with the `gem install` command that brings it.
- **Pins live in several files.** A move rewrites every place `upstreams.yml` lists for its pin, and `test/pin_move_test.rb` checks that each movable pin is named where the move will look.
