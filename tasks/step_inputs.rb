# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require "yaml"
require_relative "reader_gems"
require_relative "runtime_builder/key"

# The files each of ci.yml's checks reads, listed by hand, and a digest of
# them and of the check's steps in ci.yml at a commit, so that a check
# whose files and steps have not changed since a run where it passed is not
# done again (tasks/ci_plan.rb).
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
  # that one page gives (test/support/documented_phone.rb), and run the
  # program of examples/engine.
  UNIT = [*TESTS, "!test/integration/**/*"].freeze
  INTEGRATION = [*TESTS, "docs/how-to/phones.md", "examples/engine/main.rb", "!test/*_test.rb"].freeze

  # What writes and builds an Android project on a desktop host: the
  # project's code, its templates, the command, the app it writes, and the
  # Android runtime it places.
  ANDROID_PROJECT = [
    "lib/fledge/mobile_project.rb",
    "lib/fledge/mobile_project/**/*",
    "lib/fledge/packed_gems.rb",
    "lib/fledge/templates/android/**/*",
    "lib/fledge/project_files.rb",
    "lib/fledge/project_files/**/*",
    "lib/fledge/ignored_files.rb",
    "lib/fledge/cli.rb",
    "lib/fledge/cli/**/*",
    "docs/reference/fledge.usage.kdl",
    "lib/fledge/mobile_platform.rb",
    "lib/fledge/mobile_extensions/**/*",
    "test/fixtures/mobile_app/**/*",
    "tasks/mobile_parity.rb",
    "tasks/mobile_parity/**/*",
    ".github/scripts/gradle.rb",
    *RUNTIME,
  ].freeze

  # What the license audit is, apart from the runtime it audits: the
  # map, the audit, its policy, the file a check plants, and the app the
  # replacement check builds.
  AUDIT = %w[
    test/fixtures/hello/**/*
    runtime/licenses.yml
    tasks/license_audit.rb
    tasks/reader_gems.rb
    tasks/license_audit/**/*
    lib/fledge/license_policy.rb
    .github/scripts/plant_gpl.rb
    .github/scripts/license-checks.sh
    .github/scripts/fetch_pin.rb
    .github/scripts/replace-libcrypt.sh
  ].freeze

  # What writes the .debs and the .rpms of test/fixtures/windowed_app and
  # test/fixtures/commands, and what installs them with apt and dnf, runs
  # them, and removes them. The runtime is left out: the tests
  # run the app it makes, and this check is of the package around the
  # app, its files under /usr and what dpkg and rpm read of it.
  DEB_INSTALL = %w[
    lib/fledge/deb.rb
    lib/fledge/deb/**/*
    lib/fledge/linux_package.rb
    lib/fledge/linux_package/**/*
    lib/fledge/rpm.rb
    lib/fledge/rpm/**/*
    lib/fledge/binary/**/*
    lib/fledge/binary.rb
    lib/fledge/archive/**/*
    lib/fledge/repeatable_tar_gz.rb
    lib/fledge/linux_floor.rb
    lib/fledge/platform.rb
    lib/fledge/desktop_entry.rb
    lib/fledge/shared_mime_info.rb
    lib/fledge/installers.rb
    lib/fledge/icon.rb
    lib/fledge/identity.rb
    lib/fledge/config/linux.rb
    lib/fledge/config/file_association.rb
    lib/fledge/packages/command.rb
    test/fixtures/windowed_app/**/*
    test/fixtures/commands/**/*
    .github/scripts/deliver-deb.sh
    .github/scripts/deliver-console-deb.sh
    .github/scripts/deliver-rpm.sh
    .github/scripts/app-ruby.sh
    .github/scripts/deb-packages.rb
    tasks/download_cache.rb
  ].freeze

  # What builds test/fixtures/system_library, whose gem links the
  # distribution's libpng, what the launcher says when the computer lacks
  # it, what its .deb depends on, and what runs it and installs the .deb
  # with apt in images that have no libpng. The runtime is left out, as
  # for a .deb.
  SYSTEM_LIBRARY_INSTALL = %w[
    lib/fledge/deb.rb
    lib/fledge/deb/**/*
    lib/fledge/linux_package.rb
    lib/fledge/linux_package/**/*
    lib/fledge/archive/**/*
    lib/fledge/repeatable_tar_gz.rb
    lib/fledge/linux_floor.rb
    lib/fledge/platform.rb
    lib/fledge/app_image.rb
    lib/fledge/installers.rb
    lib/fledge/linkage.rb
    lib/fledge/linkage/**/*
    lib/fledge/config/linux.rb
    runtime/launcher/**/*
    test/fixtures/system_library/**/*
    .github/scripts/deliver-system-library.sh
    .github/scripts/deb-packages.rb
    tasks/download_cache.rb
  ].freeze

  # What writes and signs test/fixtures/windowed_app's MSIX packages, and
  # what installs them with Windows' installer, runs them, and removes
  # them; the runtime is left out, as for a .deb.
  MSIX_INSTALL = %w[
    lib/fledge/msix.rb
    lib/fledge/msix/**/*
    lib/fledge/repeatable_tar_gz.rb
    lib/fledge/installers.rb
    lib/fledge/icon.rb
    lib/fledge/identity.rb
    lib/fledge/windows_sdk.rb
    lib/fledge/windows_signing.rb
    lib/fledge/sign_command.rb
    lib/fledge/sign_command/**/*
    lib/fledge/signing.rb
    lib/fledge/config/windows.rb
    lib/fledge/config/file_association.rb
    test/fixtures/windowed_app/**/*
    .github/scripts/check-msix.ps1
    .github/scripts/deliver-msix.ps1
    .github/scripts/app-ruby.ps1
  ].freeze

  # What has a computer's rcodesign seal an app, and a Mac judge it: the
  # task, the program it seals, and every file of lib/ it loads
  # (test/sealed_app_test.rb holds the list to that). Not all of lib/,
  # which would start a runner of each kind on almost every push.
  SEAL = %w[
    tasks/sealed_app.rb
    test/fixtures/sealed_app/**/*
    lib/fledge/{archive,command,config,download,entry,error,icon,identity,mac_bundle,nsis,platform,rcodesign}.rb
    lib/fledge/{archive,config,download,identity,mac_bundle,nsis,runtime_join,runtimes,windows_resources}/**/*
    lib/fledge/{code_resources,file_lock,file_pieces,license_expression,license_policy,linux_floor,long_path,portable_executable}.rb
    lib/fledge/{ruby_choice,runtime_contents,runtime_join,runtimes,sbom,windows_resources}.rb
    lib/fledge/linkage/{system.rb,windows.yml}
    lib/fledge/assembly/record.rb
    lib/fledge/rcodesign.yml
  ].freeze

  # What has each system's makensis write setup programs, and x64 Windows
  # compare them: the task, what builds makensis, and every file of lib/
  # and tasks/ it loads (test/setup_program_test.rb holds the list to that).
  SETUP_PROGRAM = %w[
    tasks/setup_program.rb
    tasks/download_cache.rb
    tasks/runtime_builder/makensis.rb
    tasks/runtime_builder/makensis_iconv.c
    runtime/sources.yml
    test/fixtures/windowed_app/icons/icon.ico
    lib/fledge/{archive,command,config,download,entry,error,icon,identity,makensis,nsis,platform}.rb
    lib/fledge/{archive,config,download,identity,nsis,runtime_join,runtimes,windows_resources}/**/*
    lib/fledge/{file_lock,file_pieces,license_expression,license_policy,linux_floor,long_path,portable_executable}.rb
    lib/fledge/{ruby_choice,runtime_contents,runtime_join,runtimes,sbom,windows_resources}.rb
    lib/fledge/linkage/{system.rb,windows.yml}
  ].freeze

  # What has one system compile a C gem and a C++ gem for another, which
  # loads them: the task, the app and its gems, what drives the compiler,
  # and the runtimes' inputs, among them the pins of llvm-mingw and of the
  # Ruby. Not all of lib/, which would start a runner for each target on
  # almost every push, when what the check is for is a pin that moves.
  CROSS_GEMS = [
    "tasks/cross_gems.rb",
    "test/fixtures/cross_gems/**/*",
    "test/fixtures/cpp_extension/gems/census/**/*",
    "lib/fledge/{llvm_mingw.rb,llvm_mingw.yml,linux_system_files.rb,linux_system_files.yml,kept_folder.rb,archive.rb,native_build.rb,cross_build.rb,app_gems.rb,hidden_folders.rb}",
    "lib/fledge/{archive,cross_build,linux_system_files,native_build}/**/*",
    "lib/fledge/cli/workshop.rb",
    *RUNTIME,
  ].freeze

  # What the documentation site is built from: its pages, the files they
  # link to, its settings, and what builds it with which RDoculous.
  SITE = %w[
    *.md
    docs/**/*
    examples/{engine,own_tool}/**/*
    LICENSE
    LICENSES/**/*
    .config/rdoculous/**/*
    .config/workflow-pins.yml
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

  # The kinds whose checks build or audit a runtime, and so read compiled
  # files with the gems that Gemfile.lock locks for it (ReaderGems).
  READING = %w[runtime audit android-project].freeze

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
    out, status = Open3.capture2("git", "-C", @root, "show", "#{@workflow_of}:#{WORKFLOW}", err: File::NULL)
    return [] unless status.success?

    needle = STEPS.fetch(self.class.kind(check))
    YAML.safe_load(out, aliases: true).dig("jobs", "check", "steps").to_a.map { |step| JSON.generate(step) }.select { |step| step.include?(needle) }
  end

  # What +check+ takes of Gemfile.lock, as git's index holds it: a line
  # for each gem that reading compiled files takes, when the check reads
  # them, since the rest of the file changes nothing it makes.
  def locks(check)
    return [] unless READING.include?(self.class.kind(check))

    out, status = Open3.capture2("git", "-C", @root, "show", ":Gemfile.lock", err: File::NULL)
    status.success? ? ReaderGems.locked(out).map { |gem| gem.to_h.values.join(" ") } : []
  end

  # The digest of +check+'s files, its steps, and its name, which carries
  # its platform, in 24 hexadecimal digits: short enough for an artifact's
  # name.
  def digest(check)
    Digest::SHA256.hexdigest([check, *listing(check), *steps(check), *locks(check)].join("\n"))[0, 24]
  end

  private def globs(kind)
    KINDS.fetch(kind).flat_map { |glob| unbraced(glob) }.map { |glob| glob.start_with?("!") ? ":(glob,exclude)#{glob.delete_prefix('!')}" : ":(glob)#{glob}" }
  end

  # +glob+ as one glob for each choice in its braces, since git's pathspecs
  # know none, and a glob with them matches no file.
  private def unbraced(glob)
    head, choices, tail = glob.match(/\A([^{]*)\{([^}]*)\}(.*)\z/)&.captures
    choices ? choices.split(",").flat_map { |choice| unbraced("#{head}#{choice}#{tail}") } : [glob]
  end
end
