# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/fledge_folder"
require_relative "support/gem_app_build"
require_relative "support/mobile_build"
require_relative "support/outfit_pair"
require "fledge/cli/phone/run"
require "fledge/cli/vendor"

# The commands that build an app whose project chose the release of Outfit's
# that its ruby is from, and those that build from such an app. The kit is
# x86_64 Linux's, tested with 1.0.0. The chosen release, 0.5.3, is in the
# folder of runtimes, and its SHA256SUMS in the cache, so nothing is
# downloaded.
class BuildChosenRubyTest < Minitest::Test
  include GemAppBuild

  LINUX = "x86_64-linux"
  ARCHIVE = "ruby-4.1.0-preview7.x86_64_linux.tar.gz"
  CHOICE = Fledge::RubyChoice.new(repository: "outfit-rb/builds", release: "0.5.3")
  TESTED = Fledge::RubyChoice.new(repository: "outfit-rb/builds", release: "1.0.0")
  UNTESTED = "Fledge #{Fledge::VERSION}'s CI didn't test it with this ruby."
  SAID = "Building on outfit-rb/builds 0.5.3, Ruby 4.1.0-preview7, as fledge.kdl says. #{UNTESTED}\n".freeze
  ELF = Binaries.elf(needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.24 CXXABI_1.3.11 GLIBC_2.2.5])

  def setup
    super
    @pair = OutfitPair.new(@dir)
    @tested = @pair.outfit(more: ruby("4.1.0"))
    FileUtils.cp(@pair.kit(@tested), File.join(@runtimes, Fledge::Runtimes.kit_name(Fledge::Platform.find(LINUX))))
    FileUtils.cp(@tested, @runtimes)
    release(ARCHIVE => @pair.outfit(OutfitPair.url("0.5.3", ARCHIVE), library: "4.1.0+8", more: ruby("4.1.0+8")))
  end

  # What a ruby has besides what OutfitPair gives each, as Fledge reads it.
  def ruby(library)
    {
      "lib/libruby.so.4.1.0" => { bytes: ELF, mode: 0o755 },
      "lib/ruby/#{library}/x86_64-linux/rbconfig.rb" => FakeRuntime.rbconfig(Fledge::Platform.find(LINUX)),
      "lib/ruby/gems/#{library}/specifications/default/json-2.18.0.gemspec" => "# json\n",
    }
  end

  # Has the release CHOICE hold +archives+, the path of each by its name.
  def release(archives)
    folder = File.join(@runtimes, CHOICE.folder)
    kept = File.join(@dir, "cache", "fledge", "runtimes", CHOICE.folder)
    FileUtils.mkdir_p([folder, kept])
    archives.each { |name, path| FileUtils.cp(path, File.join(folder, name)) }
    File.write(File.join(kept, "SHA256SUMS"), archives.map { |name, path| "#{Digest::SHA256.file(path).hexdigest}  #{name}\n" }.join)
  end

  # An app of one file in the folder +name+, whose fledge.kdl is +config+.
  def app(name, config = "")
    FakeApp.write(@dir, name).tap { |root| File.write(File.join(root, "fledge.kdl"), config) }
  end

  def notices(folder)
    File.read(File.join(@dir, folder, "notices", "NOTICES.txt"))
  end

  # Builds the app Player on the ruby of +choice+, or on the tested one, and
  # returns its folder.
  def player(choice = nil)
    _, err, status = build("-o", "players", app("player", "name Player\n#{choice&.node}\n"))
    assert_equal [0, choice ? SAID : ""], [status, err]
    "players/Player-#{LINUX}"
  end

  def test_an_app_is_built_on_the_ruby_its_project_chose_and_the_build_says_so
    out, err, status = build(app("cool", "name Cool\n#{CHOICE.node}\n"))

    assert_equal [0, SAID, "#{absolute("dist/Cool-#{LINUX}.tar.gz")}\n"], [status, err, out]
    assert_path_exists File.join(@dir, "dist/Cool-#{LINUX}/lib/ruby/4.1.0+8/rubygems/defaults/operating_system.rb")
    assert_includes notices("dist/Cool-#{LINUX}"), "outfit-rb/builds/releases/download/v0.5.3/"
  end

  def test_an_app_whose_project_chose_the_tested_release_is_built_as_one_that_chose_none
    built = ["", "#{TESTED.node}\n"].map do |config|
      said = build(app("cool", "name Cool\n#{config}"))
      [*said, Dir.glob("dist/**/*", base: @dir).sort, File.read(File.join(@dir, "dist/Cool-#{LINUX}/fledge.cfg"))]
    end

    assert_equal built.first, built.last
    assert_equal ["", 0], built.last[1, 2]
  end

  def test_an_app_built_from_one_on_a_chosen_ruby_keeps_it_and_the_build_says_so
    from = player(CHOICE)

    ["", "#{CHOICE.node}\n"].each do |config|
      _, err, status = build("--from", from, app("game", "name Game\n#{config}"))

      assert_equal [0, "Building on #{from}'s ruby, outfit-rb/builds 0.5.3, which the app keeps. #{UNTESTED}\n"], [status, err]
      assert_path_exists File.join(@dir, "dist/Game-#{LINUX}/lib/ruby/4.1.0+8/rubygems.rb")
    end
    _, err, = build("-o", "again", "--from", "dist/Game-#{LINUX}", app("sequel", "name Sequel\n"))

    assert_includes err, "outfit-rb/builds 0.5.3, which the app keeps. #{UNTESTED}", "an app built from one built from it says so too"
  end

  def test_an_app_built_from_one_on_the_tested_ruby_says_which_unless_its_project_chose_it
    from = player
    said = ["", "#{TESTED.node}\n"].map { |config| build("--from", from, app("game", "name Game\n#{config}")).values_at(2, 1) }

    assert_equal [[0, "Building on #{from}'s ruby, outfit-rb/builds 1.0.0, which the app keeps.\n"], [0, ""]], said
  end

  def test_a_project_that_chose_another_ruby_than_the_old_apps_is_refused
    { nil => CHOICE, CHOICE => TESTED }.each do |old, other|
      from = player(old)
      root = app("game", "name Game\n#{other.node}\n")

      out, err, status = build("--from", from, root)

      assert_equal [1, ""], [status, out]
      assert_equal "fledge build: --from #{from} keeps its ruby, #{old || TESTED}, and #{File.join(root, 'fledge.kdl')} chooses #{other}. " \
        "Take the ruby node out to keep that ruby, or build this project with fledge build.\n", err
    end
  end

  def test_an_app_that_lost_its_notices_does_not_say_which_ruby_it_has
    from = player
    File.delete(File.join(@dir, from, "notices/NOTICES.txt"))
    root = app("game", "name Game\n#{TESTED.node}\n")

    _, err, status = build("--from", from, root)

    assert_equal [
      1,
      "fledge build: --from #{from} keeps its ruby and #{File.join(root, 'fledge.kdl')} chooses #{TESTED}. " \
        "Take the ruby node out to keep that ruby, or build this project with fledge build.\n",
], [status, err]
    assert_equal "", build("--from", from, app("game", "name Game\n"))[1]
  end

  # Fledge's gems are compiled for a release of Ruby, whose extensions a
  # preview doesn't load.
  def test_build_tools_on_a_ruby_that_fledges_gems_do_not_load_on_is_refused
    config = "name Cool\nbuild-tools #true\n#{CHOICE.node}\n"
    message = "fledge build: build-tools puts Fledge in the app, and Fledge's gems, compiled for Ruby 4.1.0, don't load on outfit-rb/builds 0.5.3, " \
      "whose version for extensions is 4.1.0+8. In fledge.kdl, take build-tools out, or in place of ruby \"outfit-rb/builds\" release=\"0.5.3\" " \
      "choose a release whose version for extensions is 4.1.0, as a release of Ruby has and a preview hasn't.\n"

    _, err, status = build(app("cool", config), api: "4.1.0")

    assert_equal [1, SAID + message], [status, err]
    refute_path_exists File.join(@dir, "dist")
    assert_equal 0, build(app("cool", config), api: "4.1.0+8").last

    _, err, status = build("--from", player(CHOICE), app("game", "name Game\nbuild-tools #true\n"), api: "4.1.0")

    assert_equal 1, status
    assert_includes err, message
  end

  # Runs fledge build on a computer whose Ruby is of the line that every
  # ruby here is, whichever runs the test. +api+ is the version for
  # extensions that Fledge's gems were compiled for.
  def build(*argv, host: LINUX, api: nil)
    fledge = api ? Fledge::Assembly::FledgeTool.new(FledgeFolder.write(@dir), api:) : Fledge::Assembly::FledgeTool.new
    out = StringIO.new
    err = StringIO.new
    command = Fledge::CLI::Build.new(out:, err:, **computer(host), fledge:)
    status = Dir.chdir(@dir) { command.call(argv) }
    [out.string, err.string, status]
  end

  # What gives a command the computer +host+.
  def computer(host)
    { env: environment, host: Gem::Platform.new(host), ruby: "4.1.0", sums: FakeRuntime.sums(@runtimes), gemspec_loads: NO_GEMSPEC_LOADS }
  end

  def environment
    { "FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache") }
  end

  # A gem for another platform compiles on this computer's Ruby, of the same
  # release, which a release may lack.
  def test_a_release_without_this_computers_ruby_is_refused_when_a_gem_compiles_for_another_platform
    gem = FakeGem.build(@gems, "one", "1.0.0", extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => "raise 'compiled'\n" })
    root = project(dependencies: { "one" => ">= 0" }, locked: [gem])
    File.write(File.join(root, "fledge.kdl"), "#{CHOICE.node}\n")

    _, err, status = build("--target", LINUX, root, host: "arm64-darwin-25")

    assert_equal 1, status
    assert_includes err, "fledge build: outfit-rb/builds 0.5.3, which fledge.kdl chooses, has no ruby for arm64-darwin. Choose another release in fledge.kdl"
    assert_includes err, "\nfledge build: This computer is arm64-darwin, and gems for #{LINUX} compile on its Ruby, of the same release.\n"
    refute_includes err, "llvm-mingw-"
  end

  def test_an_app_of_ruby_alone_needs_no_ruby_of_this_computers
    _, err, status = build("--target", LINUX, app("cool", "name Cool\n#{CHOICE.node}\n"), host: "arm64-darwin-25")

    assert_equal [0, SAID], [status, err]
  end

  # The release has no ruby for a phone, nor for a Mac, which each command
  # that builds for one learns of the project's choice.
  def test_every_command_that_takes_a_runtime_takes_the_choice
    Fledge::MobilePlatform.names.each { |name| FakeRuntime.write_mobile(@runtimes, Fledge::MobilePlatform.find(name)) }
    gem = FakeGem.build(@gems, "one", "1.0.0")
    root = project(dependencies: { "one" => ">= 0" }, locked: [gem], platforms: ["ruby", *Fledge::Platform.names])
    File.write(File.join(root, "fledge.kdl"), "identifier \"com.example.MyApp\"\n#{CHOICE.node}\n")
    ios, android = %w[ios android].map { |name| Fledge::MobilePlatform.find(name) }

    said = {
      "arm64-darwin" => -> (given) { Fledge::CLI::Vendor.new(**given).perform(Fledge::CLI::Vendor::Options.new(path: root, prune: false)) },
      "ios" => -> (given) { Fledge::CLI::Vendor.new(**given, phone: ios).perform(Fledge::CLI::Vendor::Options.new(path: root, prune: false)) },
    }.to_a
    [ios, android].each do |phone|
      said << [phone.name, -> (given) { Fledge::CLI::Build.new(**given, phone:).call([root]) }]
      build = -> (options, printed) { Fledge::CLI::Build.new(**mac, out: printed, err: @err, phone:).perform(options) }
      said << [phone.name, -> (given) { Fledge::CLI::Phone::Run.new(out: given[:out], err: given[:err], phone:, host: given[:host], build:).call([root]) }]
    end

    said.each do |platform, command|
      @err = StringIO.new
      status = Dir.chdir(@dir) { command.call({ **mac, out: StringIO.new, err: @err }) }

      assert_equal 1, status
      assert_includes @err.string, "outfit-rb/builds 0.5.3, which fledge.kdl chooses, has no ruby for #{platform}."
    end
  end

  def mac = computer("arm64-darwin-25")
end
