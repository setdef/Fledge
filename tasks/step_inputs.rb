# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require "yaml"
require_relative "reader_gems"
require_relative "runtime_builder/key"

# The files each of ci.yml's checks reads, listed by hand, and a digest of
# them, of the check's steps in ci.yml, and of the setup that the steps
# follow, at a commit, so that a check for which none of these has changed
# since a run where it passed is not done again (tasks/ci_plan.rb).
#
# A check's digest is of git's object IDs for the files its globs match at
# the commit, read from the index of the checkout (git ls-files -s), so it
# reads no file and tells two commits apart exactly where git does. It
# names no runner image and no tool a runner has: a check that reads them
# reads them the same on every run of one image, and a move of the image
# shows as a failure of a check that ran, not of one that was reused.
class StepInputs
  # A runtime's inputs, as its build judges a runtime it left behind
  # (RuntimeBuilder::Key::INPUTS), and the scripts CI builds the glibc
  # runtimes and keys their downloads with. One list serves every
  # platform: a change to one platform's builder builds every runtime again.
  RUNTIME = [
    *RuntimeBuilder::Key::INPUTS.values.flatten,
    ".github/scripts/linux-runtime.sh",
    ".github/scripts/alpine-packages.sh",
    ".github/scripts/hand-back.sh",
    ".github/scripts/download_cache_key.rb",
    ".github/scripts/fetch_pin.rb",
    # The pins of the tools a build runs, such as the MSYS2 and the llvm
    # that compile a Windows runtime, and of the Ruby that runs the builder.
    "mise.toml",
  ].freeze

  # What a check that runs fledge build reads besides its own files: all of
  # Fledge, since a list of the files one build loads would leave a check
  # out on the day it loads another, the runtime that the app is built on,
  # and the bundle it runs with.
  BUILD = [
    "lib/**/*",
    "exe/**/*",
    "docs/reference/fledge.usage.kdl",
    "Gemfile",
    "Gemfile.lock",
    "fledge.gemspec",
    ".config/ci-pins.yml",
    *RUNTIME,
  ].freeze

  # What the tests of either tier read: Fledge, the tests, its tasks, which
  # the tests check too, the runtime's inputs, which integration tests
  # build, the scripts tests run, and the bundle and tools they run with.
  # The workflows and the examples are left out, which only unit tests
  # read, and the gate runs those on every push.
  TESTS = %w[
    lib/**/*
    docs/reference/fledge.usage.kdl
    exe/**/*
    test/**/*
    tasks/**/*
    runtime/**/*
    .config/ci-pins.yml
    .github/scripts/**/*
    Gemfile
    Gemfile.lock
    fledge.gemspec
    Rakefile
    mise.toml
    mise.android.toml
  ].freeze

  # What the unit tests read, and what the integration tests do
  # (TestTiers): neither tier loads a test file of the other, so a change to
  # a test runs its own tier again, on each platform, and not both. A unit
  # test that lists every test file has the same answer on each system, and
  # the gate runs it on every push. The integration tests compile the code
  # that one page gives (test/support/documented_phone.rb).
  UNIT = [*TESTS, "!test/integration/**/*"].freeze
  INTEGRATION = [*TESTS, "docs/how-to/phones.md", "!test/*_test.rb"].freeze

  # What writes and builds an Android project on a desktop host: Fledge,
  # the app it writes, and what checks what Gradle built.
  ANDROID_PROJECT = [
    "test/fixtures/mobile_app/**/*",
    "tasks/mobile_parity.rb",
    "tasks/mobile_parity/**/*",
    ".github/scripts/gradle.rb",
    *BUILD,
  ].freeze

  # What the license audit is: the map, the audit, its policy, the file a
  # check plants, and what builds the app of the replacement check.
  AUDIT = %w[
    test/fixtures/hello/**/*
    runtime/licenses.yml
    tasks/license_audit.rb
    tasks/reader_gems.rb
    tasks/license_audit/**/*
    .github/scripts/plant_gpl.rb
    .github/scripts/license-checks.sh
    .github/scripts/replace-libcrypt.sh
  ].concat(BUILD).freeze

  # What installs the .debs with apt and the .rpms with dnf that a build of
  # test/fixtures/windowed_app and test/fixtures/commands writes, runs
  # them, and removes them.
  DEB_INSTALL = %w[
    test/fixtures/windowed_app/**/*
    test/fixtures/commands/**/*
    .github/scripts/deliver-deb.sh
    .github/scripts/deliver-console-deb.sh
    .github/scripts/deliver-rpm.sh
    .github/scripts/app-ruby.sh
    .github/scripts/deb-packages.rb
    tasks/download_cache.rb
  ].concat(BUILD).freeze

  # What builds test/fixtures/system_library, whose gem links the
  # distribution's libpng, and runs it and installs its .deb with apt in
  # images that have no libpng.
  SYSTEM_LIBRARY_INSTALL = %w[
    test/fixtures/system_library/**/*
    .github/scripts/deliver-system-library.sh
    .github/scripts/deb-packages.rb
    tasks/download_cache.rb
  ].concat(BUILD).freeze

  # What installs test/fixtures/windowed_app's MSIX packages with Windows'
  # installer, runs them, and removes them.
  MSIX_INSTALL = %w[
    test/fixtures/windowed_app/**/*
    .github/scripts/check-msix.ps1
    .github/scripts/deliver-msix.ps1
    .github/scripts/app-ruby.ps1
  ].concat(BUILD).freeze

  # What has a computer's rcodesign seal an app, and a Mac judge it: the
  # task, the program it seals, and every file of lib/ it loads
  # (test/sealed_app_test.rb holds the list to that), so that a change to
  # the rest of lib/ seals nothing again. The bundle it takes plist from
  # and the Ruby mise.toml pins run it.
  SEAL = %w[
    Gemfile
    Gemfile.lock
    mise.toml
    tasks/sealed_app.rb
    test/fixtures/sealed_app/**/*
    lib/fledge/{archive,command,config,download,entry,error,icon,identity,mac_bundle,nsis,platform,rcodesign}.rb
    lib/fledge/{archive,config,download,identity,mac_bundle,nsis,runtime_join,runtimes,windows_resources}/**/*
    lib/fledge/{code_resources,file_lock,license_expression,license_policy,linux_floor,long_path,portable_executable}.rb
    lib/fledge/{ruby_choice,runtime_contents,runtime_join,runtimes,sbom,windows_resources}.rb
    lib/fledge/assembly/record.rb
    lib/fledge/rcodesign.yml
  ].freeze

  # What has each system's makensis write setup programs, and x64 Windows
  # compare them: the task, what builds makensis, and every file of lib/
  # and tasks/ it loads (test/setup_program_test.rb holds the list to that),
  # and the runtimes' inputs, since the makensis it runs is the one that a
  # build of the runtime left.
  SETUP_PROGRAM = %w[
    tasks/setup_program.rb
    tasks/download_cache.rb
    tasks/runtime_builder/makensis.rb
    tasks/runtime_builder/makensis_iconv.c
    runtime/sources.yml
    test/fixtures/windowed_app/icons/icon.ico
    lib/fledge/{archive,command,config,download,entry,error,icon,identity,makensis,nsis,platform}.rb
    lib/fledge/{archive,config,download,identity,nsis,runtime_join,runtimes,windows_resources}/**/*
    lib/fledge/{file_lock,license_expression,license_policy,linux_floor,long_path,portable_executable}.rb
    lib/fledge/{ruby_choice,runtime_contents,runtime_join,runtimes,sbom,windows_resources}.rb
    Gemfile
    Gemfile.lock
  ].concat(RUNTIME).freeze

  # What has one system compile a C gem and a C++ gem for another, which
  # loads them: the task, the apps and their gems, and what builds them.
  CROSS_GEMS = [
    "tasks/cross_gems.rb",
    "test/fixtures/cross_gems/**/*",
    "test/fixtures/cpp_extension/gems/census/**/*",
    *BUILD,
  ].freeze

  # What the documentation site is built from: its pages, the files they
  # link to, its settings, and what builds it with which RDoculous.
  SITE = %w[
    *.md
    docs/**/*
    LICENSE
    LICENSES/**/*
    .config/rdoculous/**/*
    .config/workflow-pins.yml
    mise.toml
    bin/build-site
    tasks/docs_site.rb
    .github/scripts/git-mounts.sh
  ].freeze

  # The globs of each kind of check, by the first word of its name. One that
  # starts with "!" takes the files it matches back out.
  KINDS = {
    "runtime" => RUNTIME,
    "unit" => UNIT,
    "integration" => INTEGRATION,
    "ios-tests" => INTEGRATION,
    "android-tests" => INTEGRATION,
    "android-project" => ANDROID_PROJECT,
    "audit" => AUDIT,
    "deb-install" => DEB_INSTALL,
    "system-library-install" => SYSTEM_LIBRARY_INSTALL,
    "msix-install" => MSIX_INSTALL,
    "seal" => SEAL,
    "setup-program" => SETUP_PROGRAM,
    "cross-gems" => CROSS_GEMS,
    "site" => SITE,
  }.freeze

  # The actions of the repository that the legs' steps call, which hand a
  # check the files it reads, such as another leg's runtime.
  ACTIONS = ".github/actions/**/*"

  # The workflow whose legs run the checks.
  WORKFLOW = ".github/workflows/ci.yml"

  # What a step of the legs mentions when it is one of a kind of check's:
  # the plan's output its condition or its inputs read. A step that
  # mentions it and is not the check's only makes the check run again
  # when that step changes.
  STEPS = {
    "runtime" => "runtime-",
    "unit" => "unit-",
    "integration" => "integration-",
    "ios-tests" => "ios-tests",
    "android-tests" => "android-tests",
    "android-project" => "android-project-",
    "audit" => "audit",
    "deb-install" => "deb-install-",
    "system-library-install" => "system-library-install-",
    "msix-install" => "msix-install-",
    "seal" => "outputs.seal",
    "setup-program" => "outputs.setup-program",
    "cross-gems" => "cross-gems",
    "site" => "outputs.site",
  }.freeze

  # The kinds whose checks build a runtime, and so read compiled files with
  # the gems that Gemfile.lock locks for it (ReaderGems). The kinds that
  # read all of Gemfile.lock have it in their lists.
  READING = %w[runtime].freeze

  # The files git tracks that a check's globs match but that are no input:
  # the record CI's runs write of what each runtime holds.
  LEFT_OUT = %w[runtime/audited.yml].freeze

  # The kind of the check named +check+, such as "runtime" for
  # "runtime-x86_64-linux".
  def self.kind(check)
    KINDS.keys.select { |kind| check == kind || check.start_with?("#{kind}-") }.max_by(&:size) or
      raise ArgumentError, "no check of ci.yml is named #{check}; the kinds are #{KINDS.keys.join(', ')}"
  end

  # +root+ is a git checkout, and +workflow_of+ the commit whose WORKFLOW
  # runs the checks, when that isn't the one checked out: the commit that
  # Cutter makes for a release, which a run checks, can come after a push
  # that changed the steps, and the run has those of the push that started
  # it.
  def initialize(root: ".", workflow_of: nil)
    @root = root
    @workflow_of = workflow_of
  end

  # What git's commands take after "--" to name every file whose change can
  # change what +check+ does: those its globs match, WORKFLOW, which holds
  # its steps, and Gemfile.lock when the check reads compiled files. A change
  # to another check's steps, or to another gem, is among them too.
  def pathspecs(check)
    kind = self.class.kind(check)
    [*globs(kind), WORKFLOW, *("Gemfile.lock" if READING.include?(kind)), *LEFT_OUT.map { |path| ":(exclude)#{path}" }]
  end

  # The files, with git's object ID for each, that +check+ reads: one
  # line each, sorted.
  def listing(check)
    out, status = Open3.capture2("git", "-C", @root, "ls-files", "-s", "-z", "--", *globs(self.class.kind(check)))
    raise "git ls-files failed in #{@root}" unless status.success?

    out.split("\0").filter_map do |entry|
      meta, path = entry.split("\t", 2)
      "#{meta.split[1]} #{path}" unless LEFT_OUT.include?(path)
    end.sort.uniq
  end

  # The steps of the legs in WORKFLOW, as the commit that runs it has it, or
  # else git's index, that +check+ runs, each as JSON: what a step runs is as much the check's
  # input as the scripts it calls.
  def steps(check)
    needle = STEPS.fetch(self.class.kind(check))
    legs.dig("jobs", "check", "steps").to_a.map { |step| JSON.generate(step) }.select { |step| step.include?(needle) }
  end

  # What every check of the legs runs under, as JSON: the workflow's
  # environment and defaults, the legs' job and matrix, and the steps that
  # no kind of check calls its own, such as the ones that install the tools
  # and the bundle. The apps a leg may build are left out, since no check's
  # pass says anything about them.
  def setup
    job = legs.dig("jobs", "check").to_h
    include = job.dig("strategy", "matrix", "include").to_a.map { |leg| leg.except("apps") }
    shared = job.fetch("steps", []).reject { |step| STEPS.values.any? { |needle| JSON.generate(step).include?(needle) } }
    JSON.generate([*legs.values_at("env", "defaults"), job.except("steps", "strategy"), include, shared])
  end

  # What +check+ takes of Gemfile.lock, as git's index holds it: a line
  # for each gem that reading compiled files takes, when the check reads
  # them, since the rest of the file changes nothing it makes.
  def locks(check)
    return [] unless READING.include?(self.class.kind(check))

    out, status = Open3.capture2("git", "-C", @root, "show", ":Gemfile.lock", err: File::NULL)
    status.success? ? ReaderGems.locked(out).map { |gem| gem.to_h.values.join(" ") } : []
  end

  # The digest of +check+'s files, its steps, the legs' setup, and its
  # name, which carries its platform, in 24 hexadecimal digits: short enough for an artifact's
  # name.
  def digest(check)
    Digest::SHA256.hexdigest([check, *listing(check), *steps(check), setup, *locks(check)].join("\n"))[0, 24]
  end

  # WORKFLOW as the commit whose legs run it has it, or empty where it has
  # none.
  private def legs
    @legs ||= begin
      out, status = Open3.capture2("git", "-C", @root, "show", "#{@workflow_of}:#{WORKFLOW}", err: File::NULL)
      status.success? ? YAML.safe_load(out, aliases: true) : {}
    end
  end

  private def globs(kind)
    [*KINDS.fetch(kind), ACTIONS].flat_map { |glob| unbraced(glob) }.map { |glob| glob.start_with?("!") ? ":(glob,exclude)#{glob.delete_prefix('!')}" : ":(glob)#{glob}" }
  end

  # +glob+ as one glob for each choice in its braces, since git's pathspecs
  # know none, and a glob with them matches no file.
  private def unbraced(glob)
    head, choices, tail = glob.match(/\A([^{]*)\{([^}]*)\}(.*)\z/)&.captures
    choices ? choices.split(",").flat_map { |choice| unbraced("#{head}#{choice}#{tail}") } : [glob]
  end
end
