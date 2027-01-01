# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gem_app_build"

# What fledge build says of a gem that Fledge wrote for an app, when another
# app gets it (issue 733). The gem holds that whole app, and can't be
# required as a library.
class WholeAppGemsTest < Minitest::Test
  include GemAppBuild

  # The files by which Fledge knows such a gem, as every release since
  # 0.32.0, the first that wrote one, has written them. People have published
  # them, so a later Fledge has to know these very bytes.
  RELEASED = {
    "exe/alibi" => "#!/usr/bin/env ruby\n# Written by fledge build: starts Alibi with the words it was given.\n",
    "lib/fledge_app/alibi.rb" => "# Written by fledge build: alibi is the command this gem installs, and has no library.\n",
    "libexec/fledge.cfg" => "",
  }.freeze

  PLATFORMS = {
    "arm64-darwin" => "arm64-darwin",
    "x86_64-linux" => "x86_64-linux-gnu",
    "aarch64-linux" => "aarch64-linux-gnu",
    "x86_64-linux-musl" => "x86_64-linux-musl",
    "aarch64-linux-musl" => "aarch64-linux-musl",
    "x64-mingw-ucrt" => "x64-mingw-ucrt",
    "aarch64-mingw-ucrt" => "aarch64-mingw-ucrt",
  }.freeze

  def alibi(platform: "x86_64-linux-gnu", files: RELEASED, **)
    FakeGem.build(@gems, "alibi", "1.2.3", platform:, files:, executables: ["alibi"], **)
  end

  def warnings(err) = err.lines.grep(/whole app/)

  def test_a_gem_that_holds_a_whole_app_ships_with_a_warning_on_every_platform
    assert_equal Fledge::Platform.names.sort, PLATFORMS.keys.sort
    root = project(dependencies: {}, locked: PLATFORMS.values.map { |platform| alibi(platform:) }, gemfile: "gem \"alibi\"\n", lock_dependencies: ["alibi"])

    PLATFORMS.each do |target, platform|
      _, err, status = build(root, "--target", target)

      assert_equal 0, status, err
      assert_equal [
        "fledge build: warning: alibi 1.2.3 (#{platform}) holds a whole app, with a Ruby, and MyApp will have all of it. " \
          "A require of alibi's library stops with a LoadError. " \
          "If MyApp needs the library, use the gem that alibi's project publishes it as, under another name, if there is one. " \
          "If MyApp doesn't run alibi's commands, move alibi to a Gemfile group that doesn't ship.\n",
      ], warnings(err), target
      assert_path_exists Dir.glob(File.join(@dir, "dist/MyApp-#{target}/**/gems/alibi-1.2.3-#{platform}/libexec/fledge.cfg")).first.to_s
    end
  end

  # Moving the gem to a group that doesn't ship does nothing while another
  # gem of the app's brings it, so the warning says which do.
  def test_the_warning_names_each_gem_that_brings_the_app
    checker = FakeGem.build(@gems, "checker", dependencies: { "alibi" => ">= 0" })
    kit = FakeGem.build(@gems, "kit", dependencies: { "checker" => ">= 0" })
    root = project(dependencies: { "kit" => ">= 0" }, locked: [alibi, checker, kit],
      locked_dependencies: { checker.lock_name => ["alibi (>= 0)"], kit.lock_name => ["checker (>= 0)"] })

    _, err, status = build(root)

    assert_equal 0, status, err
    assert_equal [
      "fledge build: warning: alibi 1.2.3 (x86_64-linux-gnu) holds a whole app, with a Ruby, and MyApp will have all of it. checker depends on it. " \
        "A require of alibi's library stops with a LoadError. " \
        "If MyApp or checker needs the library, use the gem that alibi's project publishes it as, under another name, if there is one. " \
        "If MyApp doesn't run alibi's commands, move alibi to a Gemfile group that doesn't ship. " \
        "alibi still ships for as long as checker ships and depends on it.\n",
    ], warnings(err)
  end

  def test_the_projects_own_gemspec_is_among_what_brings_the_app
    checker = FakeGem.build(@gems, "checker", dependencies: { "alibi" => ">= 0" })
    root = project(dependencies: { "alibi" => ">= 0", "checker" => ">= 0" }, locked: [alibi, checker],
      locked_dependencies: { checker.lock_name => ["alibi (>= 0)"] })

    _, err, = build(root)

    assert_equal [["checker", "my_app"]], warnings(err).map { |line| line[/all of it\. (\w+ and \w+) depend on it\./, 1].to_s.split(" and ").sort }
  end

  def test_the_warning_comes_before_anything_is_compiled
    gem = alibi
    app = Fledge::App.at(project(dependencies: {}, locked: [gem], gemfile: "gem \"alibi\"\n", lock_dependencies: ["alibi"]))
    linux = Fledge::Platform.find("x86_64-linux")
    steps = []
    compiler = lambda do |packages, **|
      steps << "compiled"
      packages
    end
    fetcher = Struct.new(:path) { def fetch(_gem) = path }.new(gem.path)
    bundle = Fledge::Bundle.new(app, gemspec_loads: NO_GEMSPEC_LOADS)
    runtime = Fledge::RuntimeContents.read(File.join(@runtimes, Fledge::Runtimes.file_name(linux)))

    Fledge::AppGems.new(app:, bundle:, fetcher:, checkouts: nil, compiler:).for(linux, runtime:) { |warning| steps << warning[/holds a whole app/] }

    assert_equal ["holds a whole app", "compiled"], steps
  end

  def test_one_that_only_a_group_that_does_not_ship_has_brings_no_warning
    root = project(dependencies: {}, locked: [alibi], gemfile: "group :development do\n  gem \"alibi\"\nend\n", lock_dependencies: ["alibi"])

    _, err, status = build(root)

    assert_equal [0, []], [status, warnings(err)], err
  end

  def test_a_library_with_a_file_of_that_name_that_fledge_did_not_write_brings_no_warning
    library = alibi(files: RELEASED.merge("lib/fledge_app/alibi.rb" => "module Alibi; end\n"))
    root = project(dependencies: {}, locked: [library], gemfile: "gem \"alibi\"\n", lock_dependencies: ["alibi"])

    _, err, status = build(root)

    assert_equal [0, []], [status, warnings(err)], err
  end
end
