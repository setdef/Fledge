# frozen_string_literal: true

require "bundler"
require "json"
require "open3"
require_relative "github_api"
require_relative "judging_run"
require_relative "passed_steps"
require_relative "plan_base"
require_relative "step_inputs"
require_relative "suspects/report"
require_relative "unreleased_entries"

# Which of ci.yml's checks a leg of the run does, as often as each one's
# risk calls for and no more.
#
# One job before the legs plans every leg, from the commits since the one
# the run is compared with (PlanBase), on trunk its newest green run's,
# and from earlier runs: a check whose files have not changed since a run
# for trunk where it passed is not done again (PassedSteps), and the plan
# names that run. Beyond that:
#
# - the test suites of x86_64 Linux, arm64 macOS, and x64 Windows run on
#   every push; those of aarch64 Linux, both musl Linux platforms, and
#   ARM64 Windows only in a releasing run (one whose commit Cutter would
#   release, since the changelog lists something new since the last
#   release) or one that moves the Ruby Fledge releases with;
# - an app's build, and its run in the Simulator or an emulator, only
#   for an app whose files changed, and in a breaking release's run (one
#   whose new entries include a breaking one) hello too; never an example that
#   locks a gem from outside its own folder, which a third party's
#   release or server could turn red (issue 323);
# - the iOS and Android integration tests, and the Android project on a
#   macOS and a Windows host, when their files change, and once when a
#   breaking entry is added;
# - the install of the .debs with apt and of the .rpms with dnf on each
#   Linux leg, and of its MSIX packages with Windows' installer on each
#   Windows leg, when the code that writes that package changes;
# - ruby/spec when its pin (tasks/ruby_spec.rb) moves, or the Ruby Fledge
#   releases with;
# - the documentation site's build, on the x86_64 Linux leg, when what it is
#   built from (StepInputs::SITE) changes;
# - a runtime is built when its files changed and restored from the run
#   that built it otherwise; its license checks run when it is built or
#   when the audit's own files changed.
# - Fledge built as an app on each of the leg's platforms, and tested,
#   in the run of a commit that a passing run releases (a version
#   commit, or any commit whose files state the release's version) on
#   every leg, and in any other releasing run on a leg that does
#   something else.
#
# - an app sealed by rcodesign on every system that runs it, which the
#   macOS leg verifies and opens, when the files of that check
#   (StepInputs::SEAL) change, whether or not the run is releasing;
# - the setup programs that each computer's makensis writes, which the x64
#   Windows leg compares with those of NSIS's own, when the files of that
#   check (StepInputs::SETUP_PROGRAM) change, in the same way;
# - the app of C and C++ gems that one system compiles for another
#   (CROSS_COMPILERS), which each target's leg loads, when the files of
#   that check (StepInputs::CROSS_GEMS) change, in the same way.
#
# A run by which Cutter's build cop judges a commit (JudgingRun) does all of
# it on every leg, whatever passed before (CIPlan::Whole).
#
# A leg that does none of it (works=false) has nothing left to do but
# hand on the runtimes earlier runs built, which any runner can, so it
# runs on Linux instead of its own kind of runner (ADR 114): a run that
# changes nothing a macOS check reads starts no Mac.
#
#   ruby tasks/ci_plan.rb plan
#
# says every leg's answers on standard output, and in the job's summary
# (GITHUB_STEP_SUMMARY) the commits it compared with, what it planned
# from them, and, for each check the run does, the commits that could have
# broken it (tasks/suspects.rb), and writes three outputs to GITHUB_OUTPUT: legs, a JSON
# object that gives each leg its answers as the NAME=VALUE lines
# GITHUB_OUTPUT takes; idle, a JSON array of the legs that do nothing;
# and release, whether Cutter releases from the commit's run
# (#publishes?). A leg's answers are, for each
# check it may do, CHECK (true or false), CHECK-from (the run whose pass is reused), and
# CHECK-marker (the artifact a pass uploads); the run's kind; seal,
# whether the macOS leg's check of the sealed apps is due, so that each
# other leg seals one for it; setup-program, whether the x64 Windows leg's
# comparison is due, so that the legs of SETUP_LEGS write what it compares;
# cross-gems, the platforms whose gems the leg compiles, separated by
# spaces, for their own legs to load; gate,
# whether the leg runs the lint gate; fledge-app, whether it builds
# Fledge as an app; and works, whether the leg does anything. It reads GITHUB_REPOSITORY,
# GITHUB_RUN_ID, GITHUB_API_URL, GH_TOKEN, GITHUB_EVENT_NAME,
# GITHUB_REF_NAME, GITHUB_REF_TYPE, GITHUB_WORKFLOW_SHA, and PROVEN, the ID of the parent's run
# that proves a version commit, if any. It fails when it can't tell which commit to
# compare with, rather than plan less.
#
#   ruby tasks/ci_plan.rb wait ARTIFACT SECONDS JOB
#
# waits until this run lists ARTIFACT, which the job named JOB, of another
# leg, uploads; it fails at once when JOB has ended without it.
class CIPlan
  # The checks each leg may do, by the leg's name in ci.yml's matrix. The
  # x86_64 Linux leg audits every platform's runtime, so it asks whether
  # each was built. Each glibc Linux leg builds and tests the musl Linux
  # runtimes of its processor in Alpine too, since a leg of their own
  # would take a runner of a kind the run already holds (ADR 114).
  LEGS = {
    "linux-x64" => %w[
      runtime-x64-mingw-ucrt
      runtime-aarch64-mingw-ucrt
      runtime-x86_64-linux
      runtime-x86_64-linux-musl
      runtime-android
      runtime-arm64-darwin
      runtime-ios
      runtime-aarch64-linux
      unit-x86_64-linux
      integration-x86_64-linux
      unit-x86_64-linux-musl
      integration-x86_64-linux-musl
      android-tests
      audit-linux-x64
      deb-install-x86_64-linux
      system-library-install-x86_64-linux
      cross-gems-x86_64-linux
      cross-gems-x86_64-linux-musl
      site
    ],
    "linux-arm64" => %w[runtime-aarch64-linux runtime-aarch64-linux-musl unit-aarch64-linux integration-aarch64-linux unit-aarch64-linux-musl integration-aarch64-linux-musl audit-linux-arm64 deb-install-aarch64-linux system-library-install-aarch64-linux cross-gems-aarch64-linux cross-gems-aarch64-linux-musl],
    "macos" => %w[runtime-arm64-darwin runtime-ios unit-arm64-darwin integration-arm64-darwin ios-tests android-project-arm64-darwin seal],
    "windows-x64" => %w[runtime-x64-mingw-ucrt unit-x64-mingw-ucrt integration-x64-mingw-ucrt android-project-x64-mingw-ucrt msix-install-x64-mingw-ucrt setup-program cross-gems-x64-mingw-ucrt],
    "windows-arm64" => %w[runtime-aarch64-mingw-ucrt unit-aarch64-mingw-ucrt integration-aarch64-mingw-ucrt msix-install-aarch64-mingw-ucrt cross-gems-aarch64-mingw-ucrt],
  }.freeze

  # The runtimes each leg's license checks check, which run when one of
  # them is built: the x86_64 Linux leg audits every platform's; the
  # aarch64 Linux leg replaces its libcrypt.
  AUDITED = {
    "audit-linux-x64" => %w[x64-mingw-ucrt aarch64-mingw-ucrt x86_64-linux x86_64-linux-musl android arm64-darwin ios aarch64-linux aarch64-linux-musl],
    "audit-linux-arm64" => %w[aarch64-linux],
  }.freeze

  # The test suites that run only in a releasing run or one that moves Ruby.
  RELEASING_ONLY = %w[aarch64-linux x86_64-linux-musl aarch64-linux-musl aarch64-mingw-ucrt].flat_map { |platform| ["unit-#{platform}", "integration-#{platform}"] }.freeze

  # The check that a Mac accepts and opens what each system's rcodesign
  # seals. The macOS leg records its pass, and every other leg seals an app
  # for it, so it is one check: a record for each leg would let a later run
  # reuse a seal no Mac had judged.
  SEAL = "seal"

  # The check that every makensis writes the setup programs that NSIS's own
  # writes on Windows. The x64 Windows leg, which has that one, compares
  # them and records the pass, and the legs of SETUP_LEGS each write their
  # own, so it is one check, as SEAL is.
  SETUP_PROGRAM = "setup-program"
  SETUP_LEGS = %w[linux-x64 linux-arm64 macos windows-x64].freeze

  # The platforms whose gems each leg compiles, on another system than
  # theirs (tasks/cross_gems.rb). Each platform's check is in its own
  # leg's list, which loads the gems and records the pass.
  CROSS_COMPILERS = {
    "linux-x64" => %w[x64-mingw-ucrt aarch64-mingw-ucrt],
    "macos" => %w[x86_64-linux aarch64-linux x86_64-linux-musl aarch64-linux-musl],
  }.freeze

  # The leg that runs the lint gate on every push, whatever its checks.
  GATE = "linux-x64"

  # The checks a breaking release's run does whatever their files.
  BREAKING = %w[ios-tests android-tests android-project-arm64-darwin android-project-x64-mingw-ucrt].freeze

  # The apps a step of ci.yml builds when their files change, each as its
  # folder, which holds all its files, as fledge build reads a project:
  # those a leg builds for its desktop, those a step names, and the phone
  # apps (MobileParity::APPS). The plan job has no bundle to load that
  # list with, so test/ci_plan_test.rb holds this one to all three. Any
  # other folder of test/fixtures changes only what the tests read, and
  # their digest covers it.
  BUILT_APPS = %w[
    examples/basket
    examples/hello
    examples/lota_pop
    test/fixtures/bundled_with
    test/fixtures/cmake_phone
    test/fixtures/console
    test/fixtures/cpp_extension
    test/fixtures/ffi_library_phone
    test/fixtures/ffi_phone
    test/fixtures/https
    test/fixtures/macos_iconv
    test/fixtures/mobile_app
    test/fixtures/mobile_commands
    test/fixtures/mobile_hello
    test/fixtures/my_cool_app
    test/fixtures/native_phone
    test/fixtures/parity
    test/fixtures/programs
    test/fixtures/rake_phone
    test/fixtures/real_gems
    test/fixtures/rust_lengths
    test/fixtures/rust_phone
    test/fixtures/sdl_phone
    test/fixtures/system_library
    test/fixtures/time_zones
    test/fixtures/windowed_app
  ].freeze

  # The apps a breaking release's run builds and runs whatever their files:
  # one of each kind, since hello is a desktop, an iOS, and an Android
  # example. Pop, which locks Rice and a clone of Lota, is left out with
  # every example that locks a third party's gem (issue 323).
  BREAKING_APPS = %w[examples/hello].freeze

  # Whether +lockfile+, the text of an example's Gemfile.lock, locks a
  # gem from outside the example's folder: from a gem server, a git
  # repository, or a path that leaves the folder. A path is absolute by
  # Pathname's rule because Bundler reads "/opt/gems" on Windows as
  # "C:/opt/gems", which no leading "/" test sees.
  def self.third_party?(lockfile)
    Bundler::LockfileParser.new(lockfile).sources.any? do |source|
      !source.instance_of?(Bundler::Source::Path) || source.path.absolute? || source.path.to_s.start_with?("..")
    end
  end

  # A line of runtime/sources.yml whose change moves the Ruby Fledge
  # releases with: a file of one of Outfit's releases, from which each
  # platform takes its ruby whole.
  RUBY_URL = %r{^[-+]\s*url: .*github\.com/outfit-rb/}

  # The files ruby/spec's pins and comparison are in.
  RUBY_SPEC = %w[tasks/ruby_spec.rb tasks/ruby_spec].freeze

  # The file that states Fledge's version, which Cutter writes
  # (.config/cutter.yml).
  VERSION_FILE = "lib/fledge/version.rb"

  # A commit whose run a release publishes from.
  RELEASE_SUBJECT = /\Achore: (release |write v)/

  # +inputs+ is a StepInputs, +passed+ a PassedSteps, +base+ the commit
  # the run's are compared with, +released+ the commit whose changelog
  # says what is new in the next release (both PlanBase's), and +git+
  # answers git's output for its arguments.
  def initialize(leg:, base:, released:, inputs:, passed:, git:)
    @leg = leg
    @checks = LEGS.fetch(leg) { raise ArgumentError, "no leg #{leg}; the legs are #{LEGS.keys.join(', ')}" }
    @base = base
    @released = released
    @inputs = inputs
    @passed = passed
    @git = git
    @markers = {}
  end

  # Every leg's answers (+outputs+), by the leg's name, for a run
  # +proven+ by its parent's, if any; +context+ is what new takes but the
  # leg. The legs ask git the same questions, so git answers each once.
  def self.every_leg(git:, proven: nil, **context)
    answered = Hash.new { |answers, arguments| answers[arguments] = git.call(*arguments) }
    once = -> (*arguments) { answered[arguments] }
    LEGS.keys.to_h { |leg| [leg, new(leg:, git: once, **context).outputs(proven:)] }
  end

  # The legs among +answers+ (every_leg's) that do nothing.
  def self.idle(answers)
    answers.reject { |_, outputs| outputs.fetch("works") }.keys
  end

  # The names of the checks that the legs of +answers+ (every_leg's) do.
  def self.due(answers)
    answers.flat_map { |leg, outputs| LEGS.fetch(leg).select { |check| outputs.fetch(check) } }.uniq
  end

  # What a person reads to see why a check was planned or wasn't: the
  # commits the run was compared with (+base+ and +released+, each a
  # PlanBase::Base), and, among +answers+, what every leg has alike, the
  # apps and whether the run does a release's checks.
  def self.summary(base, released, answers)
    kind = answers.values.first
    apps = kind.fetch("apps")
    checks = if kind.fetch("breaking") then "a breaking release's checks"
    elsif kind.fetch("releasing") then "a release's checks"
    else "no release's checks"
    end
    "Compared with #{base}. Apps planned: #{apps.empty? ? 'none' : apps}. " \
      "Judged by what CHANGELOG.md lists since #{released}, this run does #{checks}."
  end

  # Whether the commit is a release commit, whose run Cutter releases from.
  def release?
    @release ||= @git.call("log", "-1", "--format=%s").strip.match?(RELEASE_SUBJECT)
  end

  # Whether a passing run of the commit publishes a release. Cutter
  # releases the commit when it is releasing and its files state the
  # version the release has (Cutter's docs/reference/release.md), and that
  # is the commit that writes the version, or, when its run failed, the
  # next commit whose run passes, whatever its subject (issue 513). A
  # later push to trunk can still hold the release back (a revert, or
  # release-without-tag: false), which a plan can't know.
  def publishes?
    release? || (releasing? && states_a_new_version?)
  end

  # Whether the push moves the Ruby Fledge releases with.
  def ruby_moved?
    changes("runtime/sources.yml").each_line.any? { |line| line.match?(RUBY_URL) }
  end

  # Whether ruby/spec's comparison runs.
  def ruby_spec?
    ruby_moved? || !changed(*RUBY_SPEC).empty?
  end

  # Whether Cutter would release the commit, were its run to pass: the
  # changelog lists something new since the last release, whichever push
  # added it. The run the entry came in may have been green, and what it
  # checked changed since.
  def releasing?
    release? || !new_entries.empty?
  end

  # Whether that release would be a breaking one.
  def breaking?
    new_entries.any?(&:breaking?)
  end

  # The apps the run builds, less the examples that lock a third party's gem.
  def apps = called_for_apps.reject { |folder| third_party_example?(folder) }

  # Each check of the leg: whether it runs, the run whose pass it reuses,
  # and the artifact its pass uploads.
  def checks
    @checks.to_h do |check|
      from = run_to_reuse(check)
      [check, { run: runs?(check, from), from:, marker: marker(check) }]
    end
  end

  # Every answer, as the names and values GITHUB_OUTPUT takes. A run
  # +proven+ by its parent's, whose ID that is (tasks/version_commit.rb),
  # checks nothing and builds only the Fledge app, and takes every runtime
  # from that run, so that its release publishes, byte for byte, the
  # runtimes that run built and tested: what a runtime holds names no
  # version of Fledge's.
  def outputs(proven: nil)
    plan = checks
    plan = plan.to_h { |check, answer| [check, answer.merge(run: false, from: check.start_with?("runtime-") ? proven : answer.fetch(:from))] } if proven
    built = plan.filter_map { |check, answer| check.delete_prefix("runtime-") if check.start_with?("runtime-") && answer.fetch(:run) }
    kind = {
"release" => publishes?,
"releasing" => releasing?,
"breaking" => breaking?,
"ruby-moved" => ruby_moved?,
"ruby-spec" => !proven && ruby_spec?,
"apps" => proven ? "" : apps.join(" "),
"built" => built.join(" "),
}
    kind["audits"] = (plan.dig("audit-linux-x64", :run) ? AUDITED.fetch("audit-linux-x64") : built).join(" ") if plan.key?("audit-linux-x64")
    answers = plan.each_with_object(kind) do |(check, answer), out|
      out[check] = answer.fetch(:run) || !(AUDITED.fetch(check, []) & built).empty?
      out["#{check}-from"] = answer.fetch(:from).to_s
      out["#{check}-marker"] = answer.fetch(:marker)
    end
    parts = parts_in_joint_checks(proven)
    checking = !proven && works?(parts.values.any? { |part| part && part != "" } || plan.keys.any? { |check| answers.fetch(check) })
    app = fledge_app?(checking)
    answers.merge(parts, "gate" => !proven && @leg == GATE, "fledge-app" => app, "works" => checking || app)
  end

  # What the leg does for the checks that legs besides it have a part in:
  # nothing in a run +proven+ by its parent's.
  private def parts_in_joint_checks(proven)
    {
      "seal" => !proven && due?(SEAL),
      "setup-program" => !proven && SETUP_LEGS.include?(@leg) && due?(SETUP_PROGRAM),
      "cross-gems" => proven ? "" : cross_compiled.join(" "),
    }
  end

  # Whether no run has passed +check+, one that legs besides this one have
  # a part in, on its files.
  private def due?(check)
    runs?(check, run_to_reuse(check))
  end

  # The artifact that a pass of +check+ on the commit's files uploads.
  private def marker(check) = @markers[check] ||= PassedSteps.marker(check, @inputs.digest(check))

  # The ID of an earlier run in which +check+ passed on the same files, if any.
  private def run_to_reuse(check) = @passed.run_for(marker(check))

  # The apps of BUILT_APPS whose files changed, and in a breaking release's
  # run BREAKING_APPS.
  private def called_for_apps
    paths = changed(*BUILT_APPS)
    folders = BUILT_APPS.select { |folder| paths.any? { |path| path.start_with?("#{folder}/") } }
    (folders + (breaking? ? BREAKING_APPS : [])).uniq.sort
  end

  # The platforms of CROSS_COMPILERS whose gems the leg compiles: those
  # whose check is due.
  private def cross_compiled
    CROSS_COMPILERS.fetch(@leg, []).select { |platform| due?("cross-gems-#{platform}") }
  end

  # Whether the leg builds Fledge as an app for its platforms and tests it
  # (tasks/fledge_app.rb), given whether it is +checking+ anything else: in
  # a release commit's run, whose release would publish the app, and in
  # any other run Cutter would release, on a leg the run starts for its
  # checks anyway. A version commit's run proves nothing else,
  # and still builds the app on each platform's runner, since the app
  # holds the version that commit writes (issue 513).
  private def fledge_app?(checking)
    publishes? || (releasing? && checking)
  end

  # Whether lib/fledge/version.rb states another version than it did at
  # the last release.
  private def states_a_new_version? = show("HEAD", VERSION_FILE) != show(@released, VERSION_FILE)

  # Whether the leg does anything but hand on runtimes, given whether any
  # of its checks runs: the gate, the apps' builds, and ruby/spec run
  # apart from the checks.
  private def works?(checking)
    checking || @leg == GATE || !apps.empty? || ruby_spec?
  end

  # Once a run that lists a breaking entry is green, it has done BREAKING's
  # checks, and a later run repeats those whose files changed.
  private def runs?(check, from)
    return true if BREAKING.include?(check) && entries_since(@base).any?(&:breaking?)
    return false if RELEASING_ONLY.include?(check) && !(releasing? || ruby_moved?)

    from.nil?
  end

  private def changes(*paths)
    @git.call("diff", "--no-color", "--no-ext-diff", @base, "HEAD", "--", *paths)
  end

  private def changed(*paths)
    @git.call("diff", "--name-only", "--no-renames", @base, "HEAD", "--", *paths).lines(chomp: true)
  end

  private def show(commit, path = "CHANGELOG.md")
    @git.call("show", "#{commit}:#{path}")
  rescue RuntimeError
    ""
  end

  # Whether +folder+ is an example whose Gemfile.lock at HEAD locks a
  # third party's gem. An example with no lockfile locks none.
  private def third_party_example?(folder)
    lockfile = "#{folder}/Gemfile.lock"
    folder.start_with?("examples/") && !@git.call("ls-tree", "--name-only", "HEAD", lockfile).empty? &&
      self.class.third_party?(show("HEAD", lockfile))
  end

  private def new_entries = @new_entries ||= entries_since(@released)

  private def entries_since(commit) = UnreleasedEntries.new(show("HEAD")).since(UnreleasedEntries.new(show(commit)))

  # The plan of a run by which Cutter's build cop judges a commit. The cop
  # takes a job that passed for one that did its work, so each leg does every
  # check it has, whatever changed and whatever passed before. The run that
  # failed did no more than this.
  class Whole < CIPlan
    # Builds the Fledge app on every leg, and gathers them.
    def publishes? = true

    # Runs the test suites of every platform.
    def releasing? = true

    # Runs ruby/spec.
    def ruby_spec? = true

    private def run_to_reuse(_check) = nil

    private def called_for_apps = BUILT_APPS
  end
