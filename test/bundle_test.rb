# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gems"

# Fledge::Bundle reads a Gemfile and lockfile with Bundler and picks, for
# each platform, the gems Bundler would set up there.
class BundleTest < Minitest::Test
  LINUX = Fledge::Platform.find("x86_64-linux")
  WINDOWS = Fledge::Platform.find("x64-mingw-ucrt")
  DARWIN = Fledge::Platform.find("arm64-darwin")

  def setup
    # Fledge::Bundle reads a lockfile frozen, as the built app does,
    # whatever BUNDLE_FROZEN holds, and CI sets it to true for every step.
    @frozen = ENV.fetch("BUNDLE_FROZEN", nil)
    ENV["BUNDLE_FROZEN"] = "false"
    @dir = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@dir, ".git"))
    @bar = FakeGem.build(@dir, "bar", "2.0.0")
    @foo = FakeGem.build(@dir, "foo", "1.0.0")
    @linux = FakeGem.build(@dir, "native", "1.0.0", platform: "x86_64-linux-gnu")
    @musl = FakeGem.build(@dir, "native", "1.0.0", platform: "x86_64-linux-musl")
    @windows = FakeGem.build(@dir, "native", "1.0.0", platform: "x64-mingw-ucrt")
    @darwin = FakeGem.build(@dir, "native", "1.0.0", platform: "arm64-darwin")
    @source = FakeGem.build(@dir, "native", "1.0.0")
  end

  def teardown
    FileUtils.rm_rf(@dir)
    ENV["BUNDLE_FROZEN"] = @frozen
  end

  def bundle(**)
    bundle_at(FakeProject.write(@dir, **))
  end

  # The bundle of the project at +root+, whose gemspecs load nothing, so
  # that a test of something else starts no Ruby to see; the Ruby that
  # sees is tested in test/integration/gemspec_loads_test.rb.
  def bundle_at(root, gemspec_loads: NO_GEMSPEC_LOADS)
    Fledge::Bundle.new(Fledge::App.at(root), gemspec_loads:)
  end

  def gems(bundle, platform) = bundle.gems_for(platform, ruby_version: "4.0.9", patchlevel: "9", bundler: "4.0.20", arch: FakeRuntime::ARCH.fetch(platform.name))

  def names(bundle, platform) = gems(bundle, platform).map(&:to_s)

  # Fledge reads a bundle in its caller's process, such as a Rake task
  # under bundle exec, where later Bundler calls find their Gemfile by
  # BUNDLE_GEMFILE or, when it's unset, in the folders above the working
  # folder.
  def test_reading_a_bundle_leaves_bundle_gemfile_as_it_was
    root = FakeProject.write(@dir, dependencies: { "foo" => ">= 0" }, locked: [@foo])
    saved = ENV.fetch("BUNDLE_GEMFILE", nil)

    found = [File.join(@dir, "elsewhere", "Gemfile"), nil].map do |gemfile|
      ENV["BUNDLE_GEMFILE"] = gemfile
      bundle = bundle_at(root)
      after_reading = ENV.fetch("BUNDLE_GEMFILE", nil)
      names(bundle, LINUX)
      [after_reading, ENV.fetch("BUNDLE_GEMFILE", nil)]
    end

    assert_equal [[File.join(@dir, "elsewhere", "Gemfile")] * 2, [nil, nil]], found
  ensure
    ENV["BUNDLE_GEMFILE"] = saved
  end

  def test_picks_the_build_bundler_would_pick_on_each_platform_and_follows_dependencies
    bundle = bundle(dependencies: { "foo" => ">= 0", "native" => ">= 0" },
      locked: [@bar, @foo, @linux, @musl, @windows, @darwin, @source],
      locked_dependencies: { @foo.lock_name => ["bar (>= 0)"] })

    assert_equal ["bar 2.0.0", "foo 1.0.0", "native 1.0.0 (x86_64-linux-gnu)"], names(bundle, LINUX)
    assert_equal ["bar 2.0.0", "foo 1.0.0", "native 1.0.0 (x64-mingw-ucrt)"], names(bundle, WINDOWS)
    assert_equal ["bar 2.0.0", "foo 1.0.0", "native 1.0.0 (arm64-darwin)"], names(bundle, DARWIN)
    gem = gems(bundle, LINUX).last
    assert_equal ["https://rubygems.org/", @linux.sha256], [gem.remote, gem.sha256]
  end

  # A built app's Bundler takes its platform from the runtime's Ruby
  # (Gem::Platform.local, from RbConfig's arch), arm64-darwin-23 for
  # rv-ruby's macOS build, whatever Mac it runs on, and finds a gem's
  # build fits as RubyGems' Gem::Platform#=== says: arm64-darwin and
  # arm64-darwin-23 do, arm64-darwin-24 does not.
  def test_a_macos_build_with_a_darwin_version_counts_as_the_runtimes_bundler_counts_it
    darwin23 = FakeGem.build(@dir, "native", "1.0.0", platform: "arm64-darwin-23")
    darwin24 = FakeGem.build(@dir, "other", "1.0.0", platform: "arm64-darwin-24")
    other = FakeGem.build(@dir, "other", "1.0.0")
    bundle = bundle(dependencies: { "native" => ">= 0", "other" => ">= 0" }, locked: [darwin23, darwin24, other, @source],
      platforms: ["arm64-darwin-23", "x86_64-linux"])

    assert_equal ["native 1.0.0 (arm64-darwin-23)", "other 1.0.0"], names(bundle, DARWIN)
    refute bundle.app_files.key?("Gemfile.lock")
  end

  # bundle lock writes the Mac's platform with the Darwin version of the
  # macOS its Ruby was built on, and a lockfile that locks the runtime's
  # Mac only under another version is one bundle exec on the runtime's
  # Ruby runs: Bundler adds that Ruby's platform
  # (Bundler::Definition#add_current_platform) and writes it into the
  # lockfile, the rest unchanged. The app's Bundler is frozen and would
  # refuse the developer's lockfile, so the app ships the one bundle exec
  # writes.
  def test_a_lockfile_that_locks_the_mac_under_another_darwin_version_ships_as_bundle_exec_writes_it
    bundle = bundle(dependencies: { "foo" => "~> 1.0", "native" => "~> 1.0" }, locked: [@foo, @darwin, @source],
      platforms: ["arm64-darwin-24", "x86_64-linux"])
    original = File.read(File.join(@dir, "my_app", "Gemfile.lock"))

    assert_equal ["foo 1.0.0", "native 1.0.0 (arm64-darwin)"], names(bundle, DARWIN)
    shipped = bundle.app_files.fetch("Gemfile.lock")
    assert_equal ["  arm64-darwin-23\n"], shipped.lines - original.lines
    assert_equal original.lines, shipped.lines - ["  arm64-darwin-23\n"]
    names(bundle, LINUX)
    refute bundle.app_files.key?("Gemfile.lock")
  end

  # A Linux platform has two names in a lockfile, and the first is the one to add.
  def test_a_gem_with_no_build_for_the_target_is_told_which_platform_to_lock
    bundle = bundle(dependencies: { "native" => ">= 0" }, locked: [@windows], platforms: ["x64-mingw-ucrt", "x86_64-linux"])

    message = assert_raises(Fledge::Error) { names(bundle, LINUX) }.message

    assert message.end_with?("run fledge bundle lock --add-platform x86_64-linux, then build again."), message
  end

  # Each gem that lacks a build is named, so that one bundle lock and one
  # more build put all of them right.
  def test_every_gem_with_no_build_for_the_target_is_named_at_once
    other = FakeGem.build(@dir, "other", "1.0.0", platform: "x64-mingw-ucrt")
    bundle = bundle(dependencies: { "native" => ">= 0", "other" => ">= 0" }, locked: [@windows, other], platforms: ["x64-mingw-ucrt", "x86_64-linux"])

    message = assert_raises(Fledge::Error) { names(bundle, LINUX) }.message

    assert_equal %w[native other], message.scan(/locks no build of (\w+) for x86_64-linux/).flatten
  end

  # A gem built for one Darwin version only is no build for another, as
  # Bundler finds no build of it for the runtime's Ruby there.
  def test_a_gem_built_only_for_another_darwin_version_is_refused
    darwin24 = FakeGem.build(@dir, "native", "1.0.0", platform: "arm64-darwin-24")
    bundle = bundle(dependencies: { "native" => ">= 0" }, locked: [darwin24], platforms: ["arm64-darwin-24", "x86_64-linux"])

    error = assert_raises(Fledge::Error) { names(bundle, DARWIN) }
    assert_includes error.message, "locks no build of native for arm64-darwin, only for arm64-darwin-24."
  end

  def test_falls_back_to_the_build_for_every_platform
    bundle = bundle(dependencies: { "native" => ">= 0" }, locked: [@linux, @source])

    assert_equal ["native 1.0.0"], names(bundle, WINDOWS)
  end

  # Bundler skips a locked build whose required_ruby_version excludes the
  # Ruby it runs on and falls back to the gem's source build, with that
  # build's own dependencies, as sqlite3 2.10.2's precompiled Linux build
  # (Ruby < 4.1.dev) gives way to its source build on Ruby 4.1. With
  # nothing that fits, it keeps the best build, which then fails.
  def test_a_build_whose_ruby_excludes_the_runtimes_gives_way_to_the_source_build
    helper = FakeGem.build(@dir, "helper", "1.0.0")
    precompiled = FakeGem.build(@dir, "lite", "1.0.0", platform: "x86_64-linux-gnu", required_ruby_version: "< 4.0.dev")
    source = FakeGem.build(@dir, "lite", "1.0.0", required_ruby_version: ">= 3.2")
    built = [helper, precompiled, source].to_h { |gem| [File.basename(gem.path, ".gem"), gem.path] }
    bundle = bundle(dependencies: { "lite" => ">= 0" }, locked: [helper, precompiled, source],
      locked_dependencies: { source.lock_name => ["helper (>= 0)"] })
    requirement = -> (gem) { Gem::Package.new(built.fetch(gem.full_name)).spec.required_ruby_version }

    picked = -> (ruby_version) { bundle.gems_for(LINUX, ruby_version:, patchlevel: "9", bundler: "4.0.20", arch: "x86_64-linux", &requirement).map(&:to_s) }

    assert_equal ["helper 1.0.0", "lite 1.0.0"], picked.call("4.0.9")
    assert_equal ["lite 1.0.0 (x86_64-linux-gnu)"], picked.call("3.4.9")
    assert_equal ["lite 1.0.0 (x86_64-linux-gnu)"], picked.call("3.1.7"), "with no build that fits, the best one stays, to fail"
  end

  # What the app's .bundle/config says of its groups.
  def group_settings(bundle) = bundle.app_files.fetch(".bundle/config").scan(/^BUNDLE_(WITHOUT|WITH|ONLY): "(.*)"$/).to_h

  # A project named +name+ whose foo is in +group+ and bar in no group, and
  # whose .bundle/config holds +settings+.
  def grouped(name, group: ":check", settings: nil)
    root = FakeProject.write(@dir, name:, dependencies: {}, locked: [@foo, @bar], gemfile: "gem \"bar\"\ngroup #{group} do\n  gem \"foo\"\nend\n",
      lock_dependencies: %w[foo bar])
    if settings
      FileUtils.mkdir_p(File.join(root, ".bundle"))
      File.write(File.join(root, ".bundle", "config"), "---\n#{settings}")
    end
    bundle_at(root)
  end

  # An app ships what gem install would give its program, so only the
  # default group's gems, whatever the other groups are called, and its
  # Bundler is told to leave the rest out.
  def test_ships_the_default_group_alone_and_the_app_leaves_the_others_out
    bundle = bundle(dependencies: { "foo" => ">= 0" }, locked: [@foo, @bar, @windows],
      gemfile: "group :development, :check do\n  gem \"bar\"\nend\ngem \"native\", platforms: :windows\n",
      lock_dependencies: ["bar", "native"])

    assert_equal ["foo 1.0.0"], names(bundle, LINUX)
    assert_equal ["foo 1.0.0", "native 1.0.0 (x64-mingw-ucrt)"], names(bundle, WINDOWS)
    assert_equal({ "WITHOUT" => "development:check", "WITH" => "", "ONLY" => "" }, group_settings(bundle))
    note = "Leaving out the gem groups development, check. If the app needs any of them, run " \
      "fledge bundle config set --local with development check, keeping only the ones it needs, and build again."
    assert_equal [note], bundle.notes
  end

  # A group is left out, as far as its developer can tell, when the app
  # lacks a gem of it: not when each of its gems ships through another
  # group, or is one Bundler wouldn't set up on the platform anyway.
  def test_the_note_names_only_the_groups_that_hold_a_gem_the_app_does_not_get
    bundle = bundle(dependencies: {}, locked: [@foo, @bar, @windows], lock_dependencies: %w[foo bar native],
      locked_dependencies: { @foo.lock_name => ["bar (>= 0)"] },
      gemfile: "gem \"foo\"\ngroup :test do\n  gem \"bar\"\nend\ngroup :windows_checks do\n  gem \"native\", platforms: :windows\nend\n")

    assert_equal ["bar 2.0.0", "foo 1.0.0"], names(bundle, LINUX)
    assert_empty bundle.notes
    assert_equal({ "WITHOUT" => "test:windows_checks", "WITH" => "", "ONLY" => "" }, group_settings(bundle))
    names(bundle, WINDOWS)
    assert_equal ["windows_checks"], bundle.notes.map { |note| note[/group (\w+)\./, 1] }
  end

  def test_the_projects_development_dependencies_stay_out
    root = FakeProject.write(@dir, dependencies: {}, locked: [@foo, @bar], lock_dependencies: ["foo"])
    gemspec = File.join(root, "my_app.gemspec")
    File.write(gemspec, File.read(gemspec).sub(/^end$/, "  spec.add_dependency \"bar\"\n  spec.add_development_dependency \"foo\"\nend"))
    File.write(File.join(root, "Gemfile.lock"), File.read(File.join(root, "Gemfile.lock")).sub("    my_app (0.1.0)\n", "    my_app (0.1.0)\n      bar\n"))

    assert_equal ["bar 2.0.0"], names(bundle_at(root), LINUX)
  end

  def test_a_group_bundlers_with_lists_ships_as_well_optional_or_not
    gemfile = "group :extras, optional: true do\n  gem \"foo\"\nend\ngroup :docs do\n  gem \"bar\"\nend\n"
    plain = bundle(dependencies: {}, locked: [@foo, @bar], gemfile:, lock_dependencies: %w[foo bar])

    assert_empty names(plain, LINUX)
    assert_equal({ "WITHOUT" => "extras:docs", "WITH" => "", "ONLY" => "" }, group_settings(plain))

    root = FakeProject.write(@dir, name: "with_app", dependencies: {}, locked: [@foo, @bar], gemfile:, lock_dependencies: %w[foo bar])
    FileUtils.mkdir_p(File.join(root, ".bundle"))
    File.write(File.join(root, ".bundle", "config"), "---\nBUNDLE_WITH: \"extras:docs\"\n")
    chosen = bundle_at(root)

    assert_equal ["bar 2.0.0", "foo 1.0.0"], names(chosen, LINUX)
    assert_equal({ "WITHOUT" => "", "WITH" => "extras:docs", "ONLY" => "" }, group_settings(chosen))
    assert_empty chosen.notes
  end

  def test_a_group_bundlers_without_lists_stays_out_the_default_one_too
    root = FakeProject.write(@dir, dependencies: {}, locked: [@foo, @bar, @linux], lock_dependencies: %w[foo bar native],
      gemfile: "gem \"bar\"\ngroup :check do\n  gem \"foo\"\nend\ngroup :docs do\n  gem \"native\"\nend\n")
    FileUtils.mkdir_p(File.join(root, ".bundle"))
    File.write(File.join(root, ".bundle", "config"), "---\nBUNDLE_WITHOUT: \"default\"\nBUNDLE_WITH: \"check\"\n")
    bundle = bundle_at(root)

    assert_equal ["foo 1.0.0"], names(bundle, LINUX)
    assert_equal({ "WITHOUT" => "default:docs", "WITH" => "check", "ONLY" => "" }, group_settings(bundle))
  end

  # A project whose .bundle/config holds +settings+, with a gem in each of
  # the groups docs, check, and the optional extras.
  def three_groups(name, settings)
    root = FakeProject.write(@dir, name:, dependencies: {}, locked: [@foo, @bar, @linux], lock_dependencies: %w[foo bar native],
      gemfile: "group :docs do\n  gem \"foo\"\nend\ngroup :check do\n  gem \"bar\"\nend\ngroup :extras, optional: true do\n  gem \"native\"\nend\n")
    FileUtils.mkdir_p(File.join(root, ".bundle"))
    File.write(File.join(root, ".bundle", "config"), "---\n#{settings}")
    bundle_at(root).tap { |bundle| names(bundle, LINUX) }
  end

  # bundle config set replaces the setting's value, so the command names
  # the groups it has already.
  def test_the_notes_command_keeps_the_groups_with_has
    note = "Leaving out the gem groups check, extras. If the app needs any of them, run " \
      "fledge bundle config set --local with docs check extras, keeping only the ones it needs, and build again."

    assert_equal [note], three_groups("kept", "BUNDLE_WITH: \"docs\"\n").notes
  end

  # Bundler refuses a group in both with and without, so the command
  # doesn't name one that without lists.
  def test_the_notes_command_names_no_group_that_without_lists
    note = "Leaving out the gem groups docs, check, extras. If the app needs check or extras, run " \
      "fledge bundle config set --local with check extras, keeping only the ones it needs, and build again."

    assert_equal [note], three_groups("some", "BUNDLE_WITHOUT: \"docs\"\n").notes
    assert_equal ["Leaving out the gem groups docs, check, extras. Bundler's without setting lists them."],
      three_groups("all", "BUNDLE_WITHOUT: \"docs:check:extras\"\n").notes
  end

  def test_the_note_says_that_without_lists_the_group_or_the_groups
    groups = Fledge::Bundle::Groups.new(shipped: [:default], left_out: %i[docs check], with: [], without: %i[docs check], only: [])

    assert_equal "Leaving out the gem group docs. Bundler's without setting lists it.", groups.note([:docs])
    assert_equal "Leaving out the gem groups docs, check. Bundler's without setting lists them.", groups.note(%i[docs check])
  end

  # An app can't ship Fledge's gem, so no build says how to get it a group
  # that holds it.
  def test_the_note_never_offers_a_group_that_holds_fledges_gem
    fledge = FakeGem.build(@dir, "fledge", "1.0.0", platform: "x86_64-linux-gnu")
    notes = -> (gemfile, dependencies) do
      root = FakeProject.write(File.join(@dir, dependencies.join), dependencies: {}, locked: [@foo, @bar, fledge], platforms: ["x86_64-linux"], gemfile:, lock_dependencies: dependencies)
      bundle_at(root).tap { |bundle| names(bundle, LINUX) }.notes
    end
    alone = "group :development do\n  gem \"fledge\"\nend\n"
    beside = "group :development do\n  gem \"fledge\"\n  gem \"foo\"\nend\n"

    assert_empty notes.call(alone, %w[fledge])
    assert_equal ["Leaving out the gem group development. If the app needs a gem of development, move the gem to a group that holds neither fledge nor a gem that needs it, since no app can ship fledge."],
      notes.call(beside, %w[fledge foo])
    assert_equal ["Leaving out the gem groups development, check. If the app needs check, run fledge bundle config set --local with check, and build again."],
      notes.call("#{beside}group :check do\n  gem \"bar\"\nend\n", %w[bar fledge foo])
  end

  # A group whose gem needs Fledge's gem, however many gems between, would
  # ship it too.
  def test_the_note_never_offers_a_group_whose_gem_brings_fledges_gem
    fledge = FakeGem.build(@dir, "fledge", "1.0.0", platform: "x86_64-linux-gnu")
    notes = -> (gemfile, dependencies) do
      root = FakeProject.write(File.join(@dir, dependencies.join), dependencies: {}, locked: [@foo, @bar, fledge], platforms: ["x86_64-linux"], gemfile:,
        lock_dependencies: dependencies, locked_dependencies: { @foo.lock_name => ["bar (>= 0)"], @bar.lock_name => ["fledge (>= 0)"] })
      bundle_at(root).tap { |bundle| names(bundle, LINUX) }.notes
    end

    assert_empty notes.call("group :development do\n  gem \"foo\"\nend\n", %w[foo])
  end

  # The runtime has Bundler, so an app gets it whatever group asks for it.
  def test_bundler_in_a_group_left_out_is_no_gem_the_app_lacks
    bundle = bundle(dependencies: {}, locked: [], gemfile: "group :development do\n  gem \"bundler\"\nend\n", lock_dependencies: ["bundler"])
    names(bundle, LINUX)

    assert_empty bundle.notes
  end

  # An optional group that only lists ships once with lists it too.
  def test_under_only_the_note_names_with_for_an_optional_group_only_lists
    assert_equal ["Leaving out the gem group extras. If the app needs it, run fledge bundle config set --local with extras, and build again."],
      three_groups("optional", "BUNDLE_ONLY: \"default:docs:check:extras\"\n").notes
  end

  # A Ruby the app starts with bundler/setup reads the app's
  # .bundle/config and the person's ~/.bundle/config, and Bundler takes
  # each setting from the first that has it (Bundler::Settings, here in
  # this Ruby, with the person's file named by BUNDLE_USER_CONFIG, as
  # Bundler::Settings#global_config_file reads it); the app's file names
  # its groups even when it leaves none out and asks for none, so the
  # person's without and with change nothing.
  def test_the_apps_groups_win_over_the_persons_bundler_settings_when_there_are_none
    app = File.join(@dir, "app", ".bundle")
    person = File.join(@dir, "home", ".bundle", "config")
    FileUtils.mkdir_p([app, File.dirname(person)])
    File.write(File.join(app, "config"), bundle(dependencies: {}, locked: []).app_files.fetch(".bundle/config"))
    File.write(person, "---\nBUNDLE_WITHOUT: \"default\"\nBUNDLE_WITH: \"extras\"\n")
    names = %w[BUNDLE_CONFIG BUNDLE_USER_CONFIG BUNDLE_IGNORE_CONFIG BUNDLE_WITHOUT BUNDLE_WITH]
    saved = ENV.to_h.slice(*names)
    names.each { |name| ENV.delete(name) }
    ENV["BUNDLE_USER_CONFIG"] = person
    groups = -> (root) { Bundler::Settings.new(Pathname.new(root)).then { |settings| [settings[:without], settings[:with]] } }

    assert_equal [[:default], [:extras]], groups.call(File.join(@dir, "none"))
    assert_equal [[], []], groups.call(app)
  ensure
    names&.each { |name| ENV.delete(name) }
    ENV.update(saved) if saved
  end

  # Bundler's with setting read from the environment, as BUNDLE_WITH
  # gives it for one build.
  def test_bundle_with_in_the_environment_keeps_a_group_in
    ENV["BUNDLE_WITH"] = "check"
    bundle = bundle(dependencies: {}, locked: [@foo, @bar], gemfile: "group :check do\n  gem \"foo\"\nend\ngroup :docs do\n  gem \"bar\"\nend\n",
      lock_dependencies: %w[foo bar])

    assert_equal ["foo 1.0.0"], names(bundle, LINUX)
  ensure
    ENV.delete("BUNDLE_WITH")
  end

  # Bundler's only setting (bundle install --only, BUNDLE_ONLY) narrows the
  # groups bundle exec sets up (Bundler::Definition#requested_groups), so
  # the build ships the groups it lists in place of the default one. The
  # app's Bundler takes the same only, an empty list too.
  def test_bundlers_only_ships_its_groups_in_place_of_the_default_one
    assert_equal ["bar 2.0.0"], names(grouped("all_groups"), LINUX)
    ENV["BUNDLE_ONLY"] = "check"
    narrowed = grouped("only_check")

    assert_equal ["foo 1.0.0"], names(narrowed, LINUX)
    assert_equal({ "WITHOUT" => "default", "WITH" => "", "ONLY" => "check" }, group_settings(narrowed))
    note = "Leaving out the gem group default. If the app needs it, run fledge bundle config set --local only check default, and build again."
    assert_equal [note], narrowed.notes
  ensure
    ENV.delete("BUNDLE_ONLY")
  end

  # Bundler on the target cannot install a gem of a group it sets up that
  # has no build there, so neither can fledge build, which says which
  # setting asks for it.
  def test_a_gem_of_a_group_asked_for_with_no_build_for_the_target_fails_naming_the_setting
    ENV["BUNDLE_WITH"] = "development"
    bundle = bundle(dependencies: {}, locked: [@linux], gemfile: "group :development do\n  gem \"native\"\nend\n",
      lock_dependencies: ["native"])

    error = assert_raises(Fledge::Error) { names(bundle, WINDOWS) }
    assert_includes error.message, "locks no build of native for x64-mingw-ucrt"
    assert_includes error.message, "If the app never needs it, take development out of Bundler's with or only setting, then build again."
  ensure
    ENV.delete("BUNDLE_WITH")
  end

  # Fledge's gem on a gem server holds the Fledge app, so an app that
  # shipped it would carry a second Ruby and all of Fledge.
  def test_fledges_gem_in_a_group_the_app_ships_is_refused
    fledge = FakeGem.build(@dir, "fledge", "1.0.0", platform: "x86_64-linux-gnu")
    bundle = bundle(dependencies: {}, locked: [fledge], platforms: ["x86_64-linux"], gemfile: "gem \"fledge\"\n", lock_dependencies: ["fledge"])
    message = "#{@dir}/my_app/Gemfile lists fledge in a group the app ships (default), and the app would carry a second Ruby and all of Fledge, " \
      "more than 100 MB that its program never runs. Move gem \"fledge\" to a group that doesn't ship, such as development, and build again. " \
      "For an app that builds apps, write build-tools in fledge.kdl."

    assert_equal message, assert_raises(Fledge::Error) { names(bundle, LINUX) }.message
    assert_equal message, assert_raises(Fledge::Error) { bundle.check_locks(LINUX) }.message
  end

  # The refusal comes before the one for a missing build, whose advice,
  # to lock the platform, can't be followed for Fledge's gem.
  def test_fledges_gem_is_refused_before_a_platform_it_has_no_build_for
    fledge = FakeGem.build(@dir, "fledge", "1.0.0", platform: "x86_64-linux-gnu")
    bundle = bundle(dependencies: {}, locked: [fledge], platforms: ["x64-mingw-ucrt"], gemfile: "gem \"fledge\"\n", lock_dependencies: ["fledge"])

    assert_match(/lists fledge in a group the app ships/, assert_raises(Fledge::Error) { names(bundle, WINDOWS) }.message)
  end

  def test_fledges_gem_in_a_group_the_app_leaves_out_ships_nothing
    fledge = FakeGem.build(@dir, "fledge", "1.0.0", platform: "x86_64-linux-gnu")
    bundle = bundle(dependencies: { "foo" => ">= 0" }, locked: [@foo, fledge], platforms: ["x86_64-linux"],
      gemfile: "group :development do\n  gem \"fledge\"\nend\n", lock_dependencies: ["fledge"])

    assert_equal ["foo 1.0.0"], names(bundle, LINUX)
    assert_equal({ "WITHOUT" => "development", "WITH" => "", "ONLY" => "" }, group_settings(bundle))
  end

  def test_fledges_gem_in_a_group_bundlers_with_lists_is_refused_naming_the_setting
    ENV["BUNDLE_WITH"] = "development"
    fledge = FakeGem.build(@dir, "fledge", "1.0.0", platform: "x86_64-linux-gnu")
    bundle = bundle(dependencies: {}, locked: [fledge], platforms: ["x86_64-linux"],
      gemfile: "group :development do\n  gem \"fledge\"\nend\n", lock_dependencies: ["fledge"])

    message = assert_raises(Fledge::Error) { names(bundle, LINUX) }.message

    assert_includes message, "lists fledge in a group the app ships (development)"
    assert_includes message, "Take development out of Bundler's with or only setting, and build again."
  ensure
    ENV.delete("BUNDLE_WITH")
  end

  def test_a_gem_that_brings_fledges_gem_into_the_app_is_named
    fledge = FakeGem.build(@dir, "fledge", "1.0.0", platform: "x86_64-linux-gnu")
    bundle = bundle(dependencies: { "foo" => ">= 0" }, locked: [@foo, fledge], platforms: ["x86_64-linux"],
      locked_dependencies: { @foo.lock_name => ["fledge (>= 0)"] })

    message = assert_raises(Fledge::Error) { names(bundle, LINUX) }.message

    assert_includes message, "foo, which the app ships, depends on fledge"
    assert_includes message, "Take that dependency out of the app, and build again."
  end

  # Fledge's own checkout is a gem named fledge from a folder, which
  # tasks/fledge_app.rb ships as the app.
  def test_a_gem_named_fledge_from_a_folder_ships
    assert_equal ["foo 1.0.0"], names(bundle(name: "fledge", dependencies: { "foo" => ">= 0" }, locked: [@foo]), LINUX)
  end

  def test_a_gem_limited_to_a_ruby_version_follows_the_runtimes
    bundle = bundle(dependencies: {}, locked: [@foo, @bar],
      gemfile: "gem \"foo\", platforms: :mri_40\ngem \"bar\", platforms: :ruby_33\n", lock_dependencies: %w[bar foo])

    assert_equal ["foo 1.0.0"], names(bundle, LINUX)
    assert_empty names(bundle, WINDOWS)
  end

  def test_a_platform_the_lockfile_does_not_lock_is_refused
    bundle = bundle(dependencies: {}, locked: [], platforms: ["x86_64-darwin-25", "x86_64-linux-gnu"])

    assert_empty names(bundle, LINUX)
    error = assert_raises(Fledge::Error) { names(bundle, DARWIN) }
    assert_equal "#{@dir}/my_app/Gemfile.lock locks no gems for arm64-darwin. Run fledge bundle lock --add-platform arm64-darwin, then build again.",
      error.message
  end

  def test_the_lockfile_is_read_as_a_frozen_one_whatever_the_environment_says
    frozen = ENV.delete("BUNDLE_FROZEN")
    bundle = bundle(dependencies: {}, locked: [], platforms: ["java"])

    error = assert_raises(Fledge::Error) { names(bundle, LINUX) }
    assert_includes error.message, "Gemfile.lock locks no gems for x86_64-linux"
  ensure
    ENV["BUNDLE_FROZEN"] = frozen if frozen
  end

  def test_a_gem_without_a_checksum_is_refused
    bundle = bundle(dependencies: { "foo" => ">= 0" }, locked: [@foo], checksums: false)

    error = assert_raises(Fledge::Error) { names(bundle, LINUX) }
    assert_equal "#{@dir}/my_app/Gemfile.lock has no checksum for foo (1.0.0), which x86_64-linux needs, and Fledge checks every gem it " \
      "ships. Run fledge bundle lock --add-checksums, then build again.", error.message
  end

  def test_a_gemfile_asking_for_another_ruby_is_refused
    root = FakeProject.write(@dir, dependencies: {}, locked: [], gemfile: "ruby \"~> 3.3.0\"\n")
    lock = File.join(root, "Gemfile.lock")
    File.write(lock, File.read(lock).sub("BUNDLED WITH", "RUBY VERSION\n  ruby 3.3.6\n\nBUNDLED WITH"))
    bundle = bundle_at(root)

    error = assert_raises(Fledge::Error) { names(bundle, LINUX) }
    assert_equal "#{@dir}/my_app/Gemfile asks for Ruby ~> 3.3.0, and Fledge's runtime for x86_64-linux is Ruby 4.0.9.", error.message
  end

  # A .ruby-version names a preview 4.1.0-preview1, which Bundler reads
  # as 4.1.0.preview1 (Bundler::RubyVersion#normalize_version) and
  # compares with Gem.ruby_version: 4.1.0.preview1 on the preview,
  # 4.1.0.dev on a build of Ruby's master (Fledge::RuntimeContents#ruby_version).
  def test_a_gemfile_naming_a_preview_by_its_ruby_version_file_fits_that_preview_alone
    root = FakeProject.write(@dir, dependencies: {}, locked: [], gemfile: "ruby file: \".ruby-version\"\n")
    File.write(File.join(root, ".ruby-version"), "4.1.0-preview1\n")
    lock = File.join(root, "Gemfile.lock")
    File.write(lock, File.read(lock).sub("BUNDLED WITH", "RUBY VERSION\n  ruby 4.1.0.preview1\n\nBUNDLED WITH"))
    bundle = bundle_at(root)
    gems = lambda do |platform, version|
      bundle.gems_for(platform, ruby_version: version, patchlevel: "-1", bundler: "4.0.22", arch: FakeRuntime::ARCH.fetch(platform.name))
    end

    assert_empty gems.call(LINUX, "4.1.0.preview1")
    error = assert_raises(Fledge::Error) { gems.call(WINDOWS, "4.1.0.dev") }
    assert_equal "#{@dir}/my_app/Gemfile asks for Ruby 4.1.0.preview1, and Fledge's runtime for x64-mingw-ucrt is Ruby 4.1.0.dev.", error.message
    assert_raises(Fledge::Error) { gems.call(LINUX, "4.1.0") }
  end

  # Bundler gives a Gemfile's ruby patch level -1 when the first version
  # it names is a prerelease, and the running Ruby its RUBY_PATCHLEVEL
  # (Bundler::RubyVersion#initialize and .system); Bundler before 4.1
  # refuses a patch level that differs, and 4.1 compares none
  # (RubyVersion#diff). So the same Gemfile starts on a preview, whose
  # patch level is -1, under either, and on a release, whose patch level
  # is 0, only under 4.1, whichever Bundler runs fledge build. The
  # lockfile's RUBY VERSION carries the Gemfile's patch level, which the
  # Bundler of these tests, before 4.1, would otherwise unlock.
  def test_a_gemfiles_patch_level_is_judged_as_the_apps_bundler_judges_it
    gems = lambda do |ruby, version, patchlevel, bundler, locked: patchlevel|
      root = FakeProject.write(@dir, dependencies: {}, locked: [], gemfile: "ruby #{ruby}\n")
      lock = File.join(root, "Gemfile.lock")
      File.write(lock, File.read(lock).sub("BUNDLED WITH", "RUBY VERSION\n  ruby #{version}p#{locked}\n\nBUNDLED WITH"))
      bundle_at(root).gems_for(LINUX, ruby_version: version, patchlevel:, bundler:, arch: "x86_64-linux")
    end
    prerelease_first = "\">= 4.1.0.a\", \"< 4.2\""

    assert_empty gems.call(prerelease_first, "4.1.0.preview1", "-1", "4.0.22")
    assert_empty gems.call(prerelease_first, "4.1.0", "-1", "4.0.22"), "a runtime that records no description, as Bundler 4.0 on it"
    assert_empty gems.call(prerelease_first, "4.1.0", "0", "4.1.0.beta3", locked: "-1")
    assert_empty gems.call("\"< 4.2\", \">= 4.1.0.a\"", "4.1.0", "0", "4.0.22")
    assert_empty gems.call("\"4.1.0\", patchlevel: \"0\"", "4.1.0", "0", "4.0.22")
    error = assert_raises(Fledge::Error) { gems.call(prerelease_first, "4.1.0", "0", "4.0.22", locked: "-1") }
    assert_equal "#{@dir}/my_app/Gemfile asks for Ruby >= 4.1.0.a, < 4.2 at patch level -1, and Fledge's runtime for x86_64-linux is " \
      "Ruby 4.1.0 at patch level 0, which the app's Bundler, 4.0.22, refuses. Bundler before 4.1 asks for patch level -1 " \
      "when the first version a Gemfile's ruby names is a prerelease; name a release first, as in ruby \"< 4.2\", \">= 4.1.0.a\".",
      error.message
    assert_raises(Fledge::Error) { gems.call("\"4.1.0\", patchlevel: \"5\"", "4.1.0", "0", "4.0.22", locked: "5") }
    assert_empty gems.call("\"4.1.0\", patchlevel: \"5\"", "4.1.0", "0", "4.1.0.beta3", locked: "5")
  end

  def test_a_lockfile_the_gemfile_has_moved_past_is_refused_in_bundlers_words
    root = FakeProject.write(@dir, dependencies: {}, locked: [], gemfile: "gem \"foo\"\n")

    error = assert_raises(Fledge::Error) { bundle_at(root) }
    assert_match(/\ABundler can't read #{Regexp.escape(File.join(root, 'Gemfile'))} and #{Regexp.escape(File.join(root, 'Gemfile.lock'))}:\n/, error.message)
    assert error.message.end_with?("\nWithout Bundler of your own, run that command as fledge bundle."), error.message
    assert_includes error.message, "* foo"
  end

  # bundle lock --add-checksums leaves the entry of a gem's build empty
  # when Bundler did not install that build and its gem server lists no
  # checksum for it, as for a gem only in vendor/cache (Bundler 4.0.20's
  # Bundler::Definition#add_checksums); Bundler's own advice, to run
  # bundle install elsewhere, does not fill it.
  def test_an_empty_checksum_entry_says_how_to_fill_it
    root = FakeProject.write(@dir, dependencies: { "native" => ">= 0" }, locked: [@linux, @darwin])
    lockfile = File.join(root, "Gemfile.lock")
    File.write(lockfile, File.read(lockfile).sub(" sha256=#{@linux.sha256}", ""))
    FileUtils.mkdir_p(File.join(root, "vendor", "cache"))
    File.write(File.join(root, "vendor", "cache", "native-1.0.gem"), "")

    error = assert_raises(Fledge::Error) { bundle_at(root) }

    assert_includes error.message, "Your lockfile has an empty CHECKSUMS entry for \"native\""
    assert error.message.end_with?("\nfledge bundle lock --add-checksums fills a gem's entry only for a build Bundler installed on this computer, " \
      "or one its gem server lists a checksum for. Write the SHA-256 of each of native's .gem files after its entry in #{lockfile}'s " \
      "CHECKSUMS section, as sha256=HEX (shasum -a 256 vendor/cache/native-*.gem prints them), then build again."), error.message
  end

  # A default gem's own version, which a preview Ruby ships ahead of
  # every gem server, has no .gem file anywhere to hash.
  def test_an_empty_checksum_entry_with_nothing_to_hash_says_to_pin_a_released_version
    root = FakeProject.write(@dir, dependencies: { "native" => ">= 0" }, locked: [@linux, @darwin])
    lockfile = File.join(root, "Gemfile.lock")
    File.write(lockfile, File.read(lockfile).sub(" sha256=#{@linux.sha256}", ""))

    error = assert_raises(Fledge::Error) { bundle_at(root) }

    assert_includes error.message, "Your lockfile has an empty CHECKSUMS entry for \"native\""
    assert_includes error.message, "vendor/cache has no native .gem file to hash"
    assert_includes error.message, "Pin native in the Gemfile to a released version (gem \"native\", \"~> X.Y\""
    refute_includes error.message, "shasum"
  end

  def test_a_gemfile_without_a_lockfile_says_to_lock_it
    root = FakeProject.write(@dir, dependencies: {}, locked: [])
    File.delete(File.join(root, "Gemfile.lock"))

    error = assert_raises(Fledge::Error) { bundle_at(root) }
    assert_equal "#{root}/Gemfile has no lockfile at #{root}/Gemfile.lock. Run fledge bundle lock, then build again.", error.message
  end

  # A project whose Gemfile takes "elsewhere" from the folder +path+, which
  # the lockfile's PATH section names.
  def path_project(path: "../elsewhere", folder: "elsewhere", extensions: [])
    FileUtils.mkdir_p(File.join(@dir, folder))
    File.write(File.join(@dir, folder, "elsewhere.gemspec"),
      "Gem::Specification.new { |s| s.name = 'elsewhere'; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; " \
        "s.extensions = #{extensions.inspect}; s.files = [] }\n")
    root = FakeProject.write(@dir, dependencies: {}, locked: [], gemfile: "gem \"elsewhere\", path: #{path.inspect}\n",
      lock_dependencies: ["elsewhere!"])
    lock = File.join(root, "Gemfile.lock")
    text = File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  elsewhere (1.0)\n")
    File.write(lock, "PATH\n  remote: #{path}\n  specs:\n    elsewhere (1.0)\n\n#{text}")
    root
  end

  # Bundler's own way to ship a path gem from outside the project is to
  # copy it to vendor/cache/NAME (bundle cache --all), which a Bundler that
  # finds it uses in place of the original path.
  def test_a_gem_from_a_folder_outside_the_project_ships_where_bundler_looks_for_its_copy
    gem = gems(bundle_at(path_project), LINUX).last

    assert_equal Fledge::PathGem.new(name: "elsewhere", version: "1.0", folder: File.join(@dir, "elsewhere"),
      app_path: "vendor/cache/elsewhere", glob: "{,*,*/*}.gemspec", inside: false), gem
  end

  def test_a_gem_outside_the_project_comes_from_the_developers_own_copy_in_vendor_cache_when_there_is_one
    root = path_project
    FileUtils.mkdir_p(File.join(root, "vendor", "cache"))
    FileUtils.mv(File.join(@dir, "elsewhere"), File.join(root, "vendor", "cache", "elsewhere"))

    gem = gems(bundle_at(root), LINUX).last

    assert_equal [File.join(root, "vendor", "cache", "elsewhere"), "vendor/cache/elsewhere"], [gem.folder, gem.app_path]
  end

  def test_a_gem_outside_the_project_that_is_not_there_names_the_gem_and_what_to_do
    root = path_project
    FileUtils.rm_rf(File.join(@dir, "elsewhere"))

    error = assert_raises(Fledge::Error) { names(bundle_at(root), LINUX) }
    assert_equal "#{@dir}/my_app/Gemfile.lock takes elsewhere from #{File.join(@dir, 'elsewhere')}, outside the project, and that folder is not " \
      "there. Check out elsewhere there, or move it into the project, or take it from a gem server.", error.message
  end

  def test_a_gem_outside_the_project_whose_path_names_no_folder_is_refused
    root = path_project(path: "../elsewhere/..", folder: "elsewhere")

    error = assert_raises(Fledge::Error) { names(bundle_at(root), LINUX) }
    assert_includes error.message, "takes elsewhere from ../elsewhere/.., outside the project, and a path that ends in \"..\" names no folder"
  end

  def test_a_path_gem_inside_the_project_ships_with_it_unless_it_has_an_extension
    root = path_project(path: "gems/elsewhere", folder: "my_app/gems/elsewhere")

    assert_empty gems(bundle_at(root), LINUX)
  end

  # What a build leaves for the project to ship, it can still find by
  # name, to read the gem's files where they are.
  def test_finds_a_path_gem_inside_the_project_by_name_and_no_gem_from_anywhere_else
    inside = bundle_at(path_project(path: "gems/elsewhere", folder: "my_app/gems/elsewhere"))
    assert_nil inside.project_gem("elsewhere"), "before the app's gems are chosen"
    gems(inside, LINUX)

    assert_equal Fledge::PathGem.new(name: "elsewhere", version: "1.0", folder: File.join(@dir, "my_app/gems/elsewhere"),
      app_path: "gems/elsewhere", glob: "{,*,*/*}.gemspec", inside: true), inside.project_gem("elsewhere")
    assert_nil inside.project_gem("nowhere")
    reached = -> (root, name) { bundle_at(root).tap { |bundle| gems(bundle, LINUX) }.project_gem(name) }
    assert_nil reached.call(path_project, "elsewhere"), "a folder outside the project"
    assert_nil reached.call(git_project, "g"), "a checkout"
    assert_nil reached.call(FakeProject.write(@dir, name: "other", dependencies: { "native" => ">= 0" }, locked: [@linux]), "native"), "a gem server"
  end

  # A gem in a folder of the project that gives Fledge nothing to build or
  # write ships with the project's files, unless one of them is compiled:
  # then it goes through the steps the others do, and the part of the build
  # that sees the project's files says so.
  def test_every_path_gem_inside_the_project_the_app_gets_is_listed_though_gems_for_leaves_it_out
    inside = bundle_at(path_project(path: "gems/elsewhere", folder: "my_app/gems/elsewhere"))

    assert_empty gems(inside, LINUX)
    assert_equal [".", "gems/elsewhere"], inside.project_gems.map(&:app_path).sort, "the project is a gem too"
    reached = -> (root) { bundle_at(root).tap { |bundle| gems(bundle, LINUX) }.project_gems.map(&:app_path) }
    assert_equal ["."], reached.call(path_project), "a folder outside the project"
    assert_equal ["."], reached.call(git_project), "a checkout"
  end

  # Bundler never compiles a path gem's extension; bundle exec loads what
  # the developer last compiled there, for their own Ruby.
  def test_a_path_gem_with_an_extension_is_compiled_for_the_runtimes_ruby_wherever_it_is
    inside = path_project(path: "gems/elsewhere", folder: "my_app/gems/elsewhere", extensions: ["ext/e/extconf.rb"])
    gem = gems(bundle_at(inside), LINUX).grep(Fledge::PathGem).first

    assert_equal [true, "gems/elsewhere"], [gem.inside, gem.app_path]

    root = FakeProject.write(@dir, name: "ext_app", dependencies: {}, locked: [])
    File.write(File.join(root, "ext_app.gemspec"), File.read(File.join(root, "ext_app.gemspec"))
      .sub("spec.bindir", "spec.extensions = [\"ext/ext_app/extconf.rb\"]\n  spec.bindir"))
    own = gems(bundle_at(root), LINUX)

    assert_equal [[".", true]], own.map { |candidate| [candidate.app_path, candidate.inside] }
  end

  # A project whose Gemfile takes "g" from git, locked at +revision+,
  # with +options+ (tag, glob, submodules) in its GIT section.
  def git_project(revision: "a" * 40, options: "  tag: v1.0\n  glob: gems/*/*.gemspec\n")
    root = FakeProject.write(@dir, dependencies: {}, locked: [],
      gemfile: "gem \"g\", git: \"https://example.com/repo.git\", tag: \"v1.0\", glob: \"gems/*/*.gemspec\"\n",
      lock_dependencies: ["g!"])
    lock = File.join(root, "Gemfile.lock")
    text = File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  g (1.0)\n")
    File.write(lock, "GIT\n  remote: https://example.com/repo.git\n  revision: #{revision}\n#{options}  specs:\n    g (1.0)\n\n#{text}")
    root
  end

  # A gem's name is a file's in the cache, and a folder's in a build.
  def test_a_locked_name_that_would_be_a_path_is_refused
    root = FakeProject.write(@dir, dependencies: { "foo" => ">= 0" }, locked: [@foo, @bar], locked_dependencies: { @foo.lock_name => ["bar (>= 0)"] })
    lock = File.join(root, "Gemfile.lock")
    File.write(lock, File.read(lock).gsub("bar", "../../bar"))

    error = assert_raises(Fledge::Error) { names(bundle_at(root), LINUX) }

    assert_equal "#{@dir}/my_app/Gemfile.lock locks \"../../bar-2.0.0\", which can't be the name of a gem. Run fledge bundle lock, then build again.", error.message
  end

  # The lockfile's revision pins a git gem, as its checksum pins a .gem.
  def test_a_gem_from_git_is_taken_at_the_revision_the_lockfile_locks
    gems = gems(bundle_at(git_project), LINUX)

    assert_equal [
Fledge::GitGem.new(name: "g", version: "1.0", uri: "https://example.com/repo.git", revision: "a" * 40,
  glob: "gems/*/*.gemspec", ref: "tag v1.0", submodules: false,),
], gems
  end

  def test_a_git_gem_without_a_full_revision_is_refused
    error = assert_raises(Fledge::Error) { names(bundle_at(git_project(revision: "abc1234")), LINUX) }

    assert_equal "#{@dir}/my_app/Gemfile.lock takes g from https://example.com/repo.git without pinning it to a commit (its revision is " \
      "\"abc1234\"), and Fledge ships a git gem only at the full commit the lockfile locks. Run fledge bundle lock, then build again.",
      error.message
  end

  def test_a_git_gem_that_asks_for_submodules_carries_the_request_to_its_checkout
    root = git_project(options: "  tag: v1.0\n  glob: gems/*/*.gemspec\n  submodules: true\n")
    File.write(File.join(root, "Gemfile"), File.read(File.join(root, "Gemfile")).sub("glob: \"gems/*/*.gemspec\"", "glob: \"gems/*/*.gemspec\", submodules: true"))

    assert_equal [true], gems(bundle_at(root), LINUX).map(&:submodules)
    assert_equal [false], gems(bundle_at(git_project), LINUX).map(&:submodules)
  end

  # bundle config build.NAME, at any level Bundler reads, as Bundler
  # passes it to the gem's extconf.rb (Bundler::GemInstaller#spec_settings).
  def test_build_options_are_bundlers_split_as_a_shell_would
    root = FakeProject.write(@dir, dependencies: {}, locked: [])
    FileUtils.mkdir_p(File.join(root, ".bundle"))
    File.write(File.join(root, ".bundle", "config"), "---\nBUNDLE_BUILD__NOKOGIRI: \"--use-system-libraries --with-opt='a b'\"\n")

    bundle = bundle_at(root)

    assert_equal ["--use-system-libraries", "--with-opt=a b"], bundle.build_args("nokogiri")
    assert_empty bundle.build_args("other")
  end

  def test_the_app_folder_gets_bundlers_settings_and_evaluated_gemspecs
    bundle = bundle(dependencies: {}, locked: [])

    files = bundle.app_files

    assert_equal [".bundle/config", "my_app.gemspec"], files.keys
    assert_equal "---\nBUNDLE_VERSION: \"system\"\nBUNDLE_FROZEN: \"true\"\nBUNDLE_PATH__SYSTEM: \"true\"\n" \
      "BUNDLE_AUTO_INSTALL: \"false\"\nBUNDLE_WITHOUT: \"\"\nBUNDLE_WITH: \"\"\nBUNDLE_ONLY: \"\"\n", files.fetch(".bundle/config")
    spec = Gem::Specification.from_yaml(Gem::Specification.load(File.join(@dir, "my_app", "my_app.gemspec")).to_yaml)
    evaluated = files.fetch("my_app.gemspec")
    refute_includes evaluated, "IO.popen"
    assert_includes evaluated, "s.name = \"my_app\".freeze"
    assert_equal spec.name, eval(evaluated, binding, "my_app.gemspec").name
  end

  # Under bundle exec, Bundler evaluates the project's Gemfile and then
  # its gemspec at every start, so the files the gemspec requires or
  # loads are loaded before the program's first line; the shipped
  # gemspec requires and loads the same files, in the same order, by
  # paths from its own folder, and nothing from outside the project.
  # Which files those are, the gemspec loads collaborator says, given
  # the Gemfile (test/integration/gemspec_loads_test.rb).
  def test_the_evaluated_gemspec_requires_and_loads_the_project_files_its_evaluation_did
    root = FakeProject.write(@dir, name: "versioned_app")
    edition = File.join(root, "lib", "versioned_app", "edition.rb")
    version = File.join(root, "lib", "versioned_app", "version.rb")
    outside = File.join(@dir, "elsewhere.rb")
    FileUtils.mkdir_p(File.dirname(version))
    FileUtils.touch([edition, version, outside])
    asked = []
    loads = lambda do |path, gemfile:|
      asked << [File.realpath(path), File.realpath(gemfile)]
      [["require", outside], ["load", outside], ["require", edition], ["load", version]]
    end

    evaluated = bundle_at(root, gemspec_loads: loads).app_files.fetch("versioned_app.gemspec")

    assert_equal [[File.realpath(File.join(root, "versioned_app.gemspec")), File.realpath(File.join(root, "Gemfile"))]], asked
    assert_includes evaluated, "\nrequire_relative \"lib/versioned_app/edition\"\n" \
      "load File.expand_path(\"lib/versioned_app/version.rb\", __dir__)\n\nGem::Specification.new do |s|\n"
    refute_includes evaluated, "elsewhere"
  end

  def test_leaves_bundlers_own_root_as_it_found_it
    before = Bundler.root
    bundle(dependencies: {}, locked: [])

    assert_equal before, Bundler.root
  end

  # bundle exec runs the Bundler a lockfile's BUNDLED WITH names, which
  # bundle install installed, in place of Ruby's own
  # (Bundler::SelfManager at Bundler 4.0.20), so the built app ships it,
  # fetched from RubyGems.org, where Bundler fetches it, and checked
  # against the lockfile's checksum, as every gem is.
  def test_the_bundler_a_lockfile_names_ships_in_place_of_the_runtimes_own
    bundler = FakeGem.build(@dir, "bundler", "4.0.19")
    bundle = bundle(dependencies: {}, locked: [], bundled_with: "4.0.19", bundler:)

    gem = bundle.bundler_for("4.0.20", ruby_version: "4.0.9")

    assert_equal ["bundler", "4.0.19", "ruby", "https://rubygems.org/", bundler.sha256],
      [gem.name, gem.version, gem.platform, gem.remote, gem.sha256]
    assert_nil bundle.bundler_for("4.0.19", ruby_version: "4.0.9"), "the runtime's own Bundler is the lockfile's"
  end

  # Bundler fetches the Bundler a lockfile names from RubyGems.org through
  # the mirror its settings give that server (Bundler::SelfManager#remote_specs
  # and Bundler::Source::Rubygems::Remote).
  def test_the_lockfiles_bundler_comes_through_bundlers_mirror_of_rubygems_org
    bundler = FakeGem.build(@dir, "bundler", "4.0.19")
    bundle = bundle(dependencies: {}, locked: [], bundled_with: "4.0.19", bundler:)
    FileUtils.mkdir_p(File.join(@dir, "my_app", ".bundle"))
    File.write(File.join(@dir, "my_app", ".bundle", "config"), "---\nBUNDLE_MIRROR__HTTPS://RUBYGEMS__ORG/: \"http://127.0.0.1:9/\"\n")

    assert_equal "http://127.0.0.1:9/", bundle.bundler_for("4.0.20", ruby_version: "4.0.9").remote
  end

  # Bundler keeps its own version when its version setting is system,
  # switches to one the setting names, and never to a development
  # build's (Bundler::SelfManager#find_restart_version and #released?).
  def test_bundlers_version_setting_and_development_builds_keep_or_choose_the_bundler
    bundler = FakeGem.build(@dir, "bundler", "4.0.19")
    project = FakeProject.write(@dir, bundled_with: "4.0.19", bundler:)
    FileUtils.mkdir_p(File.join(project, ".bundle"))
    settings = File.join(project, ".bundle", "config")
    File.write(settings, "---\nBUNDLE_VERSION: \"system\"\n")

    assert_nil bundle_at(project).bundler_for("4.0.20", ruby_version: "4.0.9")
    File.write(settings, "---\nBUNDLE_VERSION: \"4.0.18\"\n")
    error = assert_raises(Fledge::Error) { bundle_at(project).bundler_for("4.0.20", ruby_version: "4.0.9") }
    assert_includes error.message, "no checksum for bundler (4.0.18)"
    development = bundle(name: "edge_app", dependencies: {}, locked: [], bundled_with: "4.1.0.dev")
    assert_nil development.bundler_for("4.0.20", ruby_version: "4.0.9")
  end

  # Bundler writes its own entry in CHECKSUMS only from its .gem file in
  # the gem cache (Bundler::LockfileGenerator#bundler_checksum), which a
  # Ruby's own Bundler, a default gem, does not have. bundle install
  # installs the locked Bundler as a gem, which puts the .gem there.
  def test_a_lockfile_without_its_bundlers_checksum_is_refused
    bundle = bundle(dependencies: {}, locked: [], bundled_with: "4.0.19")

    error = assert_raises(Fledge::Error) { bundle.bundler_for("4.0.20", ruby_version: "4.0.9") }
    assert_equal "#{@dir}/my_app/Gemfile.lock has no checksum for bundler (4.0.19), the Bundler bundle exec runs the app with, and Fledge " \
      "checks every gem it ships. Run fledge bundle install, which installs that Bundler and records its checksum, then " \
      "build again. A Bundler before 4.0.11 records none: run fledge bundle update --bundler, which locks the latest one.", error.message
  end

  # bundle install falls back to the Bundler that runs it when RubyGems.org
  # has no build of the locked one for the running Ruby
  # (Bundler::SelfManager#install_and_restart_with), and bundle exec then
  # runs that one.
  def test_a_locked_bundler_that_excludes_the_runtimes_ruby_gives_way_to_the_runtimes
    bundler = FakeGem.build(@dir, "bundler", "2.3.27", required_ruby_version: "< 3.4")
    bundle = bundle(dependencies: {}, locked: [], bundled_with: "2.3.27", bundler:)
    requirement = -> (_gem) { Gem::Package.new(bundler.path).spec.required_ruby_version }

    assert_nil bundle.bundler_for("4.0.20", ruby_version: "4.0.9", &requirement)
    assert_equal "2.3.27", bundle.bundler_for("4.0.20", ruby_version: "3.3.10", &requirement).version
  end
end
