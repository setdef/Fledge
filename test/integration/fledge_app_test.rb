# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shared_builds"
require_relative "../../tasks/fledge_app"
require "digest"
require "open3"
require "stringio"

# Fledge built as a Fledge app from this checkout (tasks/fledge_app.rb),
# on the runtime the other integration tests build on, and that app's
# fledge building examples/hello on a computer whose PATH leads to no
# Ruby, Bundler, or compiler.
#
# It needs the runtime, as test/integration/native_build_test.rb finds it,
# and a compiler for the gems of Fledge's Gemfile.lock that compile. Without a
# runtime it skips, unless FLEDGE_REQUIRE_RUNTIME is set, as CI sets it.
#
# It asks no server (issue 614), so it needs bundle install, and the crates
# of the Rust gems: run bundle exec ruby tasks/app_downloads.rb first.
class FledgeAppBuildTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  # A proxy nothing listens on, so that a command that asks a server fails
  # though the server answers.
  REFUSED = "http://127.0.0.1:9"
  OFFLINE = { "http_proxy" => REFUSED, "https_proxy" => REFUSED, "no_proxy" => "" }.freeze

  def setup
    @platform = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.join(ROOT, "tmp", "runtime"))
    name = Fledge::Runtimes.file_name(@platform)
    need("no #{name} in #{@runtimes}; run bundle exec rake runtime") unless File.file?(File.join(@runtimes, name))
  rescue Fledge::Error => e
    need(e.message)
  end

  def need(message)
    flunk message if ENV["FLEDGE_REQUIRE_RUNTIME"]
    skip message
  end

  def test_the_apps_fledge_prints_its_version_with_no_ruby_in_reach
    out, status = Open3.capture2e(bare, fledge, "--version", unsetenv_others: true)

    assert_equal [0, "fledge #{Fledge::VERSION}\n"], [status.exitstatus, out]
  end

  def test_the_apps_fledge_builds_an_app_that_runs_with_no_ruby_in_reach
    Dir.mktmpdir do |dir|
      project = File.join(dir, "hello")
      FileUtils.cp_r(File.join(ROOT, "examples", "hello"), project)
      env = bare.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => File.join(dir, "cache"))

      out, err, status = Open3.capture3(env, fledge, "build", "--out", File.join(dir, "dist"), project, unsetenv_others: true)
      assert_equal 0, status.exitstatus, err
      assert_equal "#{File.join(dir, 'dist', "Hello-#{@platform}#{@platform.archive_extension}")}\n", out.lines.first

      hello, ran = Open3.capture2e(bare, File.join(dir, "dist", "Hello-#{@platform}", @platform.executable("Hello")), unsetenv_others: true)
      assert_equal 0, ran.exitstatus, hello
      assert_match(/\AHello from Ruby 4\.1\.\d+ on /, hello)
    end
  end

  # A developer with no Ruby installs and locks a project's gems with the
  # app's Bundler, builds, and leaves the app as it was.
  def test_the_apps_fledge_bundle_locks_gems_and_changes_nothing_in_the_app
    Dir.mktmpdir do |dir|
      project = glossary_project(dir)
      # RubyGems finds its system's gemrc by SystemDrive, which every Windows sets.
      env = bare.merge(ENV.slice("SystemDrive"), "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1",
        "XDG_CACHE_HOME" => File.join(dir, "cache"), "HOME" => dir, "USERPROFILE" => dir)
      before = contents(built)

      [%w[bundle install --local], %w[build --out dist]].each do |words|
        out, status = Open3.capture2e(env, fledge, *words, chdir: project, unsetenv_others: true)

        assert_equal 0, status.exitstatus, out
      end
      said, status = Open3.capture2e(env, fledge, "bundle", "exec", "ruby", "-e", "require 'glossary'; exit 3", chdir: project,
        unsetenv_others: true)

      assert_equal 3, status.exitstatus, said
      refute_empty Dir.glob("fledge/bundle/*/gems/glossary-1.0.0", base: File.join(dir, "cache"))
      assert_equal before, contents(built)
    end
  end

  # A project in +dir+ whose one gem is in its vendor/cache, so that no
  # command needs the network.
  private def glossary_project(dir)
    project = File.join(dir, "greet")
    FileUtils.mkdir_p(File.join(project, "vendor", "cache"))
    FileUtils.cp(File.join(ROOT, "test", "fixtures", "my_cool_app", "vendor", "cache", "glossary-1.0.0.gem"), File.join(project, "vendor", "cache"))
    File.write(File.join(project, "Gemfile"), "source \"https://gems.fledge.invalid\"\ngem \"glossary\"\n")
    File.write(File.join(project, "main.rb"), "require \"glossary\"\n")
    project
  end

  # Each file of the folder +root+, with its SHA-256.
  private def contents(root)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: root).sort.filter_map do |path|
      file = File.join(root, path)
      [path, Digest::SHA256.file(file).hexdigest] if File.file?(file)
    end
  end

  # An app built with build-tools builds new apps from itself, with the
  # Fledge in its tools folder, on its Ruby, and with no Ruby in reach,
  # as the script in docs/how-to/build-from-an-app.md does. The person's
  # RUBYOPT names a file Ruby can't load, which would stop any Ruby that
  # read it.
  def test_an_app_with_build_tools_builds_another_from_itself
    Dir.mktmpdir do |dir|
      engine = File.join(dir, "engine")
      game = File.join(dir, "game")
      FileUtils.mkdir_p([engine, game])
      File.write(File.join(engine, "main.rb"), documented_engine)
      File.write(File.join(engine, "fledge.kdl"), "name Engine\nbuild-tools #true\n")
      File.write(File.join(game, "main.rb"), "puts 'game'\n")
      File.write(File.join(game, "fledge.kdl"), "name Game\n")
      env = bare.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => File.join(dir, "cache"))
      _, err, status = Open3.capture3(env, fledge, "build", "--out", File.join(dir, "engines"), engine, unsetenv_others: true)
      assert_equal 0, status.exitstatus, err

      hostile = bare.merge("RUBYOPT" => "-rno_such_file", "XDG_CACHE_HOME" => File.join(dir, "empty"))
      program = File.join(dir, "engines", "Engine-#{@platform}", @platform.executable("Engine"))
      _, err, status = Open3.capture3(hostile, program, game, File.join(dir, "games"), unsetenv_others: true)
      assert_equal 0, status.exitstatus, err

      out, status = Open3.capture2e(bare, File.join(dir, "games", "Game-#{@platform}", @platform.executable("Game")), unsetenv_others: true)
      assert_equal [0, "game\n"], [status.exitstatus, out.delete("\r")]
    end
  end

  # A Mac bundle's signature seals what is in it, Fledge in its tools
  # folder too: macOS holds it, whether the build signs ad hoc on its own
  # or with --sign, whose hardened runtime the tool's launcher, and the
  # compiled files of Fledge's gems, must load under. A person may rename
  # the .app, and Fledge in it still builds from it.
  def test_a_windowed_mac_app_with_build_tools_is_sealed_with_fledge_in_it
    skip "codesign is macOS's" unless @platform.os == "darwin"

    Dir.mktmpdir do |dir|
      engine = File.join(dir, "engine")
      game = File.join(dir, "game")
      FileUtils.mkdir_p([engine, game])
      File.write(File.join(engine, "main.rb"), "puts 'engine'\n")
      File.write(File.join(engine, "fledge.kdl"), "name Engine\nkind windowed\nidentifier \"com.example.Engine\"\ninstallers\nbuild-tools #true\n")
      File.write(File.join(game, "main.rb"), "puts 'game'\n")
      File.write(File.join(game, "fledge.kdl"), "name Game\n")
      env = bare.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => File.join(dir, "cache"))

      { "unsigned" => [], "signed" => %w[--sign -] }.each do |name, signing|
        out = File.join(dir, name)
        _, err, status = Open3.capture3(env, fledge, "build", "--out", out, *signing, engine, unsetenv_others: true)
        assert_equal 0, status.exitstatus, err
        bundle = File.join(out, "Engine-#{@platform}", "Engine.app")
        assert_sealed(bundle)

        contents = File.join(bundle, "Contents", "Resources")
        tool = File.join(contents, "tools", "fledge", "fledge")
        _, err, status = Open3.capture3(bare, tool, "build", "--from", contents, "--out", File.join(out, "games"), game, unsetenv_others: true)
        assert_equal 0, status.exitstatus, "#{name}: #{err}"
        said, status = Open3.capture2e(bare, File.join(out, "games", "Game-#{@platform}", "Game"), unsetenv_others: true)
        assert_equal [0, "game\n"], [status.exitstatus, said], name
        assert_sealed(bundle)

        renamed = File.join(out, "Other Name.app")
        File.rename(bundle, renamed)
        contents = File.join(renamed, "Contents", "Resources")
        _, err, status = Open3.capture3(bare, File.join(contents, "tools", "fledge", "fledge"), "build", "--from", contents, "--out", File.join(out, "renamed"), game,
          unsetenv_others: true)
        assert_equal 0, status.exitstatus, "#{name}, renamed: #{err}"
        said, status = Open3.capture2e(bare, File.join(out, "renamed", "Game-#{@platform}", "Game"), unsetenv_others: true)
        assert_equal [0, "game\n"], [status.exitstatus, said], "#{name}, renamed"
        assert_sealed(renamed)
      end
    end
  end

  private def assert_sealed(bundle)
    out, status = Open3.capture2e("codesign", "--verify", "--strict", "--deep", "--verbose=2", bundle)
    assert_predicate status, :success?, out
  end

  # The engine's script that the how-to guide gives.
  private def documented_engine
    File.read(File.join(ROOT, "docs", "how-to", "build-from-an-app.md"))[/^```ruby\n(.*?)^```$/m, 1]
  end

  # A gem compiled where the app is built needs the glibc it compiled
  # with, so an app built on a newer Linux than its runtime's floor starts
  # on fewer computers than the release promises. That holds for the app a
  # release publishes, which ci.yml builds where FLEDGE_APP_OUT is set, on
  # glibc Linux in the image of the floor's glibc. An app built for any
  # other use may need the glibc of the computer it is built on. A
  # platform without glibc has neither the floor nor the line.
  def test_the_app_a_release_publishes_needs_no_newer_glibc_than_its_runtime
    skip "FLEDGE_APP_OUT isn't set, so this app isn't one a release publishes, and may need this computer's glibc" unless ENV["FLEDGE_APP_OUT"]
    floor = @platform.linux_floor(opt_in: false)
    config = File.read(File.join(built, "fledge.cfg"))

    assert_equal [floor&.glibc], [config[Fledge::BuiltApp::GLIBC, 1]]
  end

  # An extension written in Rust records the path of each crate's source
  # whose code can panic, so it says which crates it contains, whatever
  # the notices were written from.
  def test_the_app_has_the_notices_of_what_its_rust_extensions_contain
    refute_empty rust_extensions
    rust_extensions.each do |extension|
      crates = File.binread(extension).scan(%r{registry[/\\]src[/\\][^/\\]+[/\\]([\w.+-]+)[/\\]}n).flatten.uniq

      refute_empty crates, extension
      assert_empty crates.reject { |crate| notices.include?("\n#{crate.sub(/-(?=\d+\.)/, ' ')}\n") }, extension
    end
    texts = notices.scan(/^  License text: (.*)$/).flatten
    assert_includes texts.join("\n"), "/COPYRIGHT-library.html"
    assert_empty texts.reject { |text| File.file?(File.join(built, "app", text)) }
  end

  def test_the_app_has_the_license_of_a_gem_whose_package_holds_none
    assert_includes notices, "\nThe gem elftools "
    refute_empty Dir.glob("app/notices/elftools-*/LICENSE", base: built)
  end

  # Rust's panics unwind the stack, with the system's library on macOS
  # and glibc Linux, which the extension then names, or else with one
  # linked into the extension.
  def test_the_notices_list_the_unwinder_where_an_extension_contains_one
    linked = rust_extensions.reject { |extension| File.binread(extension).match?(/libgcc_s\.so\.1|libSystem\.B\.dylib/n) }

    assert_equal linked.any?, notices.match?(/^(?:GCC|LLVM)'s .*unwind/)
  end

  # The notices of the app's Rust extensions.
  private def notices = File.read(File.join(built, "app", "NOTICES.txt"))

  # The compiled files of the app's gems that contain Rust's standard
  # library, which records the paths of its source. The file in a .dSYM
  # folder, which a Mac's linker writes, has an extension's name and
  # those paths, but only its debug data.
  private def rust_extensions
    # Matched from the app's folder, whose path may hold Windows'
    # backslashes, which a glob reads as escapes.
    found = Dir.glob("**/gems/**/*.{so,bundle}", base: built).reject { |file| file.include?(".dSYM/") }
    files = found.map { |file| File.join(built, file) }
    files.select { |file| File.binread(file).match?(%r{library[/\\]std[/\\]src}n) }
  end

  # The app's fledge program.
  private def fledge = File.join(built, @platform.executable("fledge"))

  # The environment of a computer with none of the developer's tools but
  # the system's: on Windows, its PATH leads to Windows alone, whose
  # System32 has tar.
  private def bare
    temporary = ENV.slice("TMPDIR", "TEMP", "TMP").merge(OFFLINE)
    return temporary.merge("PATH" => "/usr/bin:/bin:/usr/sbin:/sbin") unless @platform.windows?

    root = ENV.fetch("SystemRoot")
    temporary.merge("SystemRoot" => root, "PATH" => File.join(root, "System32"))
  end

  # The folder fledge build wrote for Fledge's project, built once for
  # every test of the run (SharedBuilds), in the folder FLEDGE_APP_OUT
  # names when it is set, as ci.yml sets it to keep the app it tested.
  private def built
    SharedBuilds.current.fetch("fledge_app #{@platform}") do |work|
      err = StringIO.new
      env = ENV.to_h.merge(OFFLINE, "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1",
        "XDG_CACHE_HOME" => File.join(work, "cache"))
      out = ENV.fetch("FLEDGE_APP_OUT") { File.join(work, "dist") }
      status = FledgeApp.build(root: ROOT, work:, out:, env:, out_io: StringIO.new, err:)

      assert_equal 0, status, err.string
      [File.join(out, "fledge-#{@platform}")]
    end.first
  end
end
