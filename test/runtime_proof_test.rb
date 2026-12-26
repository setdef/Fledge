# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_proof"

# The proof before a runtime change's push runs CI's own scripts, never
# copies of them.
class RuntimeProofTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  MAC = Fledge::Platform.find("arm64-darwin")

  def build_command(name, host: MAC, opt_in: false)
    RuntimeProof.build_command(RuntimeBuilder.platform(name), host:, opt_in:)
  end

  # A glibc Linux runtime is built in the image CI's Linux legs build
  # it in, by the same script; a Mac's and Android's by the builder.
  def test_builds_each_runtime_as_cis_runtime_jobs_do
    assert_equal ["bash", ".github/scripts/linux-runtime.sh", "x86_64-linux"], build_command("x86_64-linux")
    assert_equal ["bash", ".github/scripts/linux-runtime.sh", "aarch64-linux"], build_command("aarch64-linux")
    assert_equal [RbConfig.ruby, "tasks/runtime_builder.rb", "arm64-darwin"], build_command("arm64-darwin")
    assert_equal [RbConfig.ruby, "tasks/runtime_builder.rb", "android"], build_command("android")
  end

  # A platform's opt-in runtime is built by the command of its default
  # runtime with optin after it, as ci.yml's step builds both.
  def test_builds_each_opt_in_runtime_as_cis_runtime_jobs_do
    assert_equal ["bash", ".github/scripts/linux-runtime.sh", "x86_64-linux", "optin"], build_command("x86_64-linux", opt_in: true)
    assert_equal ["bash", ".github/scripts/linux-runtime.sh", "aarch64-linux", "optin"], build_command("aarch64-linux", opt_in: true)
    assert_equal [RbConfig.ruby, "tasks/runtime_builder.rb", "arm64-darwin", "optin"], build_command("arm64-darwin", opt_in: true)
  end

  # The proof of a Windows runtime runs its apps, so it runs on a Windows
  # computer of the runtime's own platform, and nowhere else.
  def test_a_windows_runtime_is_proven_on_its_own_windows
    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each do |name|
      windows = Fledge::Platform.find(name)

      assert_equal [RbConfig.ruby, "tasks/runtime_builder.rb", name], RuntimeProof.build_command(windows, host: windows)
      assert_equal [RbConfig.ruby, "tasks/runtime_builder.rb", name, "optin"], RuntimeProof.build_command(windows, host: windows, opt_in: true)
      [false, true].each do |opt_in|
        error = assert_raises(RuntimeProof::Failed) { RuntimeProof.build_command(windows, host: MAC, opt_in:) }
        assert_includes error.message, "it builds one on #{name} only, and this is arm64-darwin"
      end
    end
  end

  # Each of CI's scripts the proof runs is one ci.yml runs, so the proof
  # and CI cannot drift apart into two copies.
  def test_runs_only_scripts_ci_runs
    proof = File.read(File.join(ROOT, "tasks", "runtime_proof.rb"))
    ci = File.read(File.join(ROOT, ".github", "workflows", "ci.yml"))
    scripts = proof.scan(%r{\.github/scripts/[\w.-]+}).uniq

    refute_empty scripts
    scripts.each do |script|
      assert_path_exists File.join(ROOT, script)
      assert_includes ci, script
    end
  end

  # A proof that records the steps it would run, rather than running them.
  class Recording < RuntimeProof
    attr_writer :differing

    def steps = @steps ||= []

    # The comparison of the two runtimes reads their archives, which a
    # proof that builds nothing has none of; each test says whether the
    # opt-in runtime differs.
    private def opt_in_differs?(*) = @differing

    private def step(label, *)
      steps << label
    end

    private def capture(*) = ""

    # The licensing page's step needs LLVM's readers, which only some
    # computers have a pin for; the tests check whether the proof runs it.
    private def licensing_page
      steps << "the licensing page's test"
    end
  end

  # +file+, and the files, relative to the checkout, that it requires
  # with require_relative at the top level, and what they require, as the
  # Ruby that loads +file+ loads them.
  def loaded_by(file, seen = [])
    return seen if seen.include?(file)

    seen << file
    path = File.join(ROOT, file)
    File.read(path).scan(/^require_relative "([^"]+)"/).flatten.each do |name|
      required = File.expand_path("#{name.delete_suffix('.rb')}.rb", File.dirname(path))
      loaded_by(required.delete_prefix("#{ROOT}/"), seen) if File.file?(required)
    end
    seen
  end

  # A proof as on a Mac, whatever computer the test runs on, since where
  # a runtime builds depends on the computer.
  def proof(changed, platform: "x86_64-linux", runtimes: nil, host: MAC)
    Recording.new(platform:, runtimes:, work: Dir.mktmpdir, out: StringIO.new, changed:, host:)
  end

  # What every runtime change runs: the runtime built, and the built-app
  # tests on it.
  SMOKE = ["the x86_64-linux runtime", "the x86_64-linux opt-in runtime", "the built-app tests"].freeze

  # A change no check reads runs the smoke tier alone.
  def test_a_change_no_check_reads_runs_the_smoke_tier_alone
    %w[CHANGELOG.md docs/guide/index.md runtime/upstreams.yml].each do |file|
      proof = proof([file])
      proof.call

      assert_empty proof.checks, file
      assert_equal SMOKE, proof.steps, file
    end
  end

  # Each area of a runtime that a check reads selects that check, and
  # only the checks that read it, found by reading what each runs: parity
  # builds and runs the probe and the gem-shaped apps against the Ruby the
  # runtime came from; the licensing page reads the audit's records.
  CHECKS_BY_FILE = {
    "runtime/launcher/unix.c" => %i[parity],
    "runtime/rubygems/operating_system.rb" => %i[parity],
    "runtime/sources.yml" => %i[parity licensing_page],
    "tasks/runtime_builder/unix.rb" => %i[parity],
    "lib/fledge/cli.rb" => %i[parity licensing_page],
    "lib/fledge/binary/elf.rb" => %i[parity licensing_page],
    "tasks/parity.rb" => %i[parity],
    "tasks/runtime_comparison.rb" => %i[parity],
    "tasks/parity/windowed.rb" => %i[parity],
    "test/fixtures/parity/main.rb" => %i[parity],
    "test/fixtures/time_zones/main.rb" => %i[parity],
    "test/fixtures/bundled_with/Gemfile.lock" => %i[parity],
    "test/fixtures/my_cool_app/Gemfile.lock" => %i[parity],
    "runtime/licenses.yml" => %i[licensing_page],
    "runtime/notices/zlib/LICENSE" => %i[licensing_page],
    "tasks/license_audit.rb" => %i[parity licensing_page],
    "tasks/license_audit/notices.rb" => %i[parity licensing_page],
    "Gemfile" => %i[parity licensing_page],
    "README.rdoc" => %i[parity licensing_page],
    "Rakefile" => %i[licensing_page],
    "tasks/test_tiers.rb" => %i[licensing_page],
    "test/test_helper.rb" => %i[licensing_page],
    "tasks/runtime_builder/windows.rb" => %i[parity licensing_page],
    "tasks/runtime_builder/recipe.rb" => %i[parity licensing_page],
    "mise.toml" => %i[parity],
    "runtime/audited.yml" => %i[licensing_page],
    "docs/reference/licensing.md" => %i[licensing_page],
    "tasks/licensing_page.rb" => %i[licensing_page],
    "tasks/licensing_page/opt_in_section.rb" => %i[licensing_page],
    "tasks/runtime_proof.rb" => %i[parity licensing_page],
  }.freeze

  def test_a_change_selects_the_checks_that_read_it
    CHECKS_BY_FILE.each do |file, checks|
      assert_equal checks.sort, proof([file]).checks.sort, file
    end
  end

  # What the licensing page's test loads and reads, found from the code
  # and not from the globs: a file the test requires, directly or through
  # what it requires, is one a change to which can break it, and the proof
  # has to run it. The test loads Fledge, and runs through rake.
  def test_every_file_the_licensing_pages_test_loads_selects_the_licensing_page
    loaded = %w[test/integration/licensing_page_test.rb lib/fledge.rb Rakefile].flat_map { |file| loaded_by(file) }.uniq
    loaded += Dir.glob("tasks/*.rake", base: ROOT).flat_map { |file| loaded_by(file) }

    assert_operator loaded.size, :>=, 60
    loaded.uniq.each { |file| assert_includes proof([file]).checks, :licensing_page, file }
  end

  def test_a_change_selects_the_checks_of_each_of_its_files
    assert_equal %i[licensing_page parity], proof(%w[docs/reference/licensing.md test/fixtures/parity/main.rb]).checks.sort
  end

  # A change to the records the licensing page is made from reaches no
  # app: the proof builds the runtime, runs the built-app tests, and runs the page's
  # test.
  def test_a_change_to_the_audited_records_alone_runs_the_smoke_tier_and_the_licensing_page
    proof = proof(%w[runtime/audited.yml docs/reference/licensing.md])
    proof.call

    assert_equal [*SMOKE, "the licensing page's test"], proof.steps
  end

  # The runtime builder that parity loads loads the audit.
  def test_a_change_to_the_license_audits_code_runs_parity_too
    assert_equal %i[parity licensing_page], proof(%w[tasks/license_audit/notices.rb]).checks
  end

  # CI passes no files, and a proof that does not know them cannot
  # leave a check out, so each runs every check.
  def test_files_not_known_run_every_check
    every = %i[parity licensing_page]

    assert_equal every, proof(nil).checks
    assert_equal every, proof([]).checks
    proof = proof(nil)
    proof.call

    assert_equal [
      *SMOKE,
      "rake parity",
      "the licensing page's test",
], proof.steps
  end

  # A Windows proof runs the built-app tests too, as CI's Windows legs do.
  def test_a_windows_proof_runs_the_built_app_tests
    proof = proof(nil, platform: "x64-mingw-ucrt", runtimes: runtimes_holding("x64-mingw-ucrt"))
    proof.call

    assert_equal ["the built-app tests", "rake parity", "the licensing page's test"], proof.steps
  end

  # The built-app tests of a windowed app take the opt-in runtime, so a
  # proof that builds the runtimes builds it before them.
  def test_the_built_app_tests_run_after_both_runtimes_are_built
    proof = proof(%w[CHANGELOG.md])
    proof.call

    assert_equal ["the x86_64-linux runtime", "the x86_64-linux opt-in runtime"], proof.steps.first(2)
  end

  # CI's leg runs the parity check on the opt-in runtime when its files
  # differ from the default runtime's.
  def test_the_parity_check_runs_on_the_opt_in_runtime_when_its_files_differ
    proof = proof(nil)
    proof.differing = true
    proof.call

    assert_equal [*SMOKE, "rake parity", "rake parity on the opt-in runtime", "the licensing page's test"], proof.steps
  end

  def test_the_parity_check_skips_the_opt_in_runtime_when_it_holds_the_default_runtimes_files
    proof = proof(nil)
    proof.differing = false
    proof.call

    refute_includes proof.steps, "rake parity on the opt-in runtime"
  end

  # A proof that records each step's label, environment, and command.
  class Commanding < Recording
    def commands = @commands ||= []

    private def step(label, env, *command, **)
      super
      commands << [label, env, command]
    end
  end

  # A musl proof as on a Mac, whatever computer the test runs on.
  def musl_proof(changed: nil, differing: false, runtimes: nil)
    Commanding.new(platform: "x86_64-linux-musl", runtimes:, work: Dir.mktmpdir, out: StringIO.new, changed:, host: MAC).tap do |proof|
      proof.differing = differing
      proof.call
    end
  end

  # The label, environment, and command of the step that runs the checks
  # in Alpine.
  def alpine_step(proof) = proof.commands.find { |label, *| label == "the tests and the parity check in Alpine" }

  # A musl runtime's apps load musl's C library, which the computer the
  # proof runs on lacks, so the steps that take Platform.local's runtime
  # (the built-app tests and the parity check) give way to the checks in
  # Alpine, which CI runs on the same runtimes.
  def test_a_musl_proof_runs_the_checks_in_alpine_in_place_of_those_that_take_this_computers_runtime
    proof = musl_proof

    assert_equal [
      "the x86_64-linux-musl runtime",
      "the x86_64-linux-musl opt-in runtime",
      "the rubies of another release",
      "the tests and the parity check in Alpine",
      "the licensing page's test",
    ], proof.steps
  end

  def test_a_musl_proof_starts_the_container_ci_starts_on_the_runtimes_it_built
    _, env, command = alpine_step(musl_proof(changed: %w[CHANGELOG.md]))

    assert_equal %w[bash .github/scripts/run-alpine-checks.sh x86_64-linux-musl], command.first(3)
    assert_equal File.join(ROOT, "tmp", "runtime"), command.last
    assert_equal %w[true true], env.values_at("UNIT", "INTEGRATION")
  end

  # The container runs the parity check on the opt-in runtime when ci.yml's
  # OPT_IN says its files differ.
  def test_a_musl_proof_has_the_container_check_the_opt_in_runtime_only_when_its_files_differ
    assert_equal "false", alpine_step(musl_proof(differing: false)).fetch(1).fetch("OPT_IN")
    assert_equal "true", alpine_step(musl_proof(differing: true)).fetch(1).fetch("OPT_IN")
  end

  def test_a_musl_proof_given_a_folder_of_runtimes_mounts_that_folder
    folder = runtimes_holding("x86_64-linux-musl")
    proof = musl_proof(runtimes: folder)

    assert_equal folder, alpine_step(proof).last.last
    assert_equal ["the rubies of another release", "the tests and the parity check in Alpine", "the licensing page's test"], proof.steps
  end

  # A proof that records its steps and reads the runtimes it is given.
  class Stepping < RuntimeProof
    def steps = @steps ||= []

    private def step(label, *)
      steps << label
    end
  end

  # The comparison reads the archives of the folder the proof was given:
  # the default runtime's against the opt-in runtime's, not a runtime
  # against itself.
  def test_the_proof_compares_the_two_runtimes_of_its_folder
    Dir.mktmpdir do |dir|
      platform = Fledge::Platform.find("x64-mingw-ucrt")
      folder = File.join(dir, "runtimes")
      [false, true].each do |opt_in|
        top = File.join(dir, "tree-#{opt_in}", "fledge-runtime-x")
        FileUtils.mkdir_p(File.join(top, "bin"))
        File.write(File.join(top, "bin", "ruby"), opt_in ? "opt-in" : "default")
        FileUtils.mkdir_p(folder)
        Fledge::Archive.pack(top, to: File.join(folder, Fledge::Runtimes.file_name(platform, opt_in:)))
      end
      out = StringIO.new
      run = Stepping.new(platform: platform.name, runtimes: folder, work: File.join(dir, "work"), out:, changed: %w[tasks/parity.rb])
      run.call

      assert_equal ["the built-app tests", "rake parity", "rake parity on the opt-in runtime"], run.steps
      assert_includes out.string, "x64-mingw-ucrt's opt-in runtime differs from its default runtime"
    end
  end

  # Answers the downloads and unpackers of the runtime builder, which
  # unpacks the proof's llvm-mingw, with no network and no archive: it
  # records each command it is asked to run, and lays out the folder a
  # 7-Zip unpacking of llvm-mingw's Windows zip file makes.
  class UnpackingBuilder
    attr_reader :ran, :sources, :host

    def initialize(host)
      @host = Fledge::Platform.find(host)
      @sources = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml"))
      @ran = []
    end

    def fetch(url, _sha256) = File.basename(url)
    def which(*tools) = tools.first

    def run(*command, **)
      @ran << command
      into = command.find { |argument| argument.start_with?("-o") }
      FileUtils.mkdir_p(File.join(into.delete_prefix("-o"), "llvm-mingw-ucrt-x86_64", "bin")) if into
    end
  end

  # Runs the licensing page's check with its steps recorded, each with
  # the env it was given.
  class Licensing < RuntimeProof
    attr_reader :steps

    def initialize(builder:, **)
      super(**)
      @steps = []
      @builder = builder
    end

    def licensing = licensing_page

    private def runtime_builder = @builder

    private def step(label, env, *)
      @steps << [label, env]
    end
  end

  # llvm-mingw's Windows release is a zip file, which the tar of Windows
  # (the GNU tar that Git for Windows and MSYS2 put on PATH) reads as a
  # compressed tarball and fails on: "tar (child): Cannot connect to C:
  # resolve failed", then "xz: File format not recognized". The runtime
  # builder reads it as it does for a Windows runtime's build.
  def test_the_licensing_page_reads_llvm_mingws_windows_zip_file_with_a_zip_reader
    Dir.mktmpdir do |dir|
      builder = UnpackingBuilder.new("x64-mingw-ucrt")
      proof = Licensing.new(builder:, platform: "x64-mingw-ucrt", runtimes: nil, work: dir, out: StringIO.new)
      proof.licensing

      assert_equal ["the licensing page's test"], proof.steps.map(&:first)
      assert_equal File.join(dir, "llvm-mingw", "bin"), proof.steps.first.last.fetch("FLEDGE_LLVM")
      assert_equal %w[7zz], builder.ran.map(&:first)
      assert_equal File.basename(builder.sources.dig("llvm-mingw", "hosts", "x64-mingw-ucrt", "url")), builder.ran.first.last
      assert_equal ".zip", File.extname(builder.ran.first.last)
    end
  end

  # A folder that holds the runtime of +platform+, as one FLEDGE_RUNTIME_DIR
  # can be set to.
  def runtimes_holding(platform)
    Dir.mktmpdir.tap do |folder|
      [false, true].each { |opt_in| FileUtils.touch(File.join(folder, Fledge::Runtimes.file_name(platform, opt_in:))) }
    end
  end

  # Where no runtime builds, a proof with no runtime named would run no
  # check on the platform at all, and pass.
  def test_a_proof_that_can_neither_build_nor_find_a_runtime_fails_saying_what_it_needs
    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each do |platform|
      [nil, ""].each do |unset|
        error = assert_raises(RuntimeProof::Failed) { proof(%w[CHANGELOG.md], platform:, runtimes: unset).call }

        assert_includes error.message, "the runtime proof needs a runtime for #{platform}", platform
        assert_includes error.message, "FLEDGE_RUNTIME_DIR", platform
      end
    end
  end

  def test_a_proof_whose_runtime_folder_holds_no_runtime_of_the_platform_fails_saying_so
    empty = Dir.mktmpdir
    error = assert_raises(RuntimeProof::Failed) { proof(%w[CHANGELOG.md], platform: "x64-mingw-ucrt", runtimes: empty).call }

    assert_includes error.message, "the runtime proof needs the default and opt-in runtimes for x64-mingw-ucrt"
    assert_includes error.message, "#{empty} holds no #{Fledge::Runtimes.file_name('x64-mingw-ucrt')}"
  end

  # The built-app tests of a windowed app fail without the opt-in runtime.
  def test_a_proof_whose_runtime_folder_holds_no_opt_in_runtime_fails_saying_so
    folder = runtimes_holding("x64-mingw-ucrt")
    opt_in = Fledge::Runtimes.file_name("x64-mingw-ucrt", opt_in: true)
    File.delete(File.join(folder, opt_in))
    error = assert_raises(RuntimeProof::Failed) { proof(%w[CHANGELOG.md], platform: "x64-mingw-ucrt", runtimes: folder).call }

    assert_includes error.message, "#{folder} holds no #{opt_in}"
  end

  # The Android runtime's build packs its AAR with Gradle, which needs the
  # SDK that bin/android-sdk lays out, and the setup for Android on Linux
  # runs it first; after the build, the proof failed on a clean checkout
  # with "SDK location not found".
  def test_the_android_proof_lays_out_the_sdk_before_it_builds_a_runtime
    previous = ENV.fetch("MISE_ENV", nil)
    ENV["MISE_ENV"] = "android"
    proof = Recording.new(platform: "android", runtimes: nil, work: Dir.mktmpdir, out: StringIO.new)
    proof.call

    assert_equal "the Android SDK", proof.steps.first
    assert_includes proof.steps, "the android runtime"
  ensure
    ENV["MISE_ENV"] = previous
  end

  # An Android proof as on a Linux computer built for Android, with the
  # comparison of the two Android runtimes answered by +differing+.
  def android_proof(differing:, runtimes: nil)
    previous = ENV.fetch("MISE_ENV", nil)
    ENV["MISE_ENV"] = "android"
    proof = Recording.new(platform: "android", runtimes:, work: Dir.mktmpdir, out: StringIO.new)
    proof.differing = differing
    proof.call
    proof
  ensure
    ENV["MISE_ENV"] = previous
  end

  # ci.yml builds the Android runtime and its opt-in runtime in one step,
  # after the glibc Linux runtime that the Android project needs beside it.
  def test_the_android_proof_builds_the_opt_in_runtime_as_ci_does
    builds = android_proof(differing: false).steps.grep(/runtime\z/)

    assert_equal ["the x86_64-linux runtime", "the android runtime", "the android opt-in runtime"], builds
  end

  # The phone apps and the emulator run again on the opt-in runtime only
  # when its files differ from the default runtime's, as ci.yml's
  # OPT_IN_DUE decides.
  def test_the_android_proof_runs_the_phone_parity_check_on_the_opt_in_runtime_when_its_files_differ
    steps = android_proof(differing: true).steps

    assert_equal [
      "tasks/mobile_parity.rb android-build optin",
      "tasks/mobile_parity.rb android optin",
    ], steps.grep(/optin\z/)
    assert_operator steps.index("tasks/mobile_parity.rb android"), :<, steps.index("tasks/mobile_parity.rb android-build optin")
  end

  def test_the_android_proof_skips_the_opt_in_runtime_when_it_holds_the_default_runtimes_files
    steps = android_proof(differing: false).steps

    assert_empty steps.grep(/optin\z/)
    assert_includes steps, "tasks/mobile_parity.rb android"
  end

  # The comparison reads both of Android's archives, so a folder that
  # lacks the opt-in one can't prove the change.
  def test_an_android_proof_whose_runtime_folder_holds_no_opt_in_runtime_fails_saying_so
    folder = runtimes_holding("android")
    opt_in = Fledge::Runtimes.file_name("android", opt_in: true)
    File.delete(File.join(folder, opt_in))
    error = assert_raises(RuntimeProof::Failed) { android_proof(differing: false, runtimes: folder) }

    assert_includes error.message, "#{folder} holds no #{opt_in}"
  end
end
