# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/fledge_folder"

# Fledge in an app's tools folder, which build-tools puts there
# (Fledge::Assembly::FledgeTool), so that the app can build others from
# itself. test/integration/fledge_tool_test.rb runs the copy.
class AssemblyFledgeToolTest < Minitest::Test
  LINUX = "x86_64-linux"
  TOOL = "tools/fledge"

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @runtimes = File.join(@dir, "runtimes")
    FileUtils.mkdir_p(@runtimes)
    FakeRuntime.write(@runtimes, Fledge::Platform.find(LINUX))
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # A project named Player whose app has Fledge.
  def player
    FakeApp.write(@dir, "player").tap { |root| File.write(File.join(root, "fledge.kdl"), "name Player\nbuild-tools #true\n") }
  end

  def build(*argv, fledge:)
    out = StringIO.new
    err = StringIO.new
    env = { "FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache") }
    command = Fledge::CLI::Build.new(out:, err:, env:, host: Gem::Platform.new(LINUX), sums: FakeRuntime.sums(@runtimes), gemspec_loads: NO_GEMSPEC_LOADS, fledge:)
    status = Dir.chdir(@dir) { command.call(argv) }
    [out.string, err.string, status]
  end

  # A signer that records what the folder it signs holds of the tool.
  class Signer
    attr_reader :held

    def sign_folder(folder)
      @held = Dir.glob("#{TOOL}/*", base: folder).sort
    end
  end

  def fledge
    Fledge::Assembly::FledgeTool.new(FledgeFolder.write(@dir))
  end

  def tooled_player
    player
    _, err, status = build("-o", "players", "player", fledge:)
    assert_equal [0, ""], [status, err]
    File.join(@dir, "players", "Player-x86_64-linux")
  end

  def test_an_app_with_build_tools_holds_fledge_and_its_gems_on_the_apps_ruby
    tool = File.join(tooled_player, TOOL)

    assert_equal FakeRuntime::LAUNCHER, File.read(File.join(tool, "fledge"))
    assert File.executable?(File.join(tool, "fledge")) unless Gem.win_platform?
    assert_equal ["entry = main.rb", "ruby = ../.."], File.readlines(File.join(tool, "fledge.cfg"), chomp: true).grep_v(/\A#/)
    specifications = Dir.children(File.join(tool, "app", "specifications")).map { |name| name[/\A(.+)-[^-]+\.gemspec\z/, 1] }.sort
    assert_equal %w[bindata elftools ferro-kdl ferro-usage_lib fiddle fledge logger patchelf plist rake-compiler-dock rb_sys ruby-macho rubyzip], specifications
    copy = File.join(tool, "app", "gems", "fledge-#{Fledge::VERSION}")
    %w[exe/fledge lib/fledge/cli.rb docs/reference/fledge.usage.kdl LICENSE NOTICES.txt].each { |path| assert_path_exists File.join(copy, path) }
    %w[Gemfile fledge.gemspec sig].each { |path| refute_path_exists File.join(copy, path) }
    assert_empty Dir.glob("app/gems/*/lib/**/{gem.build_complete,gem_make.out,mkmf.log}", base: tool)
    refute_empty Dir.glob("app/gems/ferro-kdl-*/NOTICE", base: tool)
  end

  # Fledge chooses its gems, so the app of a project that hasn't opted in
  # may hold only those whose licenses Outfit rules "both".
  def test_a_gem_of_fledges_under_a_license_outfit_does_not_rule_both_is_refused
    %w[MPL-2.0 WTFPL].each do |license|
      odd = Gem::Specification.new("bindata", "1.0") { |spec| spec.licenses = [license] }
      tool = Fledge::Assembly::FledgeTool.new(FledgeFolder.write(@dir), specs: Gem.loaded_specs.merge("bindata" => odd))

      error = assert_raises(Fledge::Error) { tool.check }
      assert_includes error.message, "Outfit doesn't rule the license of #{odd.full_name} \"both\", so no app may hold it"
    end
  end

  # The app's signature covers the tool: it is in place when the app is
  # signed.
  def test_fledge_is_in_the_app_before_it_is_signed
    root = FakeApp.write(@dir, "tooled")
    File.write(File.join(root, "fledge.kdl"), "build-tools #true\n")
    signer = Signer.new
    platform = Fledge::Platform.find(LINUX)

    Fledge::Assembly.new(app: Fledge::App.at(root), platform:, runtime: FakeRuntime.write(@dir, platform), out: File.join(@dir, "dist"),
      signing: signer, fledge:).call

    assert_equal ["#{TOOL}/app", "#{TOOL}/fledge", "#{TOOL}/fledge.cfg"], signer.held
  end

  # An ordinary build takes a launcher, NSIS, and AppImage's runtime from
  # the runtime it downloads, so no app needs a copy of them.
  def test_fledge_is_all_that_build_tools_puts_in_an_apps_tools_folder
    tools = %w[tools/appimage-runtime tools/nsis/Bin/makensis.exe].map { |path| Fledge::Entry.file(path, path, mode: 0o755) }
    root = FakeApp.write(@dir, "tooled")
    File.write(File.join(root, "fledge.kdl"), "build-tools #true\naccept-additional-license-obligations { opt-in-components }\ninstallers\n")

    [LINUX, "x64-mingw-ucrt"].each do |name|
      platform = Fledge::Platform.find(name)
      out = File.join(@dir, "dist")
      Fledge::Assembly.new(app: Fledge::App.at(root), platform:, runtime: FakeRuntime.write(@dir, platform, opt_in: true, extra: tools), out:, fledge:).call

      assert_equal ["fledge"], Dir.children(File.join(out, "Tooled-#{name}", "tools")), name
    end
  end

  # A gem as RubyGems activates it, in the folder +name+ of @dir, holding a
  # library, +files+, and +executables+ in bin, which alone can run, and
  # listing +extensions+.
  def gem_in(name, version, files: [], executables: [], extensions: [], dependencies: {})
    root = File.join(@dir, name)
    programs = executables.map { |program| "bin/#{program}" }
    ["lib/#{name}.rb", *files, *programs].each do |file|
      path = File.join(root, file)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "#{file}\n")
      File.chmod(programs.include?(file) ? 0o755 : 0o644, path)
    end
    spec = Gem::Specification.new do |gem|
      gem.name = name
      gem.version = version
      gem.date = "2026-01-02"
      gem.summary = "The #{name} gem"
      gem.authors = ["An Author"]
      gem.licenses = ["MIT"]
      gem.bindir = "bin"
      gem.executables = executables
      gem.extensions = extensions
      dependencies.each { |dependency, requirement| gem.add_dependency(dependency, requirement) }
    end
    spec.full_gem_path = root
    spec
  end

  # Fledge from a folder with its notices, depending on the gem +helper+,
  # which has +files+ and +executables+ and lists +extensions+.
  def fledge_with(files: [], executables: [], extensions: [], helper_dependencies: {})
    root = File.join(@dir, "source")
    %w[NOTICES.txt exe/fledge lib/fledge.rb docs/reference/fledge.usage.kdl].each do |file|
      FileUtils.mkdir_p(File.dirname(File.join(root, file)))
      File.write(File.join(root, file), "#{file}\n")
    end
    helper = gem_in("helper", "2.0.1", files:, executables:, extensions:, dependencies: helper_dependencies)
    fledge = gem_in("fledge", Fledge::VERSION, dependencies: { "helper" => "~> 2.0" })
    Fledge::Assembly::FledgeTool.new(root, specs: { "fledge" => fledge, "helper" => helper })
  end

  # The paths of the tool's entries of the gem +helper+, under its folder.
  def helper_paths(tool)
    folder = "#{TOOL}/app/gems/helper-2.0.1/"
    tool.files.map(&:path).grep(/\A#{Regexp.escape(folder)}/).map { |path| path.delete_prefix(folder) }.sort
  end

  def test_the_copy_of_a_gem_holds_its_licenses_and_notices_by_any_of_their_names
    licenses = %w[COPYING LICENSE.txt LICENSE-APACHE MIT-LICENSE NOTICE licences/MIT.txt]
    tool = fledge_with(files: [*licenses, "README.md", "license_check.rb"])

    assert_equal [*licenses, "lib/helper.rb"].sort, helper_paths(tool)
  end

  def test_a_fledge_without_the_notices_of_its_rust_code_is_refused_before_anything_is_built
    player
    root = FledgeFolder.write(@dir)
    File.delete(File.join(root, "NOTICES.txt"))

    out, err, status = build("-o", "players", "player", fledge: Fledge::Assembly::FledgeTool.new(root))

    assert_equal [1, ""], [status, out]
    assert_equal "fledge build: build-tools puts Fledge in the app, and #{root} has no NOTICES.txt, the notices of the Rust code compiled into Fledge's gems, " \
      "which no app may be without. Build with Fledge's app, from its release.\n", err
    refute_path_exists File.join(@dir, "players")
  end

  def test_a_fledge_whose_gems_are_not_activated_is_refused
    tool = Fledge::Assembly::FledgeTool.new(FledgeFolder.write(@dir), specs: {})

    error = assert_raises(Fledge::Error) { tool.check }

    assert_equal "build-tools puts Fledge in the app, with its gems, and the gem fledge isn't activated. Build with Fledge's app, from its release.", error.message
  end

  # ADR 111: what build-tools adds is Fledge's choice, so every gem it
  # adds is under a license Outfit rules "both". A gem's licenses are
  # alternatives.
  def test_every_gem_of_fledges_is_under_a_license_outfit_rules_both
    specs = Fledge::Assembly::FledgeTool.new(FledgeFolder.write(@dir)).files.map(&:path).grep(%r{/specifications/}).map do |path|
      name = File.basename(path, ".gemspec")[/\A(.+)-[^-]+\z/, 1]
      Gem.loaded_specs.fetch(name)
    end

    specs.each { |spec| assert_equal :both, Fledge::LicensePolicy.ruling(spec.licenses.join(" OR ")), "#{spec.name}: #{spec.licenses}" }
  end

  # The content of the tool's entry at +path+ under its folder.
  def entry(tool, path)
    tool.files.find { |found| found.path == "#{TOOL}/#{path}" }
  end

  def test_the_copy_of_a_gem_says_what_the_gem_says_and_depends_on_the_copies
    specification = File.join(@dir, "helper.gemspec")
    tool = fledge_with(executables: ["help"])
    File.write(specification, entry(tool, "app/specifications/fledge-#{Fledge::VERSION}.gemspec").content)

    copy = Gem::Specification.load(specification)

    assert_equal ["fledge", Fledge::VERSION, "The fledge gem", ["An Author"], ["MIT"], "2026-01-02"],
      [copy.name, copy.version.to_s, copy.summary, copy.authors, copy.licenses, copy.date.strftime("%F")]
    assert_equal ["helper = 2.0.1"], copy.runtime_dependencies.map { |dependency| "#{dependency.name} #{dependency.requirement}" }
    assert_includes entry(tool, "app/specifications/helper-2.0.1.gemspec").content, %(s.executables = ["help".freeze])
  end

  def test_a_gem_that_depends_back_on_one_that_depends_on_it_is_copied_once
    tool = fledge_with(helper_dependencies: { "fledge" => ">= 0" })

    specifications = tool.files.map(&:path).grep(%r{/specifications/})

    assert_equal ["#{TOOL}/app/specifications/fledge-#{Fledge::VERSION}.gemspec", "#{TOOL}/app/specifications/helper-2.0.1.gemspec"], specifications.sort
  end

  def test_what_an_extensions_build_leaves_beside_it_is_no_part_of_the_copy
    tool = fledge_with(files: ["lib/helper.bundle.dSYM/Contents/Info.plist", "lib/mkmf.log", "lib/helper/dSYM.rb"])

    assert_equal ["lib/helper", "lib/helper.rb", "lib/helper/dSYM.rb"], helper_paths(tool)
  end

  # As one is that Fledge's app takes from a folder.
  def test_a_compiled_gem_without_an_extensions_folder_is_copied
    tool = fledge_with(files: ["lib/helper/helper.so"], extensions: ["ext/extconf.rb"])

    assert_equal ["lib/helper", "lib/helper.rb", "lib/helper/helper.so"], helper_paths(tool)
  end

  def test_only_a_file_a_computer_can_run_can_be_run_in_the_copy
    skip "Windows tells a program by its name, not its mode" if Gem.win_platform?

    tool = fledge_with(files: ["LICENSE"], executables: ["help"])

    modes = %w[bin/help LICENSE].map { |path| entry(tool, "app/gems/helper-2.0.1/#{path}").mode }
    assert_equal [0o755, 0o644], modes
  end

  def test_the_program_the_launcher_starts_activates_this_version_of_fledge
    tool = fledge_with
    launcher = File.join(@dir, "launcher")
    File.write(launcher, FakeRuntime::LAUNCHER)
    program = tool.entries(launcher:, program: "fledge").find { |found| found.path == "#{TOOL}/app/main.rb" }

    assert_includes program.content, "gem \"fledge\", \"= #{Fledge::VERSION}\"\nload Gem.loaded_specs.fetch(\"fledge\").bin_file(\"fledge\")\n"
  end

  def test_the_entries_of_a_fledge_without_its_notices_are_refused
    tool = Fledge::Assembly::FledgeTool.new(@dir, specs: {})

    assert_match(/has no NOTICES\.txt/, assert_raises(Fledge::Error) { tool.files }.message)
  end

  # A checkout has no notices, which only the build of Fledge's app writes.
  def test_the_running_fledge_is_the_one_put_in_an_app_by_default
    error = assert_raises(Fledge::Error) { Fledge::Assembly::FledgeTool.new.check }

    assert_includes error.message, " #{FledgeFolder::ROOT} has no NOTICES.txt"
  end
end
