# frozen_string_literal: true

require "bundler"
require "fileutils"
require "open3"
require "rbconfig"
require_relative "parity"
require_relative "runtime_comparison"

# The proof of a commit that changes a runtime, or the
# Ruby a parity check compares one with: on a computer of the platform,
# the checks of CI's that run an app built from the changed runtime, each
# by the task CI runs it with.
# For a desktop platform, every change runs the smoke tier: the platform's
# default runtime and its opt-in runtime (ADR 111), built as CI builds
# them unless FLEDGE_RUNTIME_DIR is set to a folder of both, and the
# built-app tests (test/integration/built_app_test.rb), which build apps
# from them (a windowed app builds on the opt-in runtime on Windows) and
# run each away from the folder it was built in, with nothing of the
# computer's Ruby in reach. A change also runs each check whose files it
# touches (CHECKS): the parity check (tasks/parity.rb), again on the
# opt-in runtime when its files differ from the default runtime's, as CI
# runs it, and the licensing page's integration test with LLVM's readers,
# as the gate runs it. A musl Linux platform's apps need musl's C library,
# which a glibc computer lacks, so its proof builds both runtimes and runs
# every test and the parity check in the pinned Alpine image
# (.github/scripts/run-alpine-checks.sh), as CI's Linux legs do, in place
# of the built-app tests and the parity check above. For +android+, on an x86-64 Linux
# computer with KVM, under MISE_ENV=android: the glibc Linux runtime that
# fledge android project needs beside it, the Android runtime and its
# opt-in runtime, and the mobile parity check and ruby/spec in an
# emulator, as CI's x86_64 Linux leg runs them, with the mobile parity
# check again on the opt-in runtime when its files differ.
class RuntimeProof
  ROOT = File.expand_path("..", __dir__)

  # Raised when a step fails, naming it.
  class Failed < StandardError; end

  # The files of the runtime's build and of fledge build, which every
  # check that builds an app from the runtime reads.
  BUILDS = %w[
    .github/scripts/linux-runtime.sh
    Gemfile
    Gemfile.lock
    README.rdoc
    exe/**/*
    fledge.gemspec
    lib/**/*
    runtime/launcher/**/*
    runtime/rubygems/**/*
    runtime/sources.yml
    tasks/download_cache.rb
    tasks/runtime_builder.rb
    tasks/runtime_builder/**/*
    tasks/runtime_proof.rb
  ].freeze

  # The probe app and the gem-shaped apps, and the code that builds them
  # as the parity check runs it.
  PROBES = %w[
    tasks/carried_gems.rb
    tasks/relock.rb
    tasks/parity.rb
    tasks/parity/**/*
    test/fixtures/my_cool_app/**/*
    test/fixtures/parity/**/*
    test/fixtures/time_zones/**/*
  ].freeze

  # The code of the license audit, which the runtime builder loads, and
  # its records, which it writes the notices and SBOM of every runtime and
  # app from, and which the licensing page is made from.
  AUDIT_CODE = %w[
    tasks/license_audit.rb
    tasks/license_audit/**/*
    tasks/reader_gems.rb
  ].freeze
  AUDIT = ["runtime/licenses.yml", *AUDIT_CODE].freeze

  # The files rake loads, which the check that runs a test through it
  # reads besides the test: Rakefile, every tasks/*.rake it imports, and
  # the Ruby they require when they load. The gem's files are in BUILDS.
  RAKE = %w[
    Gemfile
    Gemfile.lock
    README.rdoc
    Rakefile
    fledge.gemspec
    tasks/*.rake
    tasks/conflict_markers.rb
    tasks/lint_files.rb
    tasks/ruby_header.rb
    tasks/test_tiers.rb
  ].freeze

  # The files each of the proof's checks beyond the smoke tier reads, as
  # globs, found by reading what each check builds, runs, loads, and
  # compares:
  #
  # +:parity+ builds the probe and the gem-shaped apps from the runtime
  # and compares each with the Ruby the runtime came from, in the mise
  # environment, loading the license audit with the runtime builder, and
  # again on the opt-in runtime when RuntimeComparison finds its files
  # differ.
  # +:licensing_page+ runs the licensing page's
  # integration test through rake, which reads the audit, its map of
  # licenses, and the page and the audited findings it writes, the CA bundle the test
  # writes into its runtimes, the library the test helper loads, and the
  # runtime builder's code that unpacks LLVM's readers.
  #
  # A file in none of these runs the smoke tier alone.
  CHECKS = {
    parity: [*BUILDS, *PROBES, *AUDIT_CODE, "mise.toml", "tasks/runtime_comparison.rb", "test/fixtures/bundled_with/**/*"],
    licensing_page: [
      *AUDIT,
      *RAKE,
      "docs/reference/licensing.md",
      "lib/**/*",
      "runtime/audited.yml",
      "runtime/notices/**/*",
      "runtime/sources.yml",
      "tasks/download_cache.rb",
      "tasks/generated_file.rb",
      "tasks/licensing_page.rb",
      "tasks/licensing_page/**/*",
      "tasks/runtime_builder.rb",
      "tasks/runtime_builder/recipe.rb",
      "tasks/runtime_builder/windows.rb",
      "tasks/runtime_proof.rb",
      "test/integration/licensing_page_test.rb",
      "test/support/**/*",
      "test/test_helper.rb",
    ],
  }.freeze

  attr_reader :platform

  # +platform+ is a desktop platform's name, or +android+; +runtimes+
  # the folder that holds the runtimes already built (a desktop
  # platform's default and opt-in runtimes), or nil to build them.
  # +changed+ lists the files the change to prove touches, relative to
  # the checkout (FastCheck#changed_and_untracked), or is nil when they are
  # not known;
  # #checks reads them. +host+ is the computer the proof runs on, a
  # Fledge::Platform, which decides whether the runtime builds here.
  def initialize(platform: Fledge::Platform.local.name, runtimes: ENV.fetch("FLEDGE_RUNTIME_DIR", nil),
    work: File.join(ROOT, "tmp", "proof"), out: $stdout, changed: nil, host: Fledge::Platform.local
  )
    @host = host
    @platform = RuntimeBuilder.platform(platform)
    @runtimes = File.expand_path(runtimes) unless runtimes.to_s.empty?
    @work = work
    @out = out
    @changed = changed
  end

  # The checks beyond the smoke tier that the change reaches (CHECKS), in
  # the order the proof runs them: every check when the files are not
  # known, as in a GitHub Actions job, after the push.
  def checks
    return CHECKS.keys if @changed.nil? || @changed.empty?

    CHECKS.select { |_, globs| @changed.any? { |file| globs.any? { |glob| File.fnmatch?(glob, file, File::FNM_PATHNAME) } } }.keys
  end

  # The command that builds the runtime for +platform+ (a
  # Fledge::Platform or Mobile::Platform), or with +opt_in+ its opt-in
  # runtime, as CI's legs do on the computer +host+ (a Fledge::Platform),
  # or raises Failed with what to do instead where no command here can.
  def self.build_command(platform, host: Fledge::Platform.local, opt_in: false)
    name = platform.name
    kind = opt_in ? [name, "optin"] : [name]
    if name == "android" then [RbConfig.ruby, "tasks/runtime_builder.rb", *kind]
    elsif platform.is_a?(Fledge::Platform) && platform.windows?
      return [RbConfig.ruby, "tasks/runtime_builder.rb", *kind] if host.name == name

      raise Failed, "the runtime proof needs a runtime for #{name}, and runs apps built on it, so it builds one on #{name} only, " \
        "and this is #{host}; run it there, or name the folder of a runtime in FLEDGE_RUNTIME_DIR"
    elsif platform.is_a?(Fledge::Platform) && platform.os == "linux"
      ["bash", ".github/scripts/linux-runtime.sh", *kind]
    elsif platform.is_a?(Fledge::Platform)
      [RbConfig.ruby, "tasks/runtime_builder.rb", *kind]
    else
      raise Failed, "no proof here for #{name}"
    end
  end

  # Runs every step, and raises Failed at the first that fails.
  def call
    FileUtils.rm_rf(@work)
    FileUtils.mkdir_p(@work)
    (platform.name == "android") ? android : desktop
    @out.puts "✅ the runtime proof of #{platform} passed"
  end

  private def desktop
    runtimes = @runtimes ? found(@runtimes) : build_both
    reached = checks
    platform.musl? ? alpine(runtimes) : local(runtimes, reached)
    licensing_page if reached.include?(:licensing_page)
  end

  # The built-app tests and the parity check, which run apps built on the
  # runtime on this computer.
  private def local(runtimes, reached)
    env = { "FLEDGE_RUNTIME_DIR" => runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1" }
    step("the built-app tests", env.merge("FLEDGE_REQUIRE_RUNTIME" => "1", "TEST" => "test/integration/built_app_test.rb"),
      "bundle", "exec", "rake", "test:integration", bundled: true)
    parity(env, runtimes) if reached.include?(:parity)
  end

  # A musl runtime's apps load musl's C library, which this computer
  # lacks, so the tests and the parity check, on the opt-in runtime too
  # when its files differ, run in the Alpine image, as ci.yml's step runs
  # them.
  private def alpine(runtimes)
    # The tests run in the container on the rubies of other releases too.
    step("the rubies of other releases", {}, RbConfig.ruby, "tasks/chosen_rubies.rb", runtimes)
    env = { "UNIT" => "true", "INTEGRATION" => "true", "OPT_IN" => opt_in_differs?(runtimes).to_s }
    step("the tests and the parity check in Alpine", env, "bash", ".github/scripts/run-alpine-checks.sh", platform.name, runtimes)
  end

  # The parity check of apps built on the default runtime, then on the
  # opt-in runtime when its files differ from the default runtime's, as
  # ci.yml runs them.
  private def parity(env, runtimes)
    step("rake parity", env, RbConfig.ruby, "tasks/parity.rb", bundled: true)
    return unless opt_in_differs?(runtimes)

    step("rake parity on the opt-in runtime", env, RbConfig.ruby, "tasks/parity.rb", platform.name, "optin", bundled: true)
  end

  # Whether the opt-in runtime in +runtimes+ holds files that the default
  # runtime beside it doesn't, which RuntimeComparison reads from the two
  # archives as ci.yml's comparison step does.
  private def opt_in_differs?(runtimes)
    same = RuntimeComparison.new(default: archive(runtimes, false), opt_in: archive(runtimes, true)).same?
    @out.puts("#{platform}'s opt-in runtime #{same ? 'holds the files of its default runtime' : 'differs from its default runtime'}")
    !same
  end

  # The path in +runtimes+ of the platform's default runtime, or with
  # +opt_in+ its opt-in runtime.
  private def archive(runtimes, opt_in) = File.join(runtimes, Fledge::Runtimes.file_name(platform, opt_in:))

  # The Android SDK, which the Android runtime's Gradle build of its AAR
  # needs (RuntimeBuilder::Android#pack_aar), then the glibc Linux
  # runtime that fledge android project needs beside it, then the Android
  # runtime and its opt-in runtime, each into tmp/runtime unless
  # FLEDGE_RUNTIME_DIR names a folder that holds both Android runtimes
  # and the Linux one. The mobile parity check and ruby/spec run on the
  # default runtime, and the mobile parity check on the opt-in runtime
  # too when its files differ, as ci.yml's leg runs them.
  private def android
    raise Failed, "the Android proof needs MISE_ENV=android" unless ENV["MISE_ENV"] == "android"

    step("the Android SDK", {}, "bin/android-sdk")
    runtimes = @runtimes ? found(@runtimes) : build_android
    env = { "BUNDLETOOL" => capture(RbConfig.ruby, ".github/scripts/fetch_pin.rb", "mobile", "bundletool") }
    %w[tasks/mobile_parity.rb tasks/ruby_spec.rb].each do |task|
      step("#{task} android-build", env, RbConfig.ruby, task, "android-build", runtimes, bundled: true)
      step("#{task} android", env, "bin/android-emulator", "google_apis", "--", RbConfig.ruby, task, "android", bundled: true)
    end
    return unless opt_in_differs?(runtimes)

    step("tasks/mobile_parity.rb android-build optin", env, RbConfig.ruby, "tasks/mobile_parity.rb", "android-build", runtimes, "optin", bundled: true)
    step("tasks/mobile_parity.rb android optin", env, "bin/android-emulator", "google_apis", "--", RbConfig.ruby, "tasks/mobile_parity.rb", "android", "optin", bundled: true)
  end

  # The folder +runtimes+, which FLEDGE_RUNTIME_DIR is set to, when it
  # holds the platform's default and opt-in runtimes; otherwise raises
  # Failed: a proof with no runtime to prove has nothing to run, and
  # passes none of its checks, and the built-app tests of an app that
  # opts in fail without the opt-in one.
  private def found(runtimes)
    [false, true].each do |opt_in|
      file = archive(runtimes, opt_in)
      next if File.file?(file)

      raise Failed, "the runtime proof needs the default and opt-in runtimes for #{platform}: #{runtimes} holds no #{File.basename(file)}; " \
        "build both and name their folder in FLEDGE_RUNTIME_DIR"
    end
    runtimes
  end

  # Builds the platform's default runtime and then its opt-in runtime,
  # into tmp/runtime, where the built-app tests find both.
  private def build_both
    build(platform)
    build(platform, opt_in: true)
  end

  # Builds the glibc Linux runtime that fledge android project needs
  # beside the Android runtime, and then both Android runtimes.
  private def build_android
    build(Fledge::Platform.find("x86_64-linux"))
    build_both
  end

  private def build(each, opt_in: false)
    step("the #{each}#{' opt-in' if opt_in} runtime", {}, *RuntimeProof.build_command(each, host: @host, opt_in:))
    File.join(ROOT, "tmp", "runtime")
  end

  # The licensing page's integration test, with LLVM's readers from the
  # llvm-mingw runtime/sources.yml pins, as the gate runs it, where that
  # pin has a build for this computer. The runtime builder unpacks it, as
  # it does for a Windows runtime's build: a tarball for a Unix computer,
  # and for Windows a zip file, which tar cannot read.
  private def licensing_page
    host = runtime_builder.host.name
    return @out.puts("⚠️ no llvm-mingw for #{host}: the licensing page's test is the gate's, in CI") unless
      runtime_builder.sources.dig("llvm-mingw", "hosts", host)

    llvm = RuntimeBuilder::Windows.new(builder: runtime_builder, build_dir: @work).unpack_toolchain
    readers = {
      "FLEDGE_LLVM" => File.join(llvm, "bin"),
      "TEST" => "test/integration/licensing_page_test.rb",
    }
    step("the licensing page's test", readers, "bundle", "exec", "rake", "test:integration", bundled: true)
  end

  # Runs +command+ from the checkout with +env+, in the environment the
  # rake that started this had before bundle exec (as CI's steps run),
  # or in this one's when +bundled+.
  private def step(label, env, *command, bundled: false, chdir: ROOT)
    @out.puts "== #{label}"
    run = -> { system(env, *command, chdir:) }
    ok = bundled ? run.call : Bundler.with_original_env(&run)
    raise Failed, "#{label} failed: #{command.join(' ')}" unless ok
  end

  # The runtime builder that unpacks the pins this computer's proof
  # reads.
  private def runtime_builder = @runtime_builder ||= RuntimeBuilder.new

  private def capture(*command, env: {}, chdir: ROOT)
    out, status = Bundler.with_original_env { Open3.capture2(env, *command, chdir:) }
    raise Failed, "#{command.join(' ')} failed" unless status.success?

    out.strip
  end
end