end

if $PROGRAM_NAME == __FILE__
  git = lambda do |*arguments|
    out, error, status = Open3.capture3("git", *arguments)
    raise "git #{arguments.join(' ')} failed: #{error}" unless status.success?

    out
  end
  github = GitHubAPI.new(repository: ENV.fetch("GITHUB_REPOSITORY"), token: ENV["GH_TOKEN"] || ENV.fetch("GITHUB_TOKEN"),
    api: ENV.fetch("GITHUB_API_URL", "https://api.github.com"))
  passed = PassedSteps.new(github:, run: ENV.fetch("GITHUB_RUN_ID"))
  if ARGV.first == "wait" && ARGV.size == 4
    _, artifact, seconds, job = ARGV
    begin
      passed.wait(artifact, job:, limit: Integer(seconds))
    rescue RuntimeError, GitHubAPI::Error => e
      abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{e.message}"
    end
    puts "#{artifact} is in this run"
    exit
  end

  abort "usage: ruby tasks/ci_plan.rb plan, or ruby tasks/ci_plan.rb wait ARTIFACT SECONDS JOB" unless ARGV == ["plan"]

  begin
    bases = PlanBase.new(git:, github:, event: ENV["GITHUB_EVENT_NAME"], tag: ENV["GITHUB_REF_TYPE"] == "tag")
    base = bases.compared
    released = bases.released
    inputs = StepInputs.new(workflow_of: bases.workflow_of(ENV.fetch("GITHUB_WORKFLOW_SHA")))
  rescue PlanBase::Error => e
    abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{e.message}"
  end
  proven = ENV.fetch("PROVEN", "")
  judging = JudgingRun.new(github:, event: ENV["GITHUB_EVENT_NAME"], branch: ENV["GITHUB_REF_NAME"]).reason if proven.empty?
  answers = (judging ? CIPlan::Whole : CIPlan).every_leg(proven: proven.empty? ? nil : proven, base: base.commit, released: released.commit, inputs:, passed:, git:)
  summary = proven.empty? ? CIPlan.summary(base, released, answers) : "Nothing to check: run #{proven} passed on the commit this one follows."
  summary = "#{summary}\n\nEvery leg does every check, whatever passed before: #{judging}." if judging
  puts summary
  File.write(ENV.fetch("GITHUB_STEP_SUMMARY"), "#{summary}\n", mode: "a") if ENV["GITHUB_STEP_SUMMARY"]
  answers.each do |leg, outputs|
    puts "#{leg}:"
    outputs.each do |name, value|
      next if name.end_with?("-marker")

      reused = (name.end_with?("-from") && !value.empty?) ? " (reused: it passed in run #{value} on the same files)" : ""
      puts "  #{name}: #{value}#{reused}"
    end
  end
  legs = answers.transform_values { |outputs| outputs.map { |name, value| "#{name}=#{value}" }.join("\n") }
  File.open(ENV.fetch("GITHUB_OUTPUT"), "a") do |file|
    file.puts("legs=#{JSON.generate(legs)}")
    file.puts("idle=#{JSON.generate(CIPlan.idle(answers))}")
    file.puts("release=#{answers.values.first.fetch('release')}")
  end

  # Last, once the plan is written, since what a person reads of the
  # commits is no reason to check nothing.
  if proven.empty?
    begin
      suspects = Suspects.new(git:, github:)
      passes = Suspects::RecordedPasses.new(github:, released: released.commit, commits: suspects.shas(released.commit))
      report = Suspects::Report.new(suspects, passes:, inputs: StepInputs.new, checks: CIPlan.due(answers), base: base.commit).to_s
    rescue => e
      report = "The commits that could have broken each check can't be listed: #{e.message} (#{e.class})"
    end
    puts report
    File.write(ENV.fetch("GITHUB_STEP_SUMMARY"), "\n#{report}\n", mode: "a") if ENV["GITHUB_STEP_SUMMARY"]
  end
end
