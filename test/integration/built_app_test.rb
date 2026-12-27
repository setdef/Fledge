# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/parity"
require_relative "../support/disk_images"
require_relative "../support/gems"
require_relative "../support/lexicon"
require_relative "../support/loopback_server"
require_relative "../support/made_profile"
require_relative "../support/npm_registry"
require_relative "../support/shared_builds"
require_relative "../support/stand_in_notary"
require_relative "../support/test_authority"
require_relative "../support/weave"
require_relative "../support/windowed_apps"
require "bundler"
require "digest"
require "json"
require "open3"
require "io/console"
require "timeout"
require "stringio"

# test/fixtures/hello and test/fixtures/my_cool_app, built by fledge build from a
# real runtime for this computer, unpacked by the system's own tool (tar,
# or Expand-Archive on Windows), and run in a clean and in a hostile
# environment (run_app): unpacked in a folder other than the one it was
# built in, with nothing of the computer's Ruby, gems, or tools on its
# PATH or in its settings, as a person with no Ruby runs it. ci.yml runs
# no app on a fresh computer; this test is the check that an app carries
# what it needs (ADR 001, "Confirmation").
#
# No build here reaches the internet, so nothing outside the run can turn
# the test red: each takes the gems its lockfile locks from the fixture's
# vendor/cache (tasks/fixture_gems.rb), and is told to connect through a
# proxy at a port no server listens on (OFFLINE).
#
# The runtime comes from FLEDGE_RUNTIME_DIR, or from tmp/runtime, where
# rake runtime writes it, and the windowed app's tests need the platform's
# opt-in runtime there too. Without one the test skips, unless
# FLEDGE_REQUIRE_RUNTIME is set, as CI sets it on every platform with a
# runtime, so a missing runtime there fails instead of passing silently.
class BuiltAppTest < Minitest::Test
  HELLO = File.expand_path("../../test/fixtures/hello", __dir__)
  MY_COOL_APP = File.expand_path("../../test/fixtures/my_cool_app", __dir__)
  WINDOWED_APP = File.expand_path("../../test/fixtures/windowed_app", __dir__)
  PROGRAMS = File.expand_path("../../test/fixtures/programs", __dir__)
  LIBRARY_BY_NAME = File.expand_path("../fixtures/library_by_name", __dir__)
  PROBE = File.expand_path("../fixtures/parity", __dir__)
  CONSOLE = File.expand_path("../fixtures/console", __dir__)
  CLI_TOOL = File.expand_path("../fixtures/cli_tool", __dir__)
  DELIVER_CONSOLE = File.expand_path("../../.github/scripts/deliver-console.sh", __dir__)
  DELIVER_CONSOLE_WINDOWS = File.expand_path("../../.github/scripts/deliver-console.ps1", __dir__)
  HTTPS = File.expand_path("../fixtures/https", __dir__)
  EXE = File.expand_path("../../exe/fledge", __dir__)
  LIB = File.expand_path("../../lib", __dir__)
  # Fledge's cache for these builds (XDG_CACHE_HOME), apart from a
  # person's own.
  CACHE = File.expand_path("../../tmp/cache", __dir__)
  # What every build here gets in its environment: that cache, and a proxy
  # on a port no server listens on, which Ruby's Net::HTTP takes from
  # http_proxy for https too, as git and curl take https_proxy, with no
  # host in no_proxy to bypass it. When a build needs a gem its fixture
  # does not keep, it then fails on this computer instead of downloading
  # it.
  REFUSED = "http://127.0.0.1:1"
  OFFLINE = { "XDG_CACHE_HOME" => CACHE, "http_proxy" => REFUSED, "https_proxy" => REFUSED, "no_proxy" => "" }.freeze

  def setup
    @platform = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    need_runtime
  rescue Fledge::Error => e
    flunk e.message if ENV["FLEDGE_REQUIRE_RUNTIME"]
    skip e.message
  end

  # Skips the test, or fails it where FLEDGE_REQUIRE_RUNTIME is set,
  # when this computer lacks the runtime a build here takes: the
  # platform's default one, or with +opt_in+ its opt-in one, which an app
  # that accepts additional license obligations builds on.
  def need_runtime(opt_in: false)
    name = Fledge::Runtimes.file_name(@platform, opt_in:)
    return if File.file?(File.join(@runtimes, name))

    message = "no #{name} in #{@runtimes}; run bundle exec rake runtime"
    flunk message if ENV["FLEDGE_REQUIRE_RUNTIME"]
    skip message
  end

  def expected
    "Hello from Ruby #{runtime_ruby_constant} on #{expected_platform}\n"
  end

  # RUBY_PLATFORM as the runtime's Ruby reports it: the architecture its
  # rbconfig.rb records. A macOS runtime carries the Darwin version of the
  # Mac that built it (arm64-darwin27 from macOS 27), so no map of
  # platforms can say it for every Mac.
  def expected_platform
    Fledge::RuntimeContents.read(File.join(@runtimes, Fledge::Runtimes.file_name(@platform))).arch
  end

  # What test/fixtures/my_cool_app prints: the gems it went through, and
  # the version of the C library ledger's extension links.
  def my_cool_app_line
    "MyCoolApp 0.1.0 says hello through phrasebook 1.0.0 and ledger 1.0.0 (abacus 1.2.3)\n"
  end

  # One build of each app serves every test of every process of the run,
  # and one unpacked copy every test of this process: building takes
  # seconds.
  def app = built(HELLO)

  def my_cool_app = built(MY_COOL_APP)

  def probe = built(PROBE)

  # The probe as a gem-shaped app's program (Parity.gem_probe), run with
  # Bundler as bundle exec would.
  def bundled_probe
    kept(:bundled_probe) do |place|
      archive = shared_build("bundled_probe") { |work| Parity.gem_probe(File.join(work, "parity-bundle"), name: "ParityBundle") }.first
      unpack_app(archive, "ParityBundle", place)
    end
  end

  # The probe as a windowed app, which on macOS is an .app bundle
  # (Fledge::MacBundle). Returns the program a person runs.
  def windowed_probe
    program = kept(:windowed_probe) do |place|
      archive = shared_build("windowed_probe") do |work|
        project = File.join(work, "windowed-parity")
        FileUtils.mkdir_p(project)
        FileUtils.cp(File.join(PROBE, "main.rb"), project)
        File.write(File.join(project, "fledge.kdl"), "name WindowedParity\nkind windowed\nidentifier \"com.setdef.fledge.WindowedParity\"\n")
        project
      end.first
      unpack_app(archive, "WindowedParity", place)
    end
    bundle = File.join(File.dirname(program), "WindowedParity.app", "Contents", "MacOS", "WindowedParity")
    (@platform.os == "darwin") ? bundle : program
  end

  def built(source)
    kept(source) { |place| unpack_app(build_printed(nil, source).first, Fledge::App.at(source).name, place) }
  end

  # The launcher the block returns once in this process, given a place to
  # unpack an app in that lasts until the run ends, for every test that
  # leaves the app as it found it.
  def kept(key)
    self.class.built[key] ||= begin
      dir = Dir.mktmpdir
      Minitest.after_run { FileUtils.rm_rf(dir) }
      yield unpacked_in(dir)
    end
  end

  class << self
    def built = (@built ||= {})
  end

  # The built console probe, run in a terminal or console of its own, starts
  # in it, writes to it, and ends as ruby main.rb ends there, through Ruby's
  # own handlers: on macOS and Linux, on Ctrl-C and a hangup
  # (.github/scripts/deliver-console.sh); on Windows, on Ctrl-C on two code
  # pages and when its console closes, and the built windowed app, typed
  # into a console, gets none, as rubyw.exe gets none
  # (.github/scripts/deliver-console.ps1). Each script runs the probe's
  # main.rb with this Ruby too, and expects the same of it.
  def test_a_terminal_or_console_ends_the_built_app_as_it_ends_ruby
    Dir.mktmpdir do |dir|
      console = build_printed(dir, CONSOLE).first
      runs = @platform.windows? ? windows_console_runs(dir, console) : terminal_runs(console)

      runs.each do |command|
        report, status = Open3.capture2e(*command)
        assert_predicate status, :success?, report
      end
    end
  end

  # gem installs a Fledge app's gem from its file, in the folder that holds
  # it, and the command it installs runs the app with the words it was
  # given, and exits with its status. The words are ones a shell or a
  # program that joins arguments into one line could change.
  def test_the_gem_of_an_app_installs_from_its_file_and_runs_the_app
    words = ["it's", "a b", "say \"hi\"", "*", "g*", "?.rb", "[a]", "it's *", "'*'", "x*\\", "\\'*", "%PATH%", "%g*%", "a&b|c<d>e", "^", "back\\", "ünï 日本", ""]
    gem = shared_build("a gem of the app") { |work| packaged_app(File.join(work, "alibi"), 'rubygems "alibi"') }.grep(/\.gem\z/).first
    Dir.mktmpdir do |dir|
      home = File.join(dir, "gems")
      bin = File.join(dir, "bin")
      environment = { "GEM_HOME" => home, "GEM_PATH" => home, "GEMRC" => File::NULL, "RUBYOPT" => nil, "BUNDLE_GEMFILE" => nil, **OFFLINE }
      out, status = Open3.capture2e(environment, RbConfig.ruby, "-S", "gem", "install", "--local", "--no-document", "--bindir", bin,
        "./#{File.basename(gem)}", chdir: File.dirname(gem))
      assert_predicate status, :success?, out

      command = File.join(bin, @platform.windows? ? "alibi.bat" : "alibi")
      assert_said ["it's", "a b"], Open3.capture3(environment, command, "it's", "a b", chdir: dir)
      assert_said words, Open3.capture3(environment, *run_with(dir, home, command, words), chdir: dir)
      assert_said ["it's", "a b"], under_bundle_exec(dir, environment, bin, "alibi", "it's", "a b")
    end
  end

  # pip and uv install a Fledge app's wheel from its file, and the command
  # each installs runs the app with the words it was given, and exits with
  # its status. The words are ones a shell or a program that joins
  # arguments into one line could change.
  def test_the_wheel_of_an_app_installs_with_pip_and_uv_and_runs_the_app
    words = ["it's", "a b", "say \"hi\"", "*", "g*", "?.rb", "[a]", "it's *", "'*'", "x*\\", "\\'*", "%PATH%", "%g*%", "a&b|c<d>e", "^", "back\\", "ünï 日本", ""]
    wheel = shared_build("a wheel of the app") { |work| packaged_app(File.join(work, "alibi"), 'pypi "alibi"') }.grep(/\.whl\z/).first
    Dir.mktmpdir do |dir|
      folder = @platform.windows? ? "Scripts" : "bin"
      command = @platform.windows? ? "alibi.exe" : "alibi"
      environment = { "PIP_CONFIG_FILE" => File::NULL, "UV_NO_CONFIG" => "1", "UV_CACHE_DIR" => File.join(dir, "cache"), **OFFLINE }

      pip = File.join(dir, "pip")
      run!(environment, @platform.windows? ? "python" : "python3", "-m", "venv", pip)
      run!(environment, File.join(pip, folder, "python"), "-m", "pip", "install", "--no-index", "--disable-pip-version-check", wheel)
      uv = File.join(dir, "uv")
      run!(environment, "uv", "venv", uv)
      run!(environment.merge("VIRTUAL_ENV" => uv), "uv", "pip", "install", "--offline", "--no-index", wheel)

      [pip, uv].each do |installed|
        assert_said words, Open3.capture3(environment, File.join(installed, folder, command), *words, chdir: dir)
      end
    end
  end

  # npm installs a Fledge app's main package from a registry, which brings
  # the package of this platform, and the command runs the app with the
  # words it was given, and exits with its status, whether Node becomes the
  # app or waits for it.
  def test_the_npm_packages_of_an_app_install_from_a_registry_and_run_the_app
    words = ["it's", "a b", "say \"hi\"", "*", "g*", "?.rb", "[a]", "it's *", "'*'", "x*\\", "\\'*", "%PATH%", "%g*%", "a&b|c<d>e", "^", "back\\", "ünï 日本", ""]
    tarballs = shared_build("the npm packages of the app") do |work|
      packaged_app(File.join(work, "alibi"), "npm \"@example/alibi\" {\n        platforms #{@platform}\n    }")
    end.grep(/\.tgz\z/)
    registry = NpmRegistry.new(tarballs)
    Dir.mktmpdir do |dir|
      environment = { "npm_config_userconfig" => File::NULL, "npm_config_cache" => File.join(dir, "cache"), "npm_config_registry" => registry.url, **OFFLINE, "no_proxy" => "127.0.0.1" }
      run!(environment, "npm", "install", "--prefix", dir, "--no-audit", "--no-fund", "@example/alibi")
      script = File.join(dir, "node_modules", "@example", "alibi", "bin", "alibi.js")

      # On Windows, npm's command is a batch file, in which cmd.exe reads %,
      # &, and ^.
      command = @platform.windows? ? ["node", script] : [File.join(dir, "node_modules", ".bin", "alibi")]
      assert_said words, Open3.capture3(environment, *command, *words, chdir: dir)
      # A Node with no process.execve waits for the app.
      older = File.join(dir, "older.js")
      File.write(older, "delete process.execve;\n")
      assert_said words, Open3.capture3(environment, "node", "--require", older, script, *words, chdir: dir)
      assert_said ["it's", "a b"], Open3.capture3(environment, "npm", "exec", "--prefix", dir, "--offline", "--", "alibi", "it's", "a b") unless @platform.windows?
    end
  ensure
    registry&.stop
  end

  # Runs +command+, and fails the test with its output when it fails.
  def run!(environment, *command)
    out, status = Open3.capture2e(environment, *command)
    assert_predicate status, :success?, out
  end

  # Runs +command+, which gem installed into +bin+, under bundle exec of a
  # Gemfile that names its gem, locked from the gems installed already.
  # No Bundler setting of the tests reaches it, such as CI's frozen mode
  # or the lockfile that bundle exec names for the tests' own bundle, nor
  # RUBYOPT and RUBYLIB, by which bundle exec has a child load the tests'
  # Bundler, which in Alpine is newer than the Ruby's.
  def under_bundle_exec(dir, environment, bin, *command)
    File.write(File.join(dir, "Gemfile"), "gem \"alibi\"\n")
    bundled = ENV.keys.grep(/\A(?:BUNDLE|RUBYOPT\z|RUBYLIB\z)/).to_h { |name| [name, nil] }.merge(environment,
      "BUNDLE_GEMFILE" => File.join(dir, "Gemfile"), "BUNDLE_USER_HOME" => File.join(dir, "bundle"),
      "PATH" => [bin, ENV.fetch("PATH")].join(File::PATH_SEPARATOR))
    out, status = Open3.capture2e(bundled, RbConfig.ruby, "-S", "bundle", "install", "--local", chdir: dir)
    assert_predicate status, :success?, out

    Open3.capture3(bundled, RbConfig.ruby, "-S", "bundle", "exec", *command, chdir: dir)
  end

  # What runs a gem's command with +words+ as they are: the command with
  # them, or on Windows, where the command is a batch file in which cmd.exe
  # reads %, &, and ^, and where Ruby expands a wildcard in a word it is
  # given, a Ruby that gives the command's script the words as its ARGV.
  def run_with(dir, home, command, words)
    return [command, *words] unless @platform.windows?

    given = File.join(dir, "words.json")
    File.binwrite(given, JSON.generate(words))
    script = File.join(home, Dir.glob("gems/alibi-*/exe/alibi", base: home).fetch(0))
    [RbConfig.ruby, "-rjson", "-e", "ARGV.replace(JSON.parse(File.binread(ARGV[0]).force_encoding(Encoding::UTF_8))); load #{script.dump}", given]
  end

  # Asserts that the app said +words+, one to a line, and exited 3.
  def assert_said(words, (out, err, status))
    said = out.force_encoding(Encoding::UTF_8).gsub("\r\n", "\n")
    assert_equal [words.map { |word| "#{word.inspect}\n" }.join, 3], [said, status.exitstatus], err
  end

  # Writes a project whose app says the words it was given and exits 3,
  # and whose fledge.kdl asks for +packages+, in +root+, and returns it.
  def packaged_app(root, packages)
    FileUtils.mkdir_p(File.join(root, ".git"))
    File.write(File.join(root, "main.rb"), "$stdout.set_encoding(Encoding::UTF_8)\nARGV.each { |word| puts word.dup.force_encoding(Encoding::UTF_8).inspect }\nexit 3\n")
    File.write(File.join(root, "fledge.kdl"), "name \"alibi\"\ndescription \"Says its words\"\npublisher \"setdef\"\npackages {\n    #{packages}\n}\n")
    root
  end

  def terminal_runs(console)
    [[DELIVER_CONSOLE, console], [DELIVER_CONSOLE, "--reference", RbConfig.ruby, File.join(CONSOLE, "main.rb")]]
  end

  # Windows PowerShell, which every Windows has, runs the script, with the
  # paths in its environment, as #unpack passes Expand-Archive the paths,
  # so that no path is quoted for PowerShell; its files go in +dir+. The
  # script hands its environment to ruby.exe, so the test's Ruby and
  # Bundler settings (RUBYOPT's -rbundler/setup, under bundle exec) are
  # left out, as the launcher leaves them out of the built app's.
  def windows_console_runs(dir, console)
    paths = windows_script_environment(dir).merge(
      "ARCHIVE" => console,
      "WINDOWED" => default_windowed_printed.first,
      "RUBY" => RbConfig.ruby,
      "MAIN" => File.join(CONSOLE, "main.rb"),
      "RUBYW" => File.join(RbConfig::CONFIG["bindir"], "rubyw.exe"),
      "WINDOWED_MAIN" => File.join(WINDOWED_APP, "main.rb"),
    )
    [
      "& $env:SCRIPT -Archive $env:ARCHIVE -Windowed $env:WINDOWED",
      "& $env:SCRIPT -Reference @($env:RUBY, $env:MAIN) -WindowedReference @($env:RUBYW, $env:WINDOWED_MAIN)",
    ].map { |script| [paths, *powershell(script)] }
  end

  # The environment for deliver-console.ps1: the test's Ruby and Bundler
  # settings left out, its files in +dir+, and the script's path.
  def windows_script_environment(dir)
    unset = ENV.keys.grep(/\A(?:RUBY|GEM_|GEMRC|BUNDLE_|BUNDLER_)/i).to_h { |name| [name, nil] }
    unset.merge("RUNNER_TEMP" => nil, "TEMP" => dir, "TMP" => dir, "SCRIPT" => DELIVER_CONSOLE_WINDOWS)
  end

  def powershell(script)
    ["powershell", "-NoProfile", "-NonInteractive", "-Command", "$ErrorActionPreference = 'Stop'; #{script}; if (-not $?) { exit 1 }"]
  end

  # The built HTTPS probe asks a server the test runs, whose certificate an
  # authority made for the test signed (TestAuthority), and trusts it as
  # ruby main.rb does under the Ruby its runtime came from: not while the
  # authority is nowhere the app's Ruby looks, and once SSL_CERT_FILE holds
  # the authority's path; and once the authority is in the bundle the
  # runtime carries, as that Ruby, with the authority in its bundle, does
  # from a folder of the same name. In a folder named in ASCII, that Ruby
  # reads the bundle wherever #reads_carried_bundle? says. In a folder
  # named outside ASCII on Windows, whether it reads the bundle depends
  # on how that Ruby's OpenSSL reads SSL_CERT_FILE. Outfit's x64
  # openssl.so imports getenv from the C runtime, which converts the
  # value to the ANSI code page, so OpenSSL misses a file whose path has
  # a character outside it. Its ARM64 openssl.so imports getenv from
  # Ruby's DLL, whose export of that name is rb_w32_ugetenv, which
  # converts the value to UTF-8, a spelling OpenSSL opens a file by.
  def test_an_https_request_trusts_the_certificate_authorities_its_runtime_finds
    authority = TestAuthority.new
    server = LoopbackServer.new({ "/ok" => [200, {}, "ok\n"] }, tls: authority.server_context)
    Dir.mktmpdir do |dir|
      pem = File.join(dir, "authority.pem")
      File.write(pem, authority.pem)
      url = server.url("/ok")

      assert_https false, run_app({ "HOME" => dir }, built(HTTPS), url)
      assert_https true, run_app({ "HOME" => dir, "SSL_CERT_FILE" => pem }, built(HTTPS), url)
      work = File.join(dir, "stock")
      ruby = stock_ruby_trusting(authority, work)
      [File.join(dir, "ascii"), unpacked_in(dir)].each_with_index do |place, index|
        carrying = build_and_unpack(dir, HTTPS, place:)
        File.open(carried_bundle(File.dirname(carrying)), "a") { |bundle| bundle.write(authority.pem) }
        ruby = moved_ruby(ruby, work, File.join(place, "stock"))
        work = File.join(place, "stock")
        reference = run_app({ "HOME" => dir }, ruby, File.join(HTTPS, "main.rb"), url)
        trusts = reference.last.success?
        assert_https trusts, reference
        assert_equal reads_carried_bundle?, trusts, "the premise: ruby main.rb reads the bundle its Ruby carries" if index.zero?

        assert_https trusts, run_app({ "HOME" => dir }, carrying, url)
      end
    end
  ensure
    server&.stop
  end

  # The Ruby the runtime came from (Parity#unpack_reference), unpacked
  # in the folder +work+, with +authority+ added to the CA bundle it
  # carries.
  def stock_ruby_trusting(authority, work)
    FileUtils.mkdir_p(work)
    ruby = Parity.new(platform: @platform, work:, runtimes: @runtimes).unpack_reference
    File.open(runtime_bundle(File.dirname(ruby, 2)), "a") { |bundle| bundle.write(authority.pem) }
    ruby
  end

  # The program +ruby+ of a Ruby unpacked in the folder +work+, once
  # that folder is moved to +to+. Moving it, where unpacking it again
  # would take longer, puts the one Ruby in each folder the test tries.
  def moved_ruby(ruby, work, to)
    FileUtils.mv(work, to)
    File.join(to, ruby.delete_prefix(work))
  end

  # The CA bundle in the app folder +root+.
  def carried_bundle(root) = runtime_bundle(@platform.windows? ? File.join(root, "ruby") : root)

  # The CA bundle of the Ruby whose prefix is +prefix+: where Outfit's
  # openssl.rb points SSL_CERT_FILE on Windows, and libexec/cert.pem
  # elsewhere.
  def runtime_bundle(prefix)
    bundles = @platform.windows? ? Dir.glob("lib/ruby/*/etc/ssl/cert.pem", base: prefix) : ["libexec/cert.pem"]
    assert_equal 1, bundles.size, "#{prefix} carries #{bundles.size} CA bundles"
    File.join(prefix, bundles.first).tap { |bundle| assert_path_exists bundle }
  end

  # The files that Outfit's openssl.rb looks for before it points
  # SSL_CERT_FILE at the bundle its ruby carries.
  SYSTEM_CERTIFICATES = %w[/etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/ca-bundle.pem /etc/ssl/cert.pem].freeze

  # Whether a Ruby that Outfit built, in a folder named in ASCII, reads
  # the bundle it carries: on Windows always, and on macOS and glibc's
  # Linux only where the computer has none of the certificate files that
  # Ruby reads in its place (SYSTEM_CERTIFICATES).
  def reads_carried_bundle?
    @platform.windows? || SYSTEM_CERTIFICATES.none? { |file| File.exist?(file) }
  end

  # The probe's line and status, as it trusts the server or refuses it.
  def assert_https(trusts, result)
    out, err, status = result
    line = trusts ? "HTTPS to 127.0.0.1: 200, certificates " : "HTTPS to 127.0.0.1: certificate verify failed"

    assert_equal [trusts ? 0 : 1, true], [status.exitstatus, out.start_with?(line)], "expected #{line}...\n#{out}#{err}"
  end

  def test_the_built_app_runs_with_no_ruby_environment
    Dir.mktmpdir do |dir|
      out, err, status = run_app({ "HOME" => dir }, app)

      assert_equal [expected, "", 0], [out, err, status.exitstatus]
    end
  end

  def test_the_built_app_ignores_a_hostile_ruby_environment
    Dir.mktmpdir do |dir|
      evil = File.join(dir, "evil")
      user_gems = File.join(dir, ".gem/ruby/4.0.0")
      FileUtils.mkdir_p([evil, File.join(user_gems, "gems/json-99.0.0/lib"), File.join(user_gems, "specifications")])
      leak = "raise 'the caller\\'s Ruby environment leaked into the app'\n"
      %w[json nonexistent bundler_setup].each { |name| File.write(File.join(evil, "#{name}.rb"), leak) }
      File.write(File.join(user_gems, "gems/json-99.0.0/lib/json.rb"), leak)
      File.write(File.join(user_gems, "specifications/json-99.0.0.gemspec"), <<~SPEC)
        Gem::Specification.new { |s| s.name = "json"; s.version = "99.0.0"; s.summary = "x"; s.authors = ["x"]; s.files = ["lib/json.rb"] }
      SPEC
      env = {
        "HOME" => dir,
        "RUBYLIB" => evil,
        "RUBYOPT" => "-rnonexistent",
        "GEM_HOME" => user_gems,
        "GEM_PATH" => user_gems,
        "BUNDLE_GEMFILE" => File.join(evil, "Gemfile"),
        "BUNDLER_SETUP" => File.join(evil, "bundler_setup.rb"),
        "RUBYGEMS_GEMDEPS" => "-",
        # RubyInstaller's: folders to load DLLs from, and putting them on
        # PATH. Windows' variable names ignore case, so a lowercase
        # bundle_ variable is Bundler's too.
        "RUBY_DLL_PATH" => evil,
        "RI_FORCE_PATH_FOR_DLL" => "1",
        "bundle_gemfile" => File.join(evil, "Gemfile"),
      }

      out, err, status = run_app(env, app)

      assert_equal [expected, "", 0], [out, err, status.exitstatus]
    end
  end

  # The launcher hides the person's Ruby settings from Ruby's boot, then
  # puts them back: the app's own gems stay the runtime's, and
  # a Ruby the app starts sees the person's settings, as under ruby
  # main.rb.
  def test_the_persons_ruby_settings_reach_child_processes_but_not_the_apps_gems
    Dir.mktmpdir do |dir|
      gems = File.join(dir, "person-gems")
      env = { "HOME" => dir, "GEM_HOME" => gems, "bundle_gemfile" => File.join(dir, "Gemfile") }

      out, err, status = run_app(env, probe, "child-env", "GEM_HOME")
      assert_equal ["#{gems}\n", "", 0], [out, err, status.exitstatus]

      out, err, status = run_app(env, probe, "gem-path")
      assert_equal 0, status.exitstatus, err
      refute_includes out, gems
      assert_equal 1, out.lines.size, out
    end
  end

  # An app with a Gemfile gets the ENV bundle exec gives:
  # Bundler's settings over the person's, so a child Ruby runs in the
  # app's bundle with the person's RUBYOPT after Bundler's own, and
  # Bundler.with_original_env and with_unbundled_env, which a Bundler
  # app uses to start a person's own tools, give the person's
  # environment back. The app's own gems stay the runtime's. The
  # environment names no locale, so the child's is C, which bin/ruby
  # makes a UTF-8 one as the launcher does: in a C locale,
  # Bundler 4.0.20 cannot set up a bundle in a folder whose name is not
  # ASCII, and the app is unpacked in one.
  def test_a_bundler_apps_children_see_the_persons_ruby_settings_as_under_bundle_exec
    Dir.mktmpdir do |dir|
      gems = File.join(dir, "person-gems")
      env = { "HOME" => dir, "GEM_HOME" => gems, "RUBYOPT" => "-W0", "BUNDLE_PERSON" => "1" }
      seen = -> (*argv) { run_app(env, bundled_probe, *argv).then { |out, err, status| [out.chomp, err, status.exitstatus] } }

      %w[original-child-env unbundled-child-env].each do |command|
        assert_equal [gems, "", 0], seen.call(command, "GEM_HOME"), command
        assert_equal ["-W0", "", 0], seen.call(command, "RUBYOPT"), command
      end
      assert_equal ["1", "", 0], seen.call("original-child-env", "BUNDLE_PERSON")
      assert_equal ["(unset)", "", 0], seen.call("unbundled-child-env", "BUNDLE_PERSON")
      assert_match %r{\A-r(?:\S*/)?bundler/setup -W0\z}, seen.call("child-env", "RUBYOPT").first
      refute_equal gems, seen.call("child-env", "GEM_HOME").first
      refute_includes seen.call("gem-path").first, gems
    end
  end

  # What the launcher runs before the program works where ruby main.rb
  # does, in a C locale, whose character set is ASCII: an app unpacked
  # in a folder named outside ASCII, with such a folder on PATH, starts;
  # and a Bundler app gets back a GEM_HOME of the person's named outside
  # ASCII. The Bundler app is unpacked in a folder named in ASCII, since
  # in a C locale Bundler itself cannot set up a bundle for a Ruby in a
  # folder named outside it, under plain ruby as in the app. Windows has
  # no C locale, and its Ruby gives ENV's strings as UTF-8.
  def test_what_runs_before_the_program_takes_names_outside_ascii_in_a_c_locale
    Dir.mktmpdir do |dir|
      gems = File.join(dir, "José", "gems")
      path = [File.join(dir, "José", "bin"), plain_environment({}).fetch("PATH", "/usr/bin:/bin")].join(File::PATH_SEPARATOR)
      env = { "HOME" => dir, "LC_ALL" => "C", "PATH" => path, "GEM_HOME" => gems }

      out, err, status = run_app(env, probe, "child-env", "GEM_HOME")
      assert_equal [gems.b, "", 0], [out.chomp.b, err, status.exitstatus]

      archive = shared_build("bundled_probe") { |work| Parity.gem_probe(File.join(work, "parity-bundle"), name: "ParityBundle") }.first
      bundled = unpack_app(archive, "ParityBundle", File.join(dir, "ascii"))
      out, err, status = run_app(env, bundled, "original-child-env", "GEM_HOME")
      assert_equal [gems.b, "", 0], [out.chomp.b, err, status.exitstatus]
    end
  end

  # The launcher and the runtime's bin/ruby take the locale from the
  # environment, as ruby does: their encodings are those of the Ruby
  # running these tests, in the same environment. With no locale that is
  # US-ASCII where the C library's default locale is C, as glibc's and
  # macOS's are, and UTF-8 where it is C.UTF-8, as musl's is. The probe
  # and the script run from a folder whose name is ASCII. Windows has no
  # C locale: Ruby takes its encoding from the console's code page.
  def test_the_launcher_and_bin_ruby_take_the_locale_from_the_environment_as_ruby_does
    skip "Windows takes its encoding from the console's code page" if @platform.windows?

    Dir.mktmpdir do |dir|
      launcher = build_and_unpack(dir, PROBE, place: File.join(dir, "ascii"))
      ruby = File.join(File.dirname(launcher), "bin", "ruby")
      script = File.join(dir, "encoding.rb")
      File.write(script, "print Encoding.default_external, ' ', Encoding.find('locale'), ' ', Encoding.find('filesystem')\n")
      seen = []
      [
        { "LC_ALL" => nil },
        { "LANG" => "C" },
        { "LC_ALL" => "", "LANG" => "POSIX" },
        { "LC_ALL" => "C" },
        { "LC_CTYPE" => "C", "LANG" => utf8_locale },
        { "LANG" => utf8_locale },
      ].each do |locale|
        env = { "HOME" => dir }.merge(locale)
        expected, = Open3.capture2(plain_environment(env), RbConfig.ruby, "--disable-gems", script, unsetenv_others: true)
        seen << expected
        out, err, status = run_app(env, ruby, script)
        assert_equal [expected, "", 0], [out, err, status.exitstatus], "bin/ruby with #{locale}"
        out, err, status = run_app(env, launcher)
        report = Parity::Reports.report(out)
        assert_equal [expected, 0], [%w[default_external find('locale') find('filesystem')].map { |fact| report.fetch("Encoding.#{fact}") }.join(" "), status.exitstatus],
          "the launcher with #{locale}: #{err}"
      end
      assert_includes seen, "US-ASCII US-ASCII US-ASCII"
      assert_includes seen, "UTF-8 UTF-8 UTF-8"
    end
  end

  # An app built with fledge build --from takes the runtime and
  # the gems of an app already built, and runs a project of its own,
  # which requires a gem the old app's Gemfile takes from a folder in its
  # project, written to a folder whose name is not ASCII, and run there
  # with no Ruby around.
  def test_an_app_built_from_a_built_app_runs_its_own_project_with_the_old_apps_gems
    Dir.mktmpdir do |dir|
      player = File.join(dir, "player")
      FileUtils.mkdir_p([File.join(player, ".git"), File.join(player, "vendor", "greeter", "lib")])
      File.write(File.join(player, "vendor", "greeter", "greeter.gemspec"),
        "Gem::Specification.new { |s| s.name = 'greeter'; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; s.files = ['lib/greeter.rb'] }\n")
      File.write(File.join(player, "vendor", "greeter", "lib", "greeter.rb"), "module Greeter\n  def self.hi(name) = \"hello from greeter in \#{name}\"\nend\n")
      File.write(File.join(player, "Gemfile"), "source \"https://rubygems.org\"\n\ngem \"greeter\", path: \"vendor/greeter\"\n")
      platforms = Fledge::Platform.names.sort
      File.write(File.join(player, "Gemfile.lock"), "PATH\n  remote: vendor/greeter\n  specs:\n    greeter (1.0)\n\n" \
        "GEM\n  remote: https://rubygems.org/\n  specs:\n\nPLATFORMS\n#{platforms.map { |name| "  #{name}\n" }.join}\n" \
        "DEPENDENCIES\n  greeter!\n\nCHECKSUMS\n  greeter (1.0)\n\nBUNDLED WITH\n  #{FakeProject.runtime_bundler}\n")
      File.write(File.join(player, "main.rb"), "require \"greeter\"\nputs Greeter.hi(\"the player\")\n")
      File.write(File.join(player, "fledge.kdl"), "name \"Player\"\n")
      game = File.join(dir, "game")
      FileUtils.mkdir_p(File.join(game, ".git"))
      File.write(File.join(game, "main.rb"), "require \"greeter\"\nputs Greeter.hi(File.basename(__dir__))\n")
      File.write(File.join(game, "fledge.kdl"), "name \"Game\"\n")

      out, err, status = fledge("build", "-o", File.join(dir, "players"), player)
      assert_predicate status, :success?, err
      from = File.join(dir, "players", "Player-#{@platform}")
      place = File.join(dir, "My Games", "Ünïcödé 日本")
      out, err, status = fledge("build", "--from", from, "-o", place, game)
      assert_equal [true, ""], [status.success?, of_the_build(err)]
      assert_equal "#{File.join(place, "Game-#{@platform}#{@platform.archive_extension}")}\n", out

      out, err, status = run_app({ "HOME" => dir }, File.join(place, "Game-#{@platform}", @platform.executable("Game")))
      assert_equal ["hello from greeter in app\n", "", 0], [out, err, status.exitstatus]
    end
  end

  # Ruby 4.1's new digests and zlib load in a built app, each finding
  # what it imports in the runtime. A Ruby the app starts through
  # RbConfig.ruby loads them too: on Windows the runtime's ruby.exe looks
  # for DLLs where the launcher does (windows_relaunch.c,
  # fledge_limit_dll_search). BLAKE3 of nothing, and CRC-32 of "abc", are
  # those algorithms' published test vectors.
  def test_zlib_and_rubys_new_digests_load_in_a_built_app
    Dir.mktmpdir do |dir|
      project = File.join(dir, "digests")
      FileUtils.mkdir_p(project)
      File.write(File.join(project, "digests.rb"), <<~RUBY)
        require "zlib"
        require "digest"
        puts Digest::BLAKE3.hexdigest(""), Digest::CRC32.hexdigest("abc"), Zlib.crc32("abc").to_s(16)
      RUBY
      File.write(File.join(project, "main.rb"), <<~RUBY)
        load File.join(__dir__, "digests.rb")
        $stdout.flush
        system(RbConfig.ruby, File.join(__dir__, "digests.rb"), exception: true)
      RUBY
      File.write(File.join(project, "fledge.kdl"), "name \"Digests\"\n")
      launcher = build_and_unpack(dir, project, name: "Digests")

      out, err, status = run_app({ "HOME" => dir }, launcher, chdir: dir)

      assert_equal ["af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262\n352441c2\n352441c2\n" * 2, "", 0],
        [out, err, status.exitstatus]
    end
  end

  # A gem compiled from source on Windows links against MSYS2's
  # libraries, and under bundle exec a RubyInstaller Ruby finds their
  # DLLs in MSYS2's bin folder, which no computer the app goes to has.
  # test/fixtures/msys2_linked's two extensions import libz-1.dll and
  # libffi-8.dll, as rugged's and ffi's do; the app finds both in the
  # runtime's ruby\bin, as every gem that goes through ffi needs.
  def test_a_windows_gem_compiled_against_msys2_finds_the_dlls_in_the_runtime
    skip "only a Windows gem compiled from source links MSYS2's DLLs" unless @platform.windows?

    Dir.mktmpdir do |dir|
      launcher = build_and_unpack(dir, File.expand_path("../fixtures/msys2_linked", __dir__))

      out, err, status = run_app({ "HOME" => dir }, launcher, chdir: dir)

      assert_equal ["LinkedZlib.crc32(\"abc\") = 352441c2\nLinkedFfi.add(2, 3) = 5\n", "", 0], [out, err, status.exitstatus]
    end
  end

  # Windows loads the runtime's copy of each DLL in its ruby\bin, for
  # the app and for a Ruby the app starts, and never a file of the same
  # name on PATH or in the current folder, where another program's DLLs
  # may be. The planted files are not DLLs, so loading one would fail.
  def test_a_windows_app_never_loads_a_dll_planted_on_path_or_in_the_current_folder
    skip "only Windows looks for a program's libraries on PATH and in the current folder" unless @platform.windows?

    Dir.mktmpdir do |dir|
      launcher = build_and_unpack(dir, File.expand_path("../fixtures/msys2_linked", __dir__))
      bin = File.join(File.dirname(launcher), "ruby", "bin")
      planted = File.join(dir, "planted")
      FileUtils.mkdir_p(planted)
      names = Dir.glob("*.dll", base: bin)
      assert_equal [], %w[libffi-8.dll libz-1.dll] - names
      names.each { |name| File.write(File.join(planted, name), "not a DLL") }
      env = { "HOME" => dir, "PATH" => [planted, File.join(ENV.fetch("SystemRoot", "C:\\Windows"), "System32")].join(File::PATH_SEPARATOR) }
      calls = "LinkedZlib.crc32(\"abc\") = 352441c2\nLinkedFfi.add(2, 3) = 5\n"
      extensions = Dir.glob(File.join(File.dirname(launcher), "**/linked_{zlib,ffi}.so")).uniq { |file| File.basename(file) }.sort

      assert_equal 2, extensions.size, extensions.inspect
      assert_equal [calls, "", 0], run_app(env, launcher, chdir: planted).then { |out, err, status| [out, err, status.exitstatus] }
      assert_equal ["5 352441c2", "", 0], run_app(env, File.join(bin, "ruby.exe"), "-e",
        "ARGV.each { |file| require file }; print LinkedFfi.add(2, 3), ' ', LinkedZlib.crc32('abc').to_s(16)", *extensions, chdir: planted)
        .then { |out, err, status| [out, err, status.exitstatus] }
    end
  end

  # On Windows both launchers keep the system's ANSI code page, as
  # ruby.exe and rubyw.exe do, console and windowed alike, and so does the
  # runtime's ruby.exe, the path RbConfig.ruby returns, for a Ruby the
  # app starts. The system's code page is the one in the registry.
  def test_a_windows_app_keeps_the_systems_ansi_code_page
    skip "the ANSI code page is Windows'" unless @platform.windows?

    Dir.mktmpdir do |dir|
      project = File.join(dir, "acp")
      FileUtils.mkdir_p(project)
      File.write(File.join(project, "acp.rb"), <<~RUBY)
        require "fiddle"
        acp = Fiddle::Function.new(Fiddle.dlopen("kernel32.dll")["GetACP"], [], Fiddle::TYPE_INT).call
        File.write(ARGV.fetch(0), "code page \#{acp}\\n", mode: "a")
      RUBY
      File.write(File.join(project, "main.rb"), <<~RUBY)
        load File.join(__dir__, "acp.rb")
        system(RbConfig.ruby, File.join(__dir__, "acp.rb"), ARGV.fetch(0), exception: true)
      RUBY
      %w[console windowed].each do |kind|
        File.write(File.join(project, "fledge.kdl"), "name Acp#{kind}\nkind #{kind}\nidentifier \"com.setdef.fledge.Acp#{kind}\"\n")
        launcher = build_and_unpack(dir, project, name: "Acp#{kind}")
        report = File.join(dir, "#{kind}.txt")

        _, err, status = run_app({ "HOME" => dir }, launcher, report, chdir: dir)

        assert_equal ["", 0], [err, status.exitstatus], kind
        assert_equal "code page #{system_code_page}\n" * 2, File.read(report), "#{kind}, then a child through RbConfig.ruby"
      end
    end
  end

  # An app whose name, and a file of whose project, Windows' ANSI code
  # page cannot write is archived under its own names, which
  # Expand-Archive unpacks as a person on Windows would, and runs. The
  # project and the build's output, where the runtime is unpacked, are
  # in a folder so named too, as a person's are whose account is. The
  # premise is the system's code page, as the registry records it, which
  # Windows' tools and the app's process run in.
  def test_a_windows_app_named_outside_the_ansi_code_page_is_archived_under_its_names
    skip "the ANSI code page is Windows'" unless @platform.windows?
    name = "日本語ツール"
    skip "code page #{system_code_page} can write #{name}" if writable?(name, system_code_page)

    Dir.mktmpdir do |tmp|
      dir = File.join(tmp, "Jürgen 日本")
      project = File.join(dir, "nihongo")
      FileUtils.mkdir_p(File.join(project, "挨拶 ü"))
      FileUtils.cp(File.join(HELLO, "main.rb"), project)
      File.write(File.join(project, "挨拶 ü", "こんにちは.txt"), "hi\n")
      File.write(File.join(project, "fledge.kdl"), "name #{name.inspect}\n")
      launcher = build_and_unpack(dir, project, name:)

      out, err, status = run_app({ "HOME" => dir }, launcher)

      assert_equal [expected, "", 0], [out, err, status.exitstatus]
      assert_equal "hi\n", File.read(File.join(File.dirname(launcher), "app", "挨拶 ü", "こんにちは.txt"))
    end
  end

  # The ANSI code page as reg.exe reads it from the registry. Ruby's
  # win32/registry and fiddle are bundled gems, which the Gemfile does
  # not lock, so neither loads under bundle exec.
  def system_code_page
    reg = File.join(ENV.fetch("SystemRoot", "C:\\Windows"), "System32", "reg.exe")
    out, status = Open3.capture2(reg, "query", "HKLM\\SYSTEM\\CurrentControlSet\\Control\\Nls\\CodePage", "/v", "ACP")
    assert_predicate status, :success?, out
    Integer(out[/ACP\s+REG_SZ\s+(\d+)/, 1])
  end

  def writable?(text, code_page)
    text.encode("CP#{code_page}")
    true
  rescue EncodingError
    false
  end

  # require "mkmf" loads in a built app, as under ruby, since the
  # runtime keeps Ruby's headers, and some gems require it at
  # run time for MakeMakefile#find_executable.
  def test_mkmf_loads_in_a_built_app_and_finds_an_executable
    Dir.mktmpdir do |dir|
      project = File.join(dir, "mkmf-app")
      FileUtils.mkdir_p(project)
      File.write(File.join(project, "main.rb"), "require \"mkmf\"\nputs \"found \#{find_executable(ARGV.fetch(0))}\"\n")
      File.write(File.join(project, "fledge.kdl"), "name \"MkmfApp\"\n")
      launcher = build_and_unpack(dir, project, name: "MkmfApp")
      program, folder = @platform.windows? ? ["cmd", ENV.fetch("SystemRoot", "C:\\Windows")] : ["sh", "/bin"]
      env = { "HOME" => dir, "PATH" => @platform.windows? ? File.join(folder, "System32") : folder }

      out, err, status = run_app(env, launcher, program, chdir: dir)

      assert_equal [0, ""], [status.exitstatus, err]
      assert_match(/^found .*#{Regexp.escape(program)}(?:\.exe)?$/i, out)
    end
  end

  # mkmf's checks link a test program against Ruby's library, a static
  # libruby on macOS and Linux and the import library of Ruby's DLL on
  # Windows, which the runtime keeps, so they work in a built app where a
  # compiler is, as under the Ruby the runtime was made from; without the
  # library they raise "The compiler failed to generate an executable
  # file". In a folder whose path has a space they fail, as that Ruby's
  # own do when it runs the same program by the same path: mkmf builds
  # its link command with paths it does not quote (mkmf.rb, link_config,
  # lines 541 to 553, at Ruby 4.1.0-preview1), among them the program's
  # own folder, -I$(srcdir), from $0 (line 2876), which the launcher
  # gives as ruby /path/to/app/main.rb would, and on Linux rv-ruby's
  # LIBRUBYARG_STATIC, -Wl,-rpath,$(libdir), so the linker takes the part
  # after the space for a file ("ld.bfd: cannot find
  # space/rv/rv-ruby@4.1.0-preview1/4.1.0-preview1/lib" for rv-ruby's own
  # ruby on Linux; "ld.exe: cannot find Apps/MkmfLinkApp-x64-mingw-ucrt/app"
  # for the app on Windows, 2026-11-12). The stock Ruby is rv-ruby's
  # release, as the parity check unpacks it, or on Windows
  # RubyInstaller's own ruby.exe in the app's tree.
  def test_mkmf_checks_link_in_a_built_app_as_under_stock_ruby_where_a_compiler_is
    compiler = @platform.windows? ? "gcc" : "cc"
    skip "no #{compiler} on PATH to link with" unless ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? do |folder|
      File.executable?(File.join(folder, compiler)) || File.executable?(File.join(folder, "#{compiler}.exe"))
    end

    Dir.mktmpdir do |dir|
      code = "require \"mkmf\"\nputs \"linked \#{have_func('rb_str_new', 'ruby.h')}\"\n"
      project = File.join(dir, "mkmf-link-app")
      FileUtils.mkdir_p(project)
      File.write(File.join(project, "main.rb"), code)
      File.write(File.join(project, "fledge.kdl"), "name \"MkmfLinkApp\"\n")
      # A person's TMP and TEMP, where MinGW's gcc writes its temporary
      # files; without them it tries C:\Windows.
      env = { "HOME" => dir, "PATH" => ENV.fetch("PATH"), "TMP" => dir, "TEMP" => dir }
      log = File.join(dir, "mkmf.log")
      outcome = lambda do |command|
        FileUtils.rm_f(log)
        out, err, status = run_app(env, *command, chdir: dir)
        [status.success? && out.include?("linked true"), "#{out}\n#{err}\n#{File.read(log) if File.file?(log)}"]
      end

      archive = build_printed(dir, project).first
      results = { "apps" => true, "My Apps" => nil }.to_h do |folder, expected|
        place = File.join(dir, folder)
        launcher = unpack_app(archive, "MkmfLinkApp", place)
        stock = if @platform.windows?
          File.join(File.dirname(launcher), "ruby", "bin", "ruby.exe")
        else
          FileUtils.mkdir_p(File.join(place, "stock"))
          Parity.new(platform: @platform, work: File.join(place, "stock"), runtimes: @runtimes).unpack_reference
        end
        # As the launcher runs it (ruby /path/to/app/main.rb): mkmf takes
        # $(srcdir) from the program's folder (mkmf.rb, line 2876).
        stock_linked, stock_output = outcome.call([stock, File.join(File.dirname(launcher), "app", "main.rb")])
        app_linked, app_output = outcome.call([launcher])
        assert_equal stock_linked, app_linked, "in #{folder.inspect}: stock Ruby\n#{stock_output}\nthe app\n#{app_output}"
        assert stock_linked, stock_output if expected
        [folder, app_linked]
      end

      assert results.fetch("apps")
    end
  end

  # binding.irb in an app with a Gemfile that does not lock irb opens
  # IRB, as under bundle exec: Ruby activates irb in a temporary bundle,
  # which the app's frozen bundle would refuse without Fledge's RubyGems
  # defaults (runtime/rubygems/operating_system.rb). Ruby warns that irb
  # is no longer a default gem, as it warns under bundle exec; Bundler
  # says nothing of the lockfile.
  #
  # On Windows, bundle exec cannot open IRB this way either: reline 0.6.3,
  # which irb requires, requires fiddle/import there (lib/reline/io/windows.rb,
  # line 1), and fiddle, a bundled gem since Ruby 4.0, is neither in the
  # Gemfile nor a dependency of irb or reline, so the temporary bundle
  # leaves it out and require raises LoadError, in the app and under
  # bundle exec alike (stock Ruby 4.0.9 on both Windows runners, branch
  # experiment/win-irb, run 41842939667; with fiddle in the Gemfile,
  # bundle exec opens IRB).
  def test_binding_irb_opens_irb_in_an_app_with_a_gemfile
    skip "bundle exec cannot open IRB either: reline needs fiddle on Windows, and the bundle lacks it" if @platform.windows?

    Dir.mktmpdir do |dir|
      out, err, status = run_app({ "HOME" => dir }, bundled_probe, "irb", stdin: "answer\nexit\n")

      assert_equal 0, status.exitstatus, err
      assert_includes out.lines.map(&:strip), "42", out
      refute_match(/lockfile|Gemfile\.lock|frozen/, err)
    end
  end

  # fiddle, a bundled gem since Ruby 4.0 (gems/bundled_gems at
  # v4_1_0_preview1), loads in an app as it loads under ruby main.rb and
  # bundle exec: with no Gemfile, from the runtime's gems; with a Gemfile
  # that leaves it out, not at all, with Ruby's own warning that it is no
  # longer a default gem and a LoadError the program may rescue, as
  # bundle exec gives; and with fiddle in the Gemfile, from the runtime's
  # gems again, at the version it carries, which the build does not
  # fetch. The lockfile takes that version and its checksum from the
  # .gem the runtime keeps in its cache.
  def test_a_bundled_gem_loads_as_under_bundle_exec_with_and_without_a_gemfile
    Dir.mktmpdir do |dir|
      program = "begin\n  require \"fiddle\"\n  puts \"fiddle \#{Fiddle::VERSION}\"\nrescue LoadError => e\n  puts \"\#{e.class}: \#{e.message}\"\nend\n"
      plain = bundled_gem_project(dir, "plain", program)
      app = build_and_unpack(dir, plain)
      gem = Dir.glob(File.join(File.dirname(app), "**", "cache", "fiddle-*.gem")).first
      refute_nil gem, "the runtime keeps no fiddle .gem in its cache"
      version = File.basename(gem, ".gem").delete_prefix("fiddle-")
      out, err, status = run_app({ "HOME" => dir }, app)
      assert_equal ["fiddle #{version}\n", "", 0], [out, err, status.exitstatus], "no Gemfile"

      without = bundled_gem_project(dir, "without", program, gems: {})
      out, err, status = run_app({ "HOME" => dir }, build_and_unpack(dir, without))
      assert_equal ["LoadError: cannot load such file -- fiddle\n", 0], [out, status.exitstatus], "a Gemfile without fiddle: #{err}"
      assert_includes err, "fiddle used to be loaded from the standard library, but is not part of the default gems since Ruby 4.0.0."

      with = bundled_gem_project(dir, "with", program, gems: { "fiddle" => [version, Digest::SHA256.file(gem).hexdigest] })
      out, err, status = run_app({ "HOME" => dir }, build_and_unpack(dir, with))
      assert_equal ["fiddle #{version}\n", "", 0], [out, err, status.exitstatus], "a Gemfile with fiddle"
    end
  end

  # A project in +dir+ named +name+ whose main.rb is +program+, with a
  # Gemfile and lockfile of +gems+ (name to version and SHA-256) from
  # RubyGems.org when +gems+ is given, and none otherwise.
  def bundled_gem_project(dir, name, program, gems: nil)
    project = File.join(dir, name)
    FileUtils.mkdir_p(File.join(project, ".git"))
    File.write(File.join(project, "main.rb"), program)
    return project unless gems

    platforms = [*Fledge::Platform.names, "ruby"].sort
    File.write(File.join(project, "Gemfile"), "source \"https://rubygems.org\"\n\n#{gems.keys.map { |gem| "gem \"#{gem}\"\n" }.join}")
    File.write(File.join(project, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n" \
      "#{gems.map { |gem, (version, _)| "    #{gem} (#{version})\n" }.join}\n" \
      "PLATFORMS\n#{platforms.map { |platform| "  #{platform}\n" }.join}\n" \
      "DEPENDENCIES\n#{gems.keys.map { |gem| "  #{gem}\n" }.join}\n" \
      "CHECKSUMS\n#{gems.map { |gem, (version, sha256)| "  #{gem} (#{version}) sha256=#{sha256}\n" }.join}\n" \
      "BUNDLED WITH\n  #{FakeProject.runtime_bundler}\n")
    project
  end

  # A program restarts itself as Ruby programs do, with exec
  # RbConfig.ruby, $0, *ARGV, and the runtime's bin/ruby hands the app's
  # own program back to its launcher. So the restart is the
  # same process running the same program, in the same locale, with the
  # same gems and environment: with no locale, from a folder whose name
  # is not ASCII, in the person's environment and in a hostile one, with
  # a Gemfile and without, and in a macOS .app, in the same bundle. On
  # Windows, where the runtime's ruby.exe runs the app's launcher in a
  # process of its own and waits for it, as Ruby's own exec does there,
  # the restart is a new process, and the same program, with the same
  # code page and AppUserModelID, console and windowed alike. The probe
  # compares what it sees after the restart with what it saw before.
  def test_a_restart_through_rbconfig_ruby_is_the_same_app_again
    Dir.mktmpdir do |dir|
      evil = File.join(dir, "evil")
      FileUtils.mkdir_p(evil)
      %w[json nonexistent bundler_setup].each { |name| File.write(File.join(evil, "#{name}.rb"), "raise 'the caller\\'s Ruby environment leaked into the restart'\n") }
      person = { "HOME" => dir, "GEM_HOME" => File.join(dir, "person gems"), "RUBYOPT" => "-W0", "RUBYLIB" => evil }
      hostile = person.merge("RUBYOPT" => "-rnonexistent", "BUNDLER_SETUP" => File.join(evil, "bundler_setup.rb"),
        "BUNDLE_GEMFILE" => File.join(evil, "Gemfile"), "RUBYGEMS_GEMDEPS" => "-")
      programs = [probe]
      programs << windowed_probe if @platform.os == "darwin" || @platform.windows?
      programs << bundled_probe

      programs.product([{ "HOME" => dir }, person, hostile]).each do |program, env|
        out, err, status = run_app(env, program, "restart")
        assert_equal ["restarted as itself\n", "", 0], [out, err, status.exitstatus], "#{program} with #{env.keys.join(', ')}"
      end
    end
  end

  # A child Ruby the app starts with the bundler/setup Bundler put in
  # RUBYOPT sets up the app's own Gemfile, as under bundle exec, though
  # the person's own Bundler settings, in HOME's .bundle/config, name
  # another, and so does their BUNDLE_GEMFILE, which on Windows, whose
  # variable names ignore case, they may spell bundle_gemfile.
  def test_a_child_ruby_of_a_bundler_app_sets_up_the_apps_gemfile
    Dir.mktmpdir do |dir|
      evil = person_gemfile(dir)
      gemfile = File.join(File.dirname(bundled_probe), "app", "Gemfile")
      spellings = @platform.windows? ? %w[BUNDLE_GEMFILE bundle_gemfile] : %w[BUNDLE_GEMFILE]

      spellings.each do |name|
        out, err, status = run_app({ "HOME" => dir, name => evil }, bundled_probe, "child-gemfile")
        assert_equal ["", 0], [err, status.exitstatus], name
        assert File.identical?(out.chomp, gemfile), "#{name}: the child set up #{out.inspect}, not #{gemfile}"
      end
    end
  end

  # On Windows a person's bundle_gemfile is Bundler's BUNDLE_GEMFILE, but
  # Bundler's settings read ENV by Bundler's spelling alone (settings.rb,
  # Settings#initialize, at Bundler 4.0.20), so the app's ENV names its
  # Gemfile as BUNDLE_GEMFILE, where bundle exec keeps the person's
  # spelling, and a restart finds nothing changed. The probe's report
  # requires racc/cparse with no racc in its Gemfile, for which Ruby
  # warns under Bundler, as under bundle exec (lib/bundled_gems.rb,
  # build_message), and the report says nothing else on standard error.
  def test_a_bundler_app_spells_its_gemfile_as_bundler_does_through_a_restart
    skip "only Windows' variable names ignore case" unless @platform.windows?
    Dir.mktmpdir do |dir|
      gemfile = File.join(File.dirname(bundled_probe), "app", "Gemfile")
      env = { "HOME" => dir, "bundle_gemfile" => person_gemfile(dir) }

      out, err, status = run_app(env, bundled_probe)
      report = JSON.parse(out[/^FLEDGE-PARITY (.*)$/, 1])
      racc = %r{\A.+:\d+: warning: racc/cparse is found in racc, which .*\r?\nYou can add racc to your Gemfile or gemspec to \w+ this \w+\.\r?\n}

      assert_equal ["", 0], [err.sub(racc, ""), status.exitstatus]
      assert_equal ["BUNDLE_GEMFILE"], report.fetch("ENV").keys.grep(/\Abundle_gemfile\z/i)
      assert File.identical?(report.fetch("ENV").fetch("BUNDLE_GEMFILE"), gemfile), report.fetch("ENV").fetch("BUNDLE_GEMFILE")
      assert_equal ["restarted as itself\n", "", 0], run_app(env, bundled_probe, "restart").then { |o, e, s| [o, e, s.exitstatus] }
    end
  end

  # bin/ruby hands only its first argument to the launcher, and only
  # when it is an app's program: with
  # an option before the program, it is plain Ruby, whose RubyGems reads
  # the person's GEM_HOME, as ruby -W1 main.rb would.
  def test_bin_ruby_runs_an_apps_program_through_its_launcher_unless_an_option_comes_first
    ruby = runtimes_ruby(File.dirname(probe))
    main = File.join(File.dirname(probe), "app", "main.rb")
    Dir.mktmpdir do |dir|
      gems = File.join(dir, "person gems")
      env = { "HOME" => dir, "GEM_HOME" => gems }
      seen = -> (*argv) { run_app(env, ruby, *argv).then { |out, err, status| [out.include?(gems), err, status.exitstatus] } }

      assert_equal [false, "", 0], seen.call(main, "gem-path")
      assert_equal [true, "", 0], seen.call("-W1", main, "gem-path")
    end
  end

  def test_a_missing_main_rb_exits_with_ex_noinput
    main = File.join(File.realpath(File.dirname(app)), "app", "main.rb")
    File.rename(main, "#{main}.away")
    out, err, status = run_app({}, app)

    assert_equal ["", 66], [out, status.exitstatus]
    assert_equal "#{@platform.executable('Hello')}: this app is incomplete: #{main.tr('/', File::ALT_SEPARATOR || '/')} is missing\n",
      err.gsub("\r\n", "\n")
  ensure
    File.rename("#{main}.away", main) if main && File.exist?("#{main}.away")
  end

  # A missing fledge.cfg is EX_NOINPUT, as a missing entry is.
  def test_a_missing_fledge_cfg_exits_with_ex_noinput
    config = File.join(File.realpath(File.dirname(app)), "fledge.cfg")
    File.rename(config, "#{config}.away")
    out, err, status = run_app({}, app)

    assert_equal ["", 66], [out, status.exitstatus]
    assert_equal "#{@platform.executable('Hello')}: this app is incomplete: #{config.tr('/', File::ALT_SEPARATOR || '/')} is missing\n",
      err.gsub("\r\n", "\n")
  ensure
    File.rename("#{config}.away", config) if config && File.exist?("#{config}.away")
  end

  # bin/ruby hands an app's own script to the app's launcher,
  # and exits with EX_SOFTWARE when it finds the launcher and the system
  # will not run it. The launcher here is executable, so bin/ruby finds
  # it, and is no program, so execv fails. On Windows a launcher is a
  # program that holds the launcher's mark (windows_relaunch.c), which
  # this file holds, and CreateProcessW fails.
  def test_bin_ruby_exits_with_ex_software_when_it_cannot_run_the_launcher
    folder = File.realpath(File.dirname(app))
    launcher = File.join(folder, @platform.executable("Hello"))
    # Kept out of the folder, where any executable file is a launcher.
    kept = "#{folder}.launcher"
    File.rename(launcher, kept)
    File.write(launcher, "not a program\n#{launcher_mark if @platform.windows?}\n")
    File.chmod(0o755, launcher)
    out, err, status = run_app({}, runtimes_ruby(folder), File.join(folder, "app", "main.rb"))

    assert_equal ["", 70], [out, status.exitstatus], err
    assert_includes err.tr("\\", "/"), "ruby: could not run #{launcher}: "
  ensure
    File.rename(kept, launcher) if kept && File.exist?(kept)
  end

  # In an app of one program, whose fledge.cfg has no sections, a
  # Windows runtime's ruby.exe takes only a program that holds the
  # launcher's mark for the app's launcher, so an installer's
  # uninstall.exe beside it is never run in its place
  # (windows_relaunch.c). With no launcher there, the app's program runs
  # as plain Ruby, and prints what it prints in the app, where whoami.exe,
  # standing in for uninstall.exe, would print a user's name.
  def test_ruby_exe_runs_no_other_program_beside_the_launcher_in_its_place
    skip "only Windows finds a launcher by its mark" unless @platform.windows?
    folder = File.realpath(File.dirname(app))
    launcher = File.join(folder, @platform.executable("Hello"))
    impostor = File.join(folder, "uninstall.exe")
    kept = "#{folder}.launcher"
    File.rename(launcher, kept)
    FileUtils.cp(File.join(ENV.fetch("SystemRoot", "C:/Windows"), "System32", "whoami.exe"), impostor)
    out, err, status = run_app({}, runtimes_ruby(folder), File.join(folder, "app", "main.rb"))

    assert_equal [expected, "", 0], [out, err, status.exitstatus]
  ensure
    FileUtils.rm_f(impostor) if impostor
    File.rename(kept, launcher) if kept && File.exist?(kept)
  end

  # The runtime's own Ruby in the built app's +folder+: bin/ruby, or on
  # Windows ruby\bin\ruby.exe.
  def runtimes_ruby(folder)
    @platform.windows? ? File.join(folder, "ruby", "bin", "ruby.exe") : File.join(folder, "bin", "ruby")
  end

  # The bytes every Windows launcher holds (runtime/launcher/launcher.h).
  def launcher_mark
    File.read(File.expand_path("../../runtime/launcher/launcher.h", __dir__))[/#define FLEDGE_LAUNCHER_MARK "([^"]+)"/, 1]
  end

  # On Linux, a library the app's gems load from the
  # distribution that this computer lacks stops the app before Ruby
  # starts, with EX_OSFILE and the library's name, never a LoadError
  # that names a gem; one it has changes nothing.
  def test_a_system_library_the_computer_lacks_is_named_before_ruby_starts
    skip "only a Linux app's gems load libraries from its distribution" unless @platform.os == "linux"
    config = File.join(File.realpath(File.dirname(app)), "fledge.cfg")
    original = File.read(config)
    present = @platform.musl? ? "libc.musl-#{@platform.cpu}.so.1" : "libm.so.6"

    File.write(config, "#{original}system_libraries = #{present}\n")
    assert_equal [expected, "", 0], run_app({}, app).then { |out, err, status| [out, err, status.exitstatus] }

    File.write(config, "#{original}system_libraries = #{present} libfledge-absent.so.1\n")
    out, err, status = run_app({}, app)
    assert_equal ["", 72], [out, status.exitstatus]
    assert_match(/\AHello: this app needs libfledge-absent\.so\.1, which this computer does not have \(.*libfledge-absent\.so\.1.*\)\. /, err)
    assert err.end_with?("Install it from your Linux distribution's packages, then run the app again\n"), err
  ensure
    File.write(config, original) if config && original
  end

  # Whether this computer's dynamic loader opens the library +name+ by
  # that name alone, as the launcher asks it to with the app's empty
  # environment: the test's Ruby asks it through Fiddle, outside the
  # bundle, which glibc's loader and musl's answer alike, where only
  # glibc's has a cache that ldconfig -p lists.
  def loads_by_name?(name)
    _, status = Open3.capture2e({}, RbConfig.ruby, "-rfiddle", "-e", "Fiddle.dlopen(ARGV[0])", name, unsetenv_others: true)
    status.success?
  end

  # On Linux, a typelib the app's gems load from the distribution that
  # this computer's libgirepository cannot load stops the app before Ruby
  # starts, with EX_OSFILE and the typelib's name, never Ruby's
  # GObjectIntrospection error from inside a gem; on a computer without
  # libgirepository at all, the app names that library.
  # test/integration/typelib_test.rb shows a gem's real typelib.
  def test_a_typelib_the_computer_lacks_is_named_before_ruby_starts
    skip "only a Linux app's gems load typelibs from its distribution" unless @platform.os == "linux"
    config = File.join(File.realpath(File.dirname(app)), "fledge.cfg")
    original = File.read(config)

    File.write(config, "#{original}system_typelibs = FledgeAbsent-1.0\n")
    out, err, status = run_app({}, app)

    assert_equal ["", 72], [out, status.exitstatus]
    if loads_by_name?("libgirepository-1.0.so.1")
      assert_equal "Hello: this app needs FledgeAbsent-1.0.typelib, which this computer does not have (Typelib file for namespace " \
        "'FledgeAbsent', version '1.0' not found). Install it from your Linux distribution's packages, then run the app again\n", err
    else
      assert_match(/\AHello: this app needs libgirepository-1\.0\.so\.1, which this computer does not have \(.*libgirepository-1\.0\.so\.1.*\)\. /, err)
    end
  ensure
    File.write(config, original) if config && original
  end

  # weave's libwarp needs its libweft by libweft's SONAME or install name,
  # which no file of the gem is named, as raylib-bindings' raygui needs
  # libraylib, and loads because the gem loads libweft first
  # (test/fixtures/weave). fledge build ships both, and the app loads them
  # as bundle exec does. A Windows DLL has no name but its file's, so no
  # DLL is needed by another. Fledge reads no SONAME rule of musl's
  # loader, so on musl Linux fledge build refuses the gem, naming the need.
  def test_a_gem_whose_libraries_need_each_other_by_their_own_names_ships_and_loads
    skip "only macOS and Linux load a library by a name of its own" if @platform.windows?
    dir = Dir.mktmpdir
    Minitest.after_run { FileUtils.rm_rf(dir) }
    if @platform.musl?
      _, err, status = fledge("build", "-o", File.join(dir, "dist"), carried(dir, WovenProject.write(dir)))
      refute_predicate status, :success?
      assert_includes err, "needs libweft"
      return
    end

    out, err, status = run_app({}, build_and_unpack(dir, WovenProject.write(dir), name: "Weave Probe"))

    assert_equal ["weft: twice 3 is 6\nwarp: knot 3 is 7\n", "", 0], [out, err, status.exitstatus]
  end

  # A gem's Ruby opens a library the computer provides by the name its
  # system gives it, through Fiddle, as ruby-vips opens libvips through
  # FFI, and no compiled file of the app lists the library
  # (test/fixtures/library_by_name): zlib's libz.so.1 on Linux and
  # libz.1.dylib on macOS, and ntdll.dll on Windows. The built app opens
  # it and calls its CRC-32, and writes what ruby main.rb writes.
  def test_a_gem_that_opens_a_library_by_its_name_finds_it_in_the_built_app
    Dir.mktmpdir do |dir|
      reference = File.join(dir, "reference.txt")
      Bundler.with_unbundled_env do
        out, status = Open3.capture2e(RbConfig.ruby, "-I", File.join(LIBRARY_BY_NAME, "gems", "crc_by_name", "lib"), File.join(LIBRARY_BY_NAME, "main.rb"), reference)
        assert_predicate status, :success?, out
      end
      name = { "linux" => "libz.so.1", "darwin" => "libz.1.dylib", "windows" => "ntdll.dll" }.fetch(@platform.os)
      line = "crc_by_name opened #{name}: crc32(\"hello\") is 3610a686\n"
      assert_equal line, File.read(reference), "the premise: ruby main.rb opens the library by that name"

      launcher = build_and_unpack(dir, LIBRARY_BY_NAME, name: "Library By Name")
      launcher = File.join(File.dirname(launcher), "Library By Name.app", "Contents", "MacOS", "Library By Name") if @platform.os == "darwin"
      report = File.join(dir, "report.txt")
      out, err, status = run_app({ "HOME" => dir }, launcher, report, chdir: dir)

      assert_equal ["", "", 0], [out, err, status.exitstatus]
      assert_equal line, File.read(report)
    end
  end

  # test/fixtures/library_by_name's fledge.kdl lists, in linux's
  # deb-depends, the package that provides the library its gem opens by
  # its name. The Depends of the .deb the build writes holds that package
  # beside the glibc the build recorded.
  def test_a_deb_depends_on_the_package_that_provides_a_library_a_gem_opens_by_its_name
    skip "only Linux has a .deb" unless @platform.os == "linux" && Fledge::Deb::ARCHITECTURES.key?(@platform.name)

    Dir.mktmpdir do |dir|
      deb = File.expand_path(build_printed(dir, LIBRARY_BY_NAME).fetch(1), Dir.pwd)
      depends, status = Open3.capture2e("dpkg-deb", "--show", "--showformat", "${Depends}", deb)
      assert_predicate status, :success?, depends

      assert_match(/\Alibc6 \(>= 2\.\d+\), zlib1g\z/, depends)
    end
  end

  # A gem's native library reads data files that the gem carries, as the
  # tk gem's Tcl reads its script library: in a folder it finds from the
  # path of its own file, and in another that an environment variable the
  # gem's Ruby sets names (test/fixtures/library_data). The built app
  # writes what ruby main.rb writes where it was unpacked, in a folder
  # named in ASCII, and again once
  # it is moved to a folder whose name has spaces and characters outside
  # ASCII, where it writes and ends as ruby main.rb does from a project
  # in a folder so named: on Windows, Fiddle opens the library with
  # LoadLibraryA, which reads its path in the ANSI code page, as under
  # ruby.exe.
  def test_a_gems_library_finds_its_data_files_where_the_app_is_unpacked_and_where_it_is_moved
    Dir.mktmpdir do |dir|
      project = LexiconProject.write(dir)
      reference = ruby_main_rb(project)
      assert_equal "beside the library: bonjour, from a file beside the library\nby LEXICON_LIBRARY: le renard brun\n", reference,
        "the premise: ruby main.rb finds both data files"

      launcher = build_and_unpack(dir, project, name: "Library Data", place: File.join(dir, "ascii"))
      assert_equal [reference, "", 0], run_app({ "HOME" => dir }, launcher, chdir: dir).then { |out, err, status| [out, err, status.exitstatus] }

      moved = File.join(dir, "Moved Apps", "Ünïcödé 日本")
      FileUtils.mkdir_p(moved)
      FileUtils.mv(File.dirname(launcher), moved)
      launcher = File.join(moved, File.basename(File.dirname(launcher)), File.basename(launcher))
      moved_project = File.join(moved, "lexicon-project")
      FileUtils.cp_r(project, moved_project)
      expected = ruby_main_rb_result(moved_project)
      out, err, status = run_app({ "HOME" => dir }, launcher, chdir: dir)
      assert_equal expected, [out, status.exitstatus], err
    end
  end

  # What +project+'s main.rb writes under ruby, with the project's gem on
  # the load path, as the other tests here run it, in an environment
  # with none of the test run's Bundler.
  def ruby_main_rb(project)
    Bundler.with_unbundled_env do
      out, err, status = Open3.capture3(RbConfig.ruby, "-I", File.join(project, "gems", "lexicon", "lib"), "main.rb", chdir: project)
      assert_predicate status, :success?, err
      out
    end
  end

  # What +project+'s main.rb writes on standard output under ruby, as
  # #ruby_main_rb runs it, and its exit status, whether or not it fails.
  def ruby_main_rb_result(project)
    Bundler.with_unbundled_env do
      out, _, status = Open3.capture3(RbConfig.ruby, "-I", File.join(project, "gems", "lexicon", "lib"), "main.rb", chdir: project)
      [out, status.exitstatus]
    end
  end

  # On Windows, a DLL of Microsoft's Visual C++ runtime that the app's
  # gems need and the app does not carry (visual_c_runtime: central),
  # and that System32 lacks, stops the app before Ruby starts, with
  # EX_OSFILE and the Redistributable's name, never a LoadError or a
  # Fiddle::DLError that names a gem; a DLL System32 holds changes
  # nothing. The launcher looks for files by name, so kernel32.dll, in
  # every System32, stands in for a runtime's DLL the computer has.
  def test_a_visual_c_runtime_the_computer_lacks_is_named_before_ruby_starts
    skip "only a Windows app's gems need Microsoft's Visual C++ runtime" unless @platform.windows?
    config = File.join(File.realpath(File.dirname(app)), "fledge.cfg")
    original = File.binread(config)

    File.binwrite(config, "#{original}visual_c_runtime = kernel32.dll\n")
    assert_equal [expected, "", 0], run_app({}, app).then { |out, err, status| [out, err, status.exitstatus] }

    File.binwrite(config, "#{original}visual_c_runtime = kernel32.dll fledge-absent140.dll\n")
    out, err, status = run_app({}, app)
    assert_equal ["", 72], [out, status.exitstatus]
    redistributable = @platform.name.start_with?("aarch64") ? "vc_redist.arm64.exe" : "vc_redist.x64.exe"
    folder = err[/ \((.+) has no fledge-absent140\.dll\)/, 1].to_s
    assert folder.casecmp?(File.join(ENV.fetch("SystemRoot"), "System32").tr("/", "\\")), err
    assert_equal "#{@platform.executable('Hello')}: this app needs Microsoft's Visual C++ Redistributable, which this computer does not have " \
      "(#{folder} has no fledge-absent140.dll). Install it from https://aka.ms/vc14/#{redistributable}, then run the app again\n", err
  ensure
    File.binwrite(config, original) if config && original
  end

  # test/fixtures/visual_c_runtime's gem imports MSVCP140.dll, and its
  # fledge.kdl says accept-additional-license-obligations { visual-c-runtime }: fledge build copies
  # it, and each DLL of the runtime it imports in turn, from the building
  # computer's System32 into the app's ruby\bin, and Windows
  # loads those copies and no other DLL of the runtime, as it would on a
  # computer without Microsoft's Redistributable. Which DLLs MSVCP140.dll
  # imports differs by system: x64's imports VCRUNTIME140.dll and
  # VCRUNTIME140_1.dll, and ARM64's only VCRUNTIME140.dll, so the app's
  # copies, not a list here, say which DLLs Windows loads.
  def test_a_windows_app_carries_the_visual_c_runtime_and_loads_its_copies
    skip "only a Windows app's gems need Microsoft's Visual C++ runtime" unless @platform.windows?

    Dir.mktmpdir do |dir|
      launcher = build_and_unpack(dir, File.expand_path("../fixtures/visual_c_runtime", __dir__))
      carried = File.join(File.dirname(launcher), "ruby", "bin")
      copies = Dir.children(carried).grep(Fledge::Linkage::VISUAL_C_RUNTIME).map(&:downcase)

      out, err, status = run_app({ "HOME" => dir }, launcher, chdir: dir)

      assert_equal ["", 0], [err, status.exitstatus], out
      frequency, *loaded = out.lines(chomp: true)
      assert_match(/\Afrequency: [1-9]\d*\z/, frequency)
      dlls = loaded.to_h { |line| line.split(": ", 2) }.reject { |_, path| path.empty? }
      assert_equal copies.sort, dlls.keys.sort, out
      dlls.each do |dll, path|
        assert File.identical?(path, File.join(carried, dll)), "Windows loaded #{dll} from #{path.inspect}, not from #{carried}"
      end
    end
  end

  # The gem-shaped app: exe/my_cool_app, with phrasebook and the
  # runtime's own build of ledger set up by Bundler as bundle exec would.
  def test_the_gem_shaped_app_runs_with_its_gems_and_its_status
    Dir.mktmpdir do |dir|
      out, err, status = run_app({ "HOME" => dir }, my_cool_app, "5")

      assert_equal my_cool_app_line, out
      assert_equal ["", 5], [err, status.exitstatus]
    end
  end

  # Nothing of the person's Bundler (their ~/.bundle/config, BUNDLE_*,
  # BUNDLER_VERSION) changes which gems the app loads, and running it
  # changes nothing in its folder: frozen, Bundler neither installs nor
  # rewrites the lockfile.
  def test_the_gem_shaped_app_ignores_the_persons_bundler_and_writes_nothing
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, ".bundle"))
      File.write(File.join(dir, ".bundle", "config"), <<~YAML)
        ---
        BUNDLE_GEMFILE: "#{File.join(dir, 'Gemfile')}"
        BUNDLE_FORCE_RUBY_PLATFORM: "true"
        BUNDLE_WITHOUT: "default"
        BUNDLE_PATH: "#{dir}"
        BUNDLE_AUTO_INSTALL: "true"
      YAML
      env = {
        "HOME" => dir,
        "USERPROFILE" => dir,
        "BUNDLE_GEMFILE" => File.join(dir, "Gemfile"),
        "BUNDLE_FROZEN" => "false",
        "BUNDLE_WITHOUT" => "default",
        "BUNDLE_APP_CONFIG" => dir,
        "BUNDLER_VERSION" => "2.1.0",
        "GEM_HOME" => dir,
        "RUBYOPT" => "-rnonexistent",
      }
      root = File.dirname(my_cool_app)
      before = snapshot(root)

      out, err, status = run_app(env, my_cool_app)

      assert_equal my_cool_app_line, out
      assert_equal ["", 0], [err, status.exitstatus]
      assert_equal before, snapshot(root)
    end
  end

  # An app whose Gemfile.lock names a Bundler the runtime's Ruby
  # does not ship runs with that Bundler, as bundle exec does, and tells a
  # Ruby it starts so, whatever BUNDLER_VERSION the person has.
  def test_an_app_runs_the_bundler_its_lockfile_names
    Dir.mktmpdir do |dir|
      program = built(File.join(Parity::BUNDLED_WITH_APP, "exe", "bundled_with"))

      out, err, status = run_app({ "HOME" => dir, "BUNDLER_VERSION" => "2.1.0" }, program, "4")

      assert_equal ["Bundler 4.0.20 set up glossary 1.0.0, and BUNDLER_VERSION is 4.0.20\n", "", 4], [out, err, status.exitstatus]
    end
  end

  # A Gemfile may ask for the Ruby the app runs on by its .ruby-version,
  # which names a preview as 4.1.0-preview1. Bundler compares it with
  # Gem.ruby_version, 4.1.0.preview1 on a preview and 4.1.0.dev on a
  # build of Ruby's master, so fledge build must read the runtime's Ruby
  # as that version, and the app's own Bundler then starts the app. A
  # runtime read as plain 4.1.0 would build an app its Bundler refuses.
  def test_an_app_whose_gemfile_names_the_runtimes_ruby_by_its_ruby_version_file_starts
    Dir.mktmpdir do |dir|
      version = runtime_ruby_version
      out, err, status = run_app({ "HOME" => dir }, named_ruby_app(dir, version))

      assert_equal ["#{version}\n", "", 0], [out, err, status.exitstatus]
    end
  end

  # Windows' Ruby takes its locale from the console's code page, and where
  # the process has no console, as under a CI runner's shell, from the
  # system's ANSI code page. Under
  # UTF-8, Ruby kept the $LOAD_PATH entries it makes itself with no
  # encoding, and Bundler, setting up an app unpacked under "Ünïcödé 日本",
  # stopped with "incompatible character encodings: UTF-8 and BINARY"
  # (Bundler::SharedHelpers#clean_load_path), which a console on code
  # page 437 hid.
  def test_a_bundler_app_unpacked_outside_ascii_starts_under_a_utf8_console_code_page
    skip "console code pages are Windows'" unless @platform.windows?

    Dir.mktmpdir do |dir|
      version = runtime_ruby_version
      program = named_ruby_app(dir, version)

      out, err, status = under_code_page(65_001) { run_app({ "HOME" => dir }, program) }

      assert_equal ["#{version}\n", "", 0], [out, err, status.exitstatus]
    end
  end

  # RUBY_VERSION in the runtime's Ruby: its version's numbers, which a
  # preview's shares with its release.
  def runtime_ruby_constant = runtime_ruby_version[/\A\d+\.\d+\.\d+/]

  # Whether the runtime's Ruby has YJIT, as its rbconfig.rb says: which
  # platforms' rubies have it follows Outfit's release.
  def runtime_has_yjit?
    runtime = File.join(@runtimes, Fledge::Runtimes.file_name(@platform))
    rbconfig = Fledge::Archive.names(runtime).find { |name| name.end_with?("/rbconfig.rb") }
    Fledge::Archive.read(runtime, rbconfig).match?(/CONFIG\["YJIT_SUPPORT"\] = "(?!no")/)
  end

  def runtime_ruby_version
    Fledge::RuntimeContents.read(File.join(@runtimes, Fledge::Runtimes.file_name(@platform))).ruby_version
  end

  # The launcher of named_ruby_project's app for +version+, built once a
  # run, unpacked into +dir+.
  def named_ruby_app(dir, version)
    archive = shared_build("named_ruby #{version}") { |work| named_ruby_project(work, version) }.first
    unpack_app(archive, "NamedRuby", unpacked_in(dir))
  end

  # A project whose Gemfile has no gems and asks for the Ruby the app runs
  # on by its .ruby-version, written into +dir+.
  def named_ruby_project(dir, version)
    project = File.join(dir, "named_ruby")
    FileUtils.mkdir_p(project)
    File.write(File.join(project, ".ruby-version"), "#{version.sub(/\A(\d+\.\d+\.\d+)\./, '\1-')}\n")
    File.write(File.join(project, "Gemfile"), "ruby file: \".ruby-version\"\n")
    File.write(File.join(project, "Gemfile.lock"), "GEM\n  specs:\n\nPLATFORMS\n  ruby\n\nDEPENDENCIES\n\nRUBY VERSION\n  ruby #{version}\n")
    File.write(File.join(project, "main.rb"), "puts Gem.ruby_version\n")
    project
  end

  # Runs the block with this process's console on code page +code_page+,
  # where the app's Ruby reads its locale from, and puts the console's
  # code page back after. Windows' chcp sets it. Where this process has
  # no console, chcp does nothing and the app's Ruby reads the ANSI code
  # page, which is UTF-8 as well.
  def under_code_page(code_page)
    before = chcp
    chcp(code_page)
    yield
  ensure
    chcp(before) if before
  end

  def chcp(code_page = nil)
    out, = Open3.capture2e(File.join(ENV.fetch("SystemRoot", "C:\\Windows"), "System32", "chcp.com"), *code_page&.to_s)
    out[/Active code page: (\d+)/, 1]&.to_i
  end

  # Bundler raises when it cannot set up the app's gems, here because the
  # app's Gemfile has moved past its lockfile, which Bundler, frozen as
  # the app's .bundle/config makes it, refuses. Under bundle exec, Ruby
  # reports the error as it reports any it doesn't rescue, and exits with
  # status 1; so does the app, whichever launcher started it.
  def test_an_app_whose_bundler_cannot_set_up_its_gems_ends_as_ruby_ends_for_an_error_it_does_not_rescue
    Dir.mktmpdir do |dir|
      project = File.join(dir, "moved_on")
      FileUtils.mkdir_p(project)
      File.write(File.join(project, "Gemfile"), "source \"https://rubygems.org\"\n")
      File.write(File.join(project, "Gemfile.lock"), "GEM\n  remote: https://rubygems.org/\n  specs:\n\nPLATFORMS\n  ruby\n\nDEPENDENCIES\n")
      File.write(File.join(project, "main.rb"), "puts :ran\n")
      program = build_and_unpack(dir, project)
      File.write(File.join(File.dirname(program), "app", "Gemfile"), "source \"https://rubygems.org\"\ngem \"rake\"\n")

      out, err, status = run_app({ "HOME" => dir }, program)
      report = err.gsub("\r\n", "\n")

      assert_equal ["", 1], [out, status.exitstatus], err
      assert_match(/^.+: The dependencies in your gemfile changed, but the lockfile can't be updated because frozen mode is set \(Bundler::ProductionError\)$/, report)
      assert_includes report, "You have added to the Gemfile:\n* rake\n"
      refute_includes report, "could not set up this app's gems"
    end
  end

  def test_a_gem_shaped_app_without_its_program_exits_with_ex_noinput
    program = File.join(File.realpath(File.dirname(my_cool_app)), "app", "exe", "my_cool_app")
    File.rename(program, "#{program}.away")
    out, err, status = run_app({}, my_cool_app)

    assert_equal ["", 66], [out, status.exitstatus]
    assert_equal "#{@platform.executable('MyCoolApp')}: this app is incomplete: #{program.tr('/', File::ALT_SEPARATOR || '/')} is missing\n",
      err.gsub("\r\n", "\n")
  ensure
    File.rename("#{program}.away", program) if program && File.exist?("#{program}.away")
  end

  # Every file under +root+, with its size and modification time.
  def snapshot(root)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: root).sort.map do |path|
      stat = File.lstat(File.join(root, path))
      [path, stat.size, stat.mtime.to_f]
    end
  end

  def test_the_apps_exit_status_reaches_the_caller
    Dir.mktmpdir do |dir|
      out, _, status = run_app({ "HOME" => dir }, app, "3")

      assert_equal [expected, 3], [out, status.exitstatus]
    end
  end

  # test/fixtures/cli_tool is run beside ruby main.rb, with the same
  # arguments and standard input, and what each wrote on standard output
  # and error, its exit status, and what it recorded as it ended (its
  # at_exit hook's line in a log) must be the same. Each test also says
  # what that is, so that two runs that fail alike do not pass.
  def test_a_pipe_feeds_the_app_to_its_end_and_takes_its_output
    lines = Array.new(20_000) { |number| "line #{number}\n" }
    expected_out = "#{lines.join.upcase}done 20000 lines\n"

    built_run, reference_run = both_ways("upcase", stdin: lines.join)

    assert_equal [expected_out, "", 0, "at_exit NilClass -\n"], reference_run
    assert_equal reference_run, built_run
  end

  def test_the_reader_of_the_apps_output_closing_the_pipe_early_ends_it_as_it_ends_ruby
    built_run, reference_run = both_ways("flood", first_lines: 1)

    assert_equal "line 1\n", reference_run.first
    assert_match(/\Aat_exit Errno::\w+ -\n\z/, reference_run.last)
    assert_equal reference_run, built_run
  end

  def test_the_exit_status_the_program_chooses_ends_the_app
    built_run, reference_run = both_ways("exit", "3")

    assert_equal ["", "", 3, "at_exit SystemExit 3\n"], reference_run
    assert_equal reference_run, built_run
  end

  def test_an_error_the_program_does_not_rescue_ends_the_app_as_it_ends_ruby
    built_run, reference_run = both_ways("error")

    raised_on = File.readlines(File.join(CLI_TOOL, "main.rb")).index { |line| line.include?("raise ") } + 1
    assert_equal ["", "main.rb:#{raised_on}:in '<main>': the program's own error (RuntimeError)\n", 1, "at_exit RuntimeError -\n"], reference_run
    assert_equal reference_run, built_run
  end

  def test_sigterm_ends_the_app_as_it_ends_ruby_with_its_ensure_clauses_and_at_exit_hooks_run
    skip "Windows has no SIGTERM to send a process" if @platform.windows?

    built_run, reference_run = both_ways("wait", signal: "TERM")

    assert_equal ["", "", "signal 15", "ready\nensure ran (SignalException: SIGTERM)\nat_exit SignalException -\n"], reference_run
    assert_equal reference_run, built_run
  end

  # A pseudo-terminal, or on Windows a pseudoconsole, is the terminal here,
  # as on a person's computer: the test is the person at its keyboard.
  def test_raw_mode_through_io_console_reads_one_key_without_enter_as_under_ruby
    built_run, reference_run = both_in_a_terminal("key", ready: /ready\r?\n/, keys: "x")

    # Windows' console ends every line with a carriage return and a line feed.
    assert_equal [@platform.windows? ? "ready\r\nkey \"x\"\r\n" : "ready\nkey \"x\"\r\n", "echo true false\necho after true\nat_exit NilClass -\n"], reference_run
    assert_equal reference_run, built_run
  end

  def test_reline_reads_a_line_from_the_terminal_as_under_ruby
    # Reline writes cursor movements around the line, which depend on the
    # timing of the terminal's answers, so the comparison is of the line
    # the program read and what it logged.
    built_run, reference_run = both_in_a_terminal("line", ready: /prompt>/, keys: "hello\r").map do |shown, log|
      [shown[/line ".*"/], log]
    end

    assert_equal [%(line "hello"), "at_exit NilClass -\n"], reference_run
    assert_equal reference_run, built_run
  end

  def test_the_app_starts_a_child_reads_its_output_and_waits_for_its_status
    built_run, reference_run = both_ways("child", "7")

    assert_equal ["child said \"child ran\" and ended with 7\n", "", 0, "at_exit NilClass -\n"], reference_run
    assert_equal reference_run, built_run
  end

  # test/fixtures/windowed_app, built as a windowed app: on macOS
  # an .app bundle that Apple's codesign verifies, strictly and deeply,
  # and whose Info.plist plutil reads; on Windows a GUI program; on
  # Linux a folder with a desktop entry. Run by its program, it writes
  # its report and exits with the status it is given; on Windows it has
  # no console, and its AppUserModelID is its identifier.
  def test_the_windowed_app_runs_from_its_bundle_or_folder
    need_runtime(opt_in: true)
    Dir.mktmpdir do |dir|
      folder = File.dirname(build_and_unpack(dir, WINDOWED_APP, name: "Hello Window"))
      program = File.join(folder, @platform.executable("Hello Window"))
      case @platform.os
      when "darwin"
        bundle = File.join(folder, "Hello Window.app")
        program = File.join(bundle, "Contents", "MacOS", "Hello Window")
        out, status = Open3.capture2e("codesign", "--verify", "--strict", "--deep", "--verbose=2", bundle)
        assert_predicate status, :success?, out
        out, status = Open3.capture2e("plutil", "-extract", "CFBundleIdentifier", "raw", File.join(bundle, "Contents", "Info.plist"))
        assert_equal ["com.setdef.fledge.HelloWindow\n", true], [out, status.success?]
        out, status = Open3.capture2e("plutil", "-extract", "CFBundleDocumentTypes.1.CFBundleTypeExtensions.0", "raw",
          File.join(bundle, "Contents", "Info.plist"))
        assert_equal ["hellowindow\n", true], [out, status.success?]
      when "windows"
        header = File.binread(program, 4096)
        assert_equal 2, header.byteslice(header.byteslice(0x3C, 4).unpack1("V") + 24 + 68, 2).unpack1("v"), "its PE Subsystem is GUI"
      else
        desktop = File.read(File.join(folder, "com.setdef.fledge.HelloWindow.desktop"))
        assert_includes desktop, "Exec=\"Hello Window\" %F\n"
        assert_includes desktop, "MimeType=inode/directory;application/x-hellowindow;\n"
        types = File.read(File.join(folder, "share/mime/packages/com.setdef.fledge.HelloWindow.xml"))
        assert_includes types, %(<mime-type type="application/x-hellowindow">\n    <comment>Hello Window report</comment>\n    <glob pattern="*.hellowindow"/>\n)
      end

      report = File.join(dir, "report.json")
      _, err, status = run_app({ "HOME" => dir }, program, report, "4")

      assert_equal ["", 4], [err, status.exitstatus]
      facts = { "ruby" => runtime_ruby_constant, "platform" => expected_platform, "program" => "main.rb", "folder" => "app", "arguments" => 2 }
      facts.merge!("console" => false, "app_user_model_id" => "com.setdef.fledge.HelloWindow") if @platform.windows?
      facts["yjit"] = true if runtime_has_yjit?
      assert_equal facts, JSON.parse(File.read(report))
    end
  end

  # In a macOS .app the launcher runs from Contents/MacOS, beside links
  # to the runtime and the app in Contents/Resources
  # (Fledge::MacBundle). $0, __FILE__, __dir__, and Ruby's prefix all
  # name the app's real folder there, so File.dirname(__FILE__) is
  # __dir__, as under ruby.
  def test_a_mac_apps_program_runs_from_the_folder_it_really_is_in
    skip "only a macOS .app runs its program through links" unless @platform.os == "darwin"

    out, err, status = run_app({ "HOME" => Dir.tmpdir }, windowed_probe)
    assert_equal ["", 0], [err, status.exitstatus]
    report = JSON.parse(out[/^FLEDGE-PARITY (.*)$/, 1].to_s)
    resources = File.realpath(File.join(File.dirname(windowed_probe, 2), "Resources"))

    assert_equal [File.join(resources, "app", "main.rb")] * 3, report.values_at("$0", "__FILE__", "$PROGRAM_NAME")
    assert_equal [File.join(resources, "app"), resources], [report["__dir__"], report.dig("paths", "prefix")]
  end

  # test/fixtures/programs: a console program and a windowed one,
  # built into one folder, each run by its own name, open one save, and
  # say they run one project on one Ruby. A copy renamed by hand finds no
  # program of its name in fledge.cfg, and exits with EX_NOINPUT.
  def test_several_programs_share_one_folder_and_one_save
    Dir.mktmpdir do |dir|
      folder = File.dirname(build_and_unpack(dir, PROGRAMS, name: "Shared Save"))
      console = File.join(folder, @platform.executable("shared-save"))
      windowed = File.join(folder, @platform.executable("Shared Save"))
      windowed = File.join(folder, "Shared Save.app", "Contents", "MacOS", "Shared Save") if @platform.os == "darwin"
      save = File.join(dir, "save.jsonl")
      report = File.join(dir, "report.json")

      assert_equal ["", "", 0], run_app({ "HOME" => dir }, console, save).then { |out, err, status| [out, err, status.exitstatus] }
      _, err, status = run_app({ "HOME" => dir }, windowed, save, report)
      assert_equal ["", 0], [err, status.exitstatus]
      out, err, status = run_app({ "HOME" => dir }, console, save)
      assert_equal ["", 0], [err, status.exitstatus]

      read = JSON.parse(File.read(report)).fetch("read")
      entries = out.lines.map { |line| JSON.parse(line) }
      assert_equal [["shared-save"], ["shared-save", "Shared Save"]], [read.map { |entry| entry["by"] }, entries.map { |entry| entry["by"] }]
      assert_equal read.first, entries.first, "the windowed program read what the console one saved"
      assert_equal [1, 1], %w[project ruby].map { |key| entries.map { |entry| entry.fetch(key) }.uniq.size }
      assert entries.first.fetch("project").start_with?(File.realpath(folder)), "the project is the one in the built folder"

      renamed = File.join(File.dirname(File.realpath(console)), @platform.executable("renamed"))
      FileUtils.cp(File.realpath(console), renamed)
      _, err, status = run_app({ "HOME" => dir }, renamed, save)
      assert_equal 66, status.exitstatus
      assert_includes err, "has no program named renamed"
    end
  end

  # --sign signs every compiled file of an app with the identity
  # FLEDGE_TEST_SIGN_IDENTITY names: "-", ad hoc, on any Mac, and in CI a
  # self-signed certificate it makes. On macOS every Mach-O program and library of a console
  # app's folder and of a bundle carries the hardened runtime, a
  # timestamp, and Fledge's entitlements, then the bundle and its disk
  # image are signed, and YJIT still writes machine code. On Windows
  # signtool verifies every PE file and the setup program, signed by
  # makensis as it wrote it. The apps build on the default runtime.
  def test_a_signed_build_signs_all_its_code
    identity = signing_identity
    Dir.mktmpdir do |dir|
      hello = signed_build(dir, HELLO, identity)
      windowed = signed_build(dir, WindowedApps.default(File.join(dir, "window")), identity)
      @platform.windows? ? check_signed_windows(hello, windowed) : check_signed_mac(dir, hello, windowed, timestamped: identity != "-")
    end
  end

  # A project's entitlements are in the signature of the app's program and
  # of nothing else, one of Fledge's that it turns off is in none, and
  # macOS starts the app. Only a program that turns YJIT on needs the one
  # that is off here.
  def test_a_signed_app_has_its_projects_entitlements_in_its_program_alone
    skip "entitlements are macOS's" unless @platform.os == "darwin"
    identity = signing_identity
    camera, memory = "com.apple.security.device.camera", "com.apple.security.cs.allow-unsigned-executable-memory"
    Dir.mktmpdir do |dir|
      [["console", "Hi"], ["windowed", "Hi.app/Contents/MacOS/Hi"]].each do |kind, program|
        project = File.join(dir, kind)
        FileUtils.mkdir_p(project)
        File.write(File.join(project, "main.rb"), "require \"openssl\"\nputs :started\n")
        File.write(File.join(project, "app.entitlements"), Fledge::PropertyList.dump({ camera => true, memory => false }))
        File.write(File.join(project, "fledge.kdl"), "name \"Hi\"\nkind \"#{kind}\"\nidentifier \"com.example.fledge.Hi\"\nmacos { entitlements \"app.entitlements\" }\n")

        folder = signed_build(project, project, identity).first.delete_suffix(".tar.gz")

        runtime = (kind == "windowed") ? "Hi.app/Contents/Resources" : "."
        others = [File.join(runtime, "bin/ruby"), *Dir.glob(File.join(runtime, "lib/libruby*.dylib"), base: folder)]
        signatures = [program, *others].to_h { |file| [file, signature(File.join(folder, file))] }
        assert_equal [program], signatures.select { |_, said| said.include?(camera) }.keys
        assert_empty signatures.select { |_, said| said.include?(memory) }.keys
        assert_equal ["started\n", "", 0], run_app({ "HOME" => dir }, File.join(folder, program)).then { |out, err, status| [out, err, status.exitstatus] }
      end
    end
  end

  # The bundle holds the profile it was given, sealed by its signature, and
  # its program has the team and the identifier the profile gives. The
  # profile is made for the test, so macOS wouldn't open the app.
  def test_a_signed_app_holds_its_provisioning_profile
    skip "provisioning profiles are macOS's" unless @platform.os == "darwin"
    identity = signing_identity
    skip "a provisioning profile lists a certificate, and an ad hoc signature has none (CI makes one)" if identity == "-"
    push = "com.apple.developer.aps-environment"
    Dir.mktmpdir do |dir|
      profile = File.join(dir, "distribution.provisionprofile")
      File.binwrite(profile, MadeProfile.bytes({ push => "production" }, application: "ABCDE12345.com.setdef.fledge.*",
        certificates: [Fledge::MacSigning::Certificate.new(identity).der]))
      project = WindowedApps.default(File.join(dir, "window"))
      File.write(File.join(project, "app.entitlements"), Fledge::PropertyList.dump({ push => "development" }))
      File.write(File.join(project, "fledge.kdl"), "macos { entitlements \"app.entitlements\" }\n", mode: "a")

      out, err, status = fledge("build", "--sign", identity, "--provisioning-profile", profile, "-o", File.join(dir, "dist"), project)

      assert_predicate status, :success?, err
      assert_includes err, "The app's #{push} is production, as the provisioning profile has it"
      refute_match(/ABCDE12345|#{MadeProfile::NAME}/o, out + err)
      bundle = File.join(File.expand_path(out.lines.first.chomp, Dir.pwd).delete_suffix(".tar.gz"), "Hello Window.app")
      assert_equal File.binread(profile), File.binread(File.join(bundle, "Contents", "embedded.provisionprofile"))
      verified, status = Open3.capture2e("codesign", "--verify", "--strict", "--deep", "--verbose=2", bundle)
      assert_predicate status, :success?, verified
      ["production", "ABCDE12345.com.setdef.fledge.HelloWindow", "com.apple.developer.team-identifier"].each { |held| assert_includes signature(bundle), held }
    end
  end

  # Windows' setup program is what an opt-in runtime makes differently:
  # its makensis compresses with LZMA's module, where a default
  # runtime's compresses with bzip2's, and signs the uninstaller and the
  # setup program as it writes them. The other systems sign what the
  # runtime holds the same way on either runtime.
  def test_a_signed_build_on_the_opt_in_runtime_signs_the_setup_program_it_compresses_differently
    skip "only Windows's setup program, which makensis signs as it writes it, differs between the runtimes" unless @platform.windows?
    identity = signing_identity
    need_runtime(opt_in: true)

    Dir.mktmpdir do |dir|
      windowed = signed_build(dir, WindowedApps.opt_in, identity)
      check_signed_pe_files(windowed)
      check_signed_setup_program(windowed)
    end
  end

  # The identity to sign with, from FLEDGE_TEST_SIGN_IDENTITY, or a skip
  # where the system's apps aren't signed or the variable is empty.
  def signing_identity
    identity = ENV["FLEDGE_TEST_SIGN_IDENTITY"].to_s
    skip "Linux apps are not signed" if @platform.os == "linux"
    skip "FLEDGE_TEST_SIGN_IDENTITY is empty, so there is no identity to sign with (\"-\" signs ad hoc on a Mac)" if identity.empty?
    identity
  end

  # Builds +source+ signed with +identity+ into DIR/dist, and returns the
  # paths fledge build printed: the archive, and any installer.
  def signed_build(dir, source, identity)
    out, err, status = fledge("build", "--sign", identity, "-o", File.join(dir, "dist"), source)
    assert_predicate status, :success?, err
    out.lines.map { |line| File.expand_path(line.chomp, Dir.pwd) }
  end

  def check_signed_mac(dir, hello, windowed, timestamped:)
    hardened = timestamped ? /flags=0x10000\(runtime\).*^Timestamp=/m : /flags=0x10002\(adhoc,runtime\)/
    folder = hello.first.delete_suffix(".tar.gz")
    code = Fledge::Signing.code_files(folder, :macho).reject { |file| Fledge::MacSigning.object_file?(file) }
    assert_includes code, File.join(folder, "Hello")
    code.each { |file| assert_match(hardened, signature(file), file) }
    assert_includes signature(File.join(folder, "Hello")), "com.apple.security.cs.allow-unsigned-executable-memory"
    out, err, status = run_app({ "HOME" => dir }, File.join(folder, "Hello"))
    assert_equal [expected, "", 0], [out, err, status.exitstatus]

    bundle = File.join(windowed.first.delete_suffix(".tar.gz"), "Hello Window.app")
    verified, status = Open3.capture2e("codesign", "--verify", "--strict", "--deep", "--verbose=2", bundle)
    assert_predicate status, :success?, verified
    assert_includes signature(bundle), "Identifier=com.setdef.fledge.HelloWindow"
    assert_match(hardened, signature(bundle))
    Fledge::Signing.code_files(File.join(bundle, "Contents", "Resources"), :macho).each do |file|
      assert_match(hardened, signature(file), file) unless Fledge::MacSigning.object_file?(file)
    end
    report = File.join(dir, "report.json")
    _, err, status = run_app({ "HOME" => dir }, File.join(bundle, "Contents", "MacOS", "Hello Window"), report, "0")
    assert_equal ["", 0], [err, status.exitstatus]
    assert JSON.parse(File.read(report)).fetch("yjit"), "YJIT wrote machine code under the hardened runtime"

    verified, status = Open3.capture2e("codesign", "--verify", "--strict", "--verbose=2", windowed.fetch(1))
    assert_predicate status, :success?, verified
  end

  def check_signed_windows(hello, windowed)
    check_signed_pe_files(hello, windowed)
    check_signed_setup_program(windowed)
  end

  # signtool verifies every PE file of the archive of each build, the
  # first path fledge build printed for it.
  def check_signed_pe_files(*builds)
    signtool = Fledge::WindowsSigning.signtool(ENV)
    builds.each do |build|
      folder = build.first.delete_suffix(".zip")
      code = Fledge::Signing.code_files(folder, :pe).select { |file| Fledge::WindowsSigning::EXTENSIONS.include?(File.extname(file)) }
      assert_includes code, File.join(folder, "#{File.basename(folder).delete_suffix("-#{@platform}")}.exe")
      verified, status = Open3.capture2e(signtool, "verify", "/pa", *code)
      assert_predicate status, :success?, verified
    end
  end

  # signtool verifies the setup program, the second path fledge build
  # printed for +windowed+.
  def check_signed_setup_program(windowed)
    verified, status = Open3.capture2e(Fledge::WindowsSigning.signtool(ENV), "verify", "/pa", windowed.fetch(1))
    assert_predicate status, :success?, verified
  end

  # --notarize, against the stand-in notary service of
  # test/support/stand_in_notary.rb, through fledge build as a developer
  # runs it, with the identity FLEDGE_TEST_SIGN_IDENTITY names (CI's
  # self-signed one; Apple notarizes no ad hoc signature, so "-" skips).
  # The windowed app's disk image goes to Apple signed, holding the
  # signed bundle; Apple's ticket is stapled to the image and then to the
  # bundle, before the archive is packed, so the archive holds the
  # stapled bundle, and the checksum is of the stapled image. The console
  # app's folder goes in a zip archive, and nothing is stapled to it.
  def test_a_notarized_build_staples_before_it_archives
    skip "notarization is Apple's" unless @platform.os == "darwin"
    identity = ENV["FLEDGE_TEST_SIGN_IDENTITY"].to_s
    skip "FLEDGE_TEST_SIGN_IDENTITY names no certificate's identity, which --notarize needs (CI makes one)" if ["", "-"].include?(identity)

    StandInNotary.with do |calls, submitted|
      Dir.mktmpdir do |dir|
        archive, image = notarized_build(dir, WindowedApps.default(File.join(dir, "window")), identity)
        stage = File.join(dir, "stage")
        image_name = File.basename(image)
        assert_equal [
          ["notarytool", "submit", image, "--keychain-profile", "fledge-test", "--wait", "--output-format", "json"],
          *%w[staple validate].map { |action| ["stapler", action, image_name, "(in #{File.realpath(File.dirname(image))})"] },
          *%w[staple validate].map { |action| ["stapler", action, "Hello Window.app", "(in #{File.realpath(archive.delete_suffix('.tar.gz'))})"] },
        ], calls.call
        sent = File.join(submitted, image_name)
        verified, status = Open3.capture2e("codesign", "--verify", "--strict", "--verbose=2", sent)
        assert_predicate status, :success?, "the image went to Apple signed: #{verified}"
        DiskImages.mounted(sent) do |mount|
          verified, status = Open3.capture2e("codesign", "--verify", "--strict", "--deep", "--verbose=2", File.join(mount, "Hello Window.app"))
          assert_predicate status, :success?, "the image held the signed bundle: #{verified}"
        end
        assert_equal Digest::SHA256.file(image).hexdigest, File.read("#{image}.sha256").split.first, "the checksum is of the stapled image"
        Fledge::Archive.unpack(archive, into: stage)
        bundle = File.join(stage, File.basename(archive, ".tar.gz"), "Hello Window.app")
        assert_equal StandInNotary::TICKET, File.read(File.join(bundle, "Contents", "CodeResources")).chomp, "the archive holds the stapled bundle"
        verified, status = Open3.capture2e("codesign", "--verify", "--strict", "--deep", "--verbose=2", bundle)
        assert_predicate status, :success?, verified

        before = calls.call.size
        archive, = notarized_build(dir, HELLO, identity)
        assert_equal [%w[notarytool submit]], calls.call.drop(before).map { |call| call.first(2) }
        assert_path_exists File.join(submitted, "Hello-#{@platform}.zip")
        assert_path_exists archive
      end
    end
  end

  # The contract test of --notarize, which only a person with the account runs:
  # Apple's real notary service, with a Developer ID Application
  # identity in FLEDGE_TEST_SIGN_IDENTITY and the keychain profile
  # FLEDGE_TEST_NOTARY_PROFILE names.
  # Gatekeeper must accept the disk image and the bundle as notarized,
  # and stapler must validate the ticket on each.
  def test_a_notarized_build_opens_with_gatekeepers_blessing
    profile = ENV["FLEDGE_TEST_NOTARY_PROFILE"].to_s
    skip "FLEDGE_TEST_NOTARY_PROFILE names no notarytool profile; a person with an Apple account runs this with theirs" if profile.empty?
    skip "notarization is Apple's" unless @platform.os == "darwin"

    Dir.mktmpdir do |dir|
      archive, image = notarized_build(dir, WindowedApps.default(File.join(dir, "window")), ENV.fetch("FLEDGE_TEST_SIGN_IDENTITY"), profile:)
      bundle = File.join(archive.delete_suffix(".tar.gz"), "Hello Window.app")
      [image, bundle].each do |path|
        validated, status = Open3.capture2e("xcrun", "stapler", "validate", path)
        assert_predicate status, :success?, validated
      end
      assessed, status = Open3.capture2e("spctl", "--assess", "--type", "open", "--context", "context:primary-signature", "-vv", image)
      assert_predicate status, :success?, assessed
      assert_includes assessed, "source=Notarized Developer ID"
      assessed, status = Open3.capture2e("spctl", "--assess", "--type", "execute", "-vv", bundle)
      assert_predicate status, :success?, assessed
      assert_includes assessed, "source=Notarized Developer ID"
    end
  end

  # Builds +source+ signed with +identity+ and notarized with the keychain
  # profile +profile+ into DIR/dist, and returns the paths fledge build
  # printed.
  def notarized_build(dir, source, identity, profile: "fledge-test")
    out, err, status = fledge("build", "--sign", identity, "--notarize", profile, "-o", File.join(dir, "dist"), source)
    assert_predicate status, :success?, err
    out.lines.map { |line| File.expand_path(line.chomp, Dir.pwd) }
  end

  # What codesign says of the signature of +path+, and its entitlements.
  def signature(path)
    out, status = Open3.capture2e("codesign", "--display", "--verbose=2", "--entitlements", "-", path)
    assert_predicate status, :success?, out
    out
  end

  # test/fixtures/windowed_app's installers, built beside its archive
  # from this computer's default runtime, as its copy that doesn't opt in
  # (WindowedApps.default): on macOS a disk image that hdiutil verifies
  # and attaches, whose bundle codesign verifies, strictly and deeply,
  # inside it, and runs from it; on Linux a .deb, which dpkg-deb reads
  # back; on Windows a setup program, which installed.yml's delivery
  # installs (.github/scripts/deliver-installer.ps1), compiled by the
  # Windows runtime's NSIS with bzip2's compression module, and an
  # MSIX package.
  def test_the_windowed_apps_installer_holds_the_app_and_runs_it
    no_installer = @platform.os == "linux" && !Fledge::Deb::ARCHITECTURES.key?(@platform.name)
    skip "a default app's only Linux installer is a .deb, which needs a glibc platform with a Debian architecture" if no_installer

    Dir.mktmpdir { |dir| check_installers(dir, default_windowed_printed, opt_in: false) }
  end

  # What an opt-in runtime makes differently, where fledge build writes
  # the installers that the fixture lists: on Linux an
  # AppImage, that runs, extracting itself where there is no FUSE, and
  # that --appimage-extract unpacks into an AppDir, which only an opt-in
  # runtime's AppImage runtime heads; on Windows a setup program that the
  # opt-in runtime's NSIS compiles with LZMA's compression module. On
  # Linux the build needs mksquashfs and dpkg-deb.
  def test_the_windowed_apps_installer_on_the_opt_in_runtime_holds_the_app_and_runs_it
    skip "macOS's disk image is written the same way on either runtime" if @platform.os == "darwin"
    need_runtime(opt_in: true)

    Dir.mktmpdir { |dir| check_installers(dir, build_printed(dir, WINDOWED_APP), opt_in: true) }
  end

  # The installers +printed+ lists for test/fixtures/windowed_app, the
  # archive first, then each installer in the order the project lists
  # them, which on Linux puts an opt-in build's AppImage before its .deb.
  def check_installers(dir, printed, opt_in:)
    case @platform.os
    when "darwin"
      check_disk_image(dir, printed.fetch(1))
    when "linux"
      check_app_image(dir, printed.fetch(1)) if opt_in
      assert_deb(printed.fetch(opt_in ? 2 : 1)) if Fledge::Deb::ARCHITECTURES.key?(@platform.name)
    else
      assert_equal "Hello Window-#{@platform}-setup.exe", File.basename(printed.fetch(1))
      assert_equal "MZ", File.binread(printed.fetch(1), 2)
      assert_msix(printed.fetch(2), dir)
    end
  end

  # What the windowed app's report says of the program that wrote it.
  def windowed_report_facts
    { "ruby" => runtime_ruby_constant, "platform" => expected_platform, "program" => "main.rb", "folder" => "app", "arguments" => 2 }
  end

  def check_disk_image(dir, installer)
    assert_equal "Hello Window-arm64-darwin.dmg", File.basename(installer)
    verified, status = Open3.capture2e("hdiutil", "verify", installer)
    assert_predicate status, :success?, verified
    DiskImages.mounted(installer) do |mount|
      bundle = File.join(mount, "Hello Window.app")
      signed, status = Open3.capture2e("codesign", "--verify", "--strict", "--deep", "--verbose=2", bundle)
      assert_predicate status, :success?, signed
      assert_equal "/Applications", File.readlink(File.join(mount, "Applications"))
      report = File.join(dir, "report.json")
      _, err, status = run_app({ "HOME" => dir }, File.join(bundle, "Contents", "MacOS", "Hello Window"), report, "3")
      assert_equal ["", 3], [err, status.exitstatus]
      assert_equal windowed_report_facts, JSON.parse(File.read(report)).slice(*windowed_report_facts.keys)
    end
  end

  def check_app_image(dir, installer)
    assert_equal "Hello Window-#{@platform}.AppImage", File.basename(installer)
    report = File.join(dir, "report.json")
    _, err, status = run_app({ "HOME" => dir, "APPIMAGE_EXTRACT_AND_RUN" => "1", "TMPDIR" => dir }, installer, report, "3")
    assert_equal ["", 3], [err, status.exitstatus]
    extracted, status = Open3.capture2e(installer, "--appimage-extract", chdir: dir)
    assert_predicate status, :success?, extracted
    root = File.join(dir, "squashfs-root")
    assert_equal "Hello Window", File.readlink(File.join(root, "AppRun"))
    assert_path_exists File.join(root, "com.setdef.fledge.HelloWindow.desktop")
    assert_equal "com.setdef.fledge.HelloWindow.png", File.readlink(File.join(root, ".DirIcon"))
    assert_equal windowed_report_facts, JSON.parse(File.read(report)).slice(*windowed_report_facts.keys)
  end

  # The MSIX package at +path+ (Fledge::Msix), read back with Windows' own
  # tar, which reads a zip:
  # test/fixtures/windowed_app's identity, its logos, its program, and a
  # fledge.cfg with no identifier.
  def assert_msix(path, dir)
    msix = File.expand_path(path, Dir.pwd)
    assert_equal "Hello Window-#{@platform}.msix", File.basename(msix)
    into = File.join(dir, "msix")
    FileUtils.mkdir_p(into)
    listed, status = Open3.capture2e(Fledge::Archive.tar, "-tf", msix)
    assert_predicate status, :success?, listed
    entries = listed.lines.map(&:chomp)
    %w[AppxManifest.xml AppxBlockMap.xml Assets/StoreLogo.png Assets/Square44x44Logo.png Assets/Square150x150Logo.png].each do |entry|
      assert_includes entries, entry
    end
    assert entries.any? { |entry| entry.match?(/\AHello(?:%20| )Window\.exe\z/) }, "the package holds the program"
    extracted, status = Open3.capture2e(Fledge::Archive.tar, "-xf", msix, "-C", into, "AppxManifest.xml", "fledge.cfg")
    assert_predicate status, :success?, extracted
    manifest = File.read(File.join(into, "AppxManifest.xml"))
    architecture = Fledge::Msix::ARCHITECTURES.fetch(@platform.name)
    assert_includes manifest, %(<Identity Name="com.setdef.fledge.HelloWindow" Publisher="CN=Fledge Test Signing, #{Fledge::Msix::UNSIGNED_OID}" Version="1.2.3.0" ProcessorArchitecture="#{architecture}" />)
    refute_includes File.read(File.join(into, "fledge.cfg")), "identifier"
  end

  # The .deb at +path+, which dpkg-deb reads back as test/fixtures/windowed_app's
  # package for this platform.
  def assert_deb(path)
    deb = File.expand_path(path, Dir.pwd)
    assert_equal "Hello Window-#{@platform}.deb", File.basename(deb)
    fields, status = Open3.capture2e("dpkg-deb", "--showformat", "${Package} ${Version} ${Architecture}", "--show", deb)
    assert_predicate status, :success?, fields
    assert_equal "com.setdef.fledge.hellowindow 1.2.3 #{Fledge::Deb::ARCHITECTURES.fetch(@platform.name)}", fields
  end

  # Builds the app in +source+ through the fledge executable, as a person
  # would, and unpacks its archive into +place+, by default under a path
  # with spaces and characters outside ASCII. Returns the launcher's path.
  # +name+ is the app's name, when the caller knows it; reading it from
  # the project would load a copy of my_cool_app's gemspec, and so its
  # version constant, again.
  def build_and_unpack(dir, source, name: Fledge::App.at(source).name, place: unpacked_in(dir), env: {})
    unpack_app(build_printed(dir, source, env:).first, name, place)
  end

  # Where an app is unpacked in +dir+: under a path with spaces and
  # characters outside ASCII.
  def unpacked_in(dir) = File.join(dir, "My Apps", "Ünïcödé 日本")

  # Unpacks the archive of the app +name+ into +place+, and returns its
  # launcher's path.
  def unpack_app(archive, name, place)
    FileUtils.mkdir_p(place)
    unpack(archive, place)
    File.join(place, "#{name}-#{@platform}", @platform.executable(name))
  end

  # The paths fledge build printed for +source+, the archive and any
  # installer. A project of this checkout, which no test changes, is
  # built once a run (#shared_build); a project a test wrote in its own
  # folder is built into DIR/dist each time, since the test may change it.
  def build_printed(dir, source, env: {})
    checkout = File.expand_path("../..", __dir__)
    relative = File.expand_path(source).delete_prefix("#{checkout}/")
    return build_into(File.join(dir, "dist"), carried(dir, source), env:) if relative == File.expand_path(source)

    shared_build(relative) { |work| carried(work, source) }
  end

  # The project to build for the one at +source+ on the runtime the tests
  # build on, locked in +dir+ to the gems it carries (CarriedGems).
  def carried(dir, source)
    runtime = File.join(@runtimes, Fledge::Runtimes.file_name(@platform))
    CarriedGems.fixture(File.expand_path(source), runtime:, into: File.join(dir, "carried"))
  end

  # The paths fledge build printed for the project whose path the block
  # returns, given a folder of its own to write it in, built the first
  # time any test of the run asks for +key+ (SharedBuilds), and every
  # later test, in any process, gets those paths: a build packs the whole
  # runtime, a gzip of some hundreds of megabytes, which is most of its
  # time.
  def shared_build(key)
    SharedBuilds.current.fetch(key) { |work| build_into(File.join(work, "dist"), yield(work)) }
  end

  # The paths fledge build printed for test/fixtures/windowed_app's copy
  # that doesn't opt in (WindowedApps.default), which builds on the
  # default runtime, shared as #shared_build shares a build.
  def default_windowed_printed
    shared_build("windowed_app on the default runtime") { |work| WindowedApps.default(File.join(work, "project")) }
  end

  def build_into(out_dir, source, env: {})
    out, err, status = fledge("build", "-o", out_dir, source, env:)
    assert_predicate status, :success?, "#{err}\nA build here takes its gems only from its fixture's vendor/cache"
    out.lines.map { |line| File.expand_path(line.chomp, Dir.pwd) }
  end

  # Runs the fledge executable of this checkout with the arguments given,
  # as a person would, with this computer's runtime and OFFLINE, and
  # returns what it wrote on standard output and standard error, and its
  # status.
  def fledge(*, env: {})
    Open3.capture3({ "FLEDGE_RUNTIME_DIR" => @runtimes, **OFFLINE, **env }, RbConfig.ruby, "-I", LIB, EXE, *)
  end

  # Windows' own Expand-Archive for a .zip, as a person on Windows has
  # it, so a reader other than the bsdtar that wrote the .zip proves it
  # opens; and the system's tar for a .tar.gz. Expand-Archive in
  # Windows PowerShell 5.1 (Microsoft.PowerShell.Archive 1.0.1.0)
  # draws a progress bar for each of a runtime's 3,077 files, which
  # takes most of its time though no one sees it: 51 seconds an app
  # with the bar and 15 without it on a Windows computer (2026-11-20),
  # and on CI's x64 runner, where fledge build takes about 9 seconds,
  # about 52 to build and unpack one app.
  # Silencing the bar changes only what is drawn, not how the files are
  # read or written.
  def unpack(archive, place)
    command = if @platform.windows?
      [
        "powershell",
        "-NoProfile",
        "-NonInteractive",
        "-Command",
        "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'; " \
          "Expand-Archive -LiteralPath $env:ARCHIVE -DestinationPath $env:PLACE",
]
    else
      ["tar", "-xzf", archive, "-C", place]
    end
    out, status = Open3.capture2e({ "ARCHIVE" => archive, "PLACE" => place }, *command)
    assert_predicate status, :success?, out
  end

  # A Gemfile of the person's own that fails when Bundler reads it, in
  # +home+, which a .bundle/config there names too, as the person's own
  # Bundler settings. Returns its path.
  def person_gemfile(home)
    gemfile = File.join(home, "person", "Gemfile")
    FileUtils.mkdir_p([File.dirname(gemfile), File.join(home, ".bundle")])
    File.write(gemfile, "raise \"the person's own Gemfile reached the app\"\n")
    File.write(File.join(home, ".bundle", "config"), "---\nBUNDLE_GEMFILE: \"#{gemfile}\"\n")
    gemfile
  end

  # What test/fixtures/cli_tool does in MODE, built and as ruby main.rb,
  # each as [standard output, standard error with the program's path
  # leveled, exit status, log]. With +first_lines+, the reader takes
  # that many lines of output and closes the pipe; with +signal+, once the
  # program has recorded that it is ready, the reader sends it.
  def both_ways(mode, argument = nil, stdin: "", first_lines: nil, signal: nil)
    [[cli_tool], [RbConfig.ruby, File.join(CLI_TOOL, "main.rb")]].map do |command|
      tool_report(command, [mode, argument].compact, stdin:, first_lines:, signal:)
    end
  end

  def cli_tool = built(CLI_TOOL)

  # Sends +signal+ to +pid+ once +log+ says the program is ready for it, or
  # after half a minute, when the comparison of the runs then fails.
  def send_when_ready(signal, pid, log)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
    sleep 0.05 until (File.exist?(log) && File.read(log).include?("ready\n")) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    Process.kill(signal, pid)
  end

  # The status a process ended with, or the signal that ended it, as Ruby
  # ends itself by SIGPIPE when an error from a closed pipe goes unrescued.
  def ended_as(status) = status.exitstatus || "signal #{status.termsig}"

  def tool_report(command, arguments, stdin:, first_lines:, signal:)
    Dir.mktmpdir do |dir|
      log = File.join(dir, "log")
      env = plain_environment({ "HOME" => dir })
      Open3.popen3(env, [command.first, command.first], *command.drop(1), arguments.first, log, *arguments.drop(1),
        unsetenv_others: true, chdir: dir) do |input, output, error, waiter|
        feeding = Thread.new { input.write(stdin) && input.close }
        send_when_ready(signal, waiter.pid, log) if signal
        out = first_lines ? output.each_line.first(first_lines).join.tap { output.close } : output.read
        feeding.join
        [out, error.read.sub(/\A.*?main\.rb/, "main.rb"), ended_as(waiter.value), File.read(log)]
      end
    end
  end

  # What test/fixtures/cli_tool does in MODE on a terminal, built and as
  # ruby main.rb, each as [what the terminal showed, log]: once the
  # terminal shows +ready+, the keys are typed. On Windows the terminal is
  # a pseudoconsole (.github/scripts/deliver-console.ps1), whose text is
  # compared without the control sequences that set its modes and title, which
  # hold the program's path.
  def both_in_a_terminal(mode, ready:, keys:)
    [[cli_tool], [RbConfig.ruby, File.join(CLI_TOOL, "main.rb")]].map do |command|
      if @platform.windows?
        console_report(command, mode, ready:, keys:)
      else
        terminal_report(command, mode, ready:, keys:)
      end
    end
  end

  # As #terminal_report, on Windows: PowerShell runs
  # .github/scripts/deliver-console.ps1, which types the keys into the
  # pseudoconsole and writes what it showed, and its environment holds
  # nothing of this Ruby's.
  def console_report(command, mode, ready:, keys:)
    Dir.mktmpdir do |dir|
      log = File.join(dir, "log")
      shown = File.join(dir, "shown")
      env = windows_script_environment(dir).merge(
        "COMMAND" => JSON.generate([*command, mode, log]), "READY" => ready.source, "KEYS" => keys, "SHOWN" => shown,
      )
      out, status = Open3.capture2e(env, *powershell("& $env:SCRIPT -Terminal (ConvertFrom-Json $env:COMMAND) -Ready $env:READY -Keys $env:KEYS -Shown $env:SHOWN"))
      assert_predicate status, :success?, out
      [File.binread(shown).force_encoding(Encoding::UTF_8), File.read(log)]
    end
  end

  # What +terminal+ shows, read until it matches +pattern+, for half a
  # minute at most.
  def shown_until(terminal, pattern)
    text = +""
    Timeout.timeout(30) { text << terminal.readpartial(4096) until text.match?(pattern) }
    text
  end

  # Appends to +text+ all that +terminal+ shows until its program ends,
  # which a terminal reports as an error on Linux and macOS.
  def drain(terminal, text)
    loop { text << terminal.readpartial(4096) }
  rescue Errno::EIO, EOFError
    text
  end

  # Ends +pid+ if it is still running, as a test that gave up on it must.
  def stop(pid)
    Process.kill("KILL", pid)
  rescue Errno::ESRCH
    nil
  end

  # PTY is in no Ruby for Windows, so it loads here, where only the other
  # systems get this far (#console_report is Windows').
  def terminal_report(command, mode, ready:, keys:)
    require "pty"
    Dir.mktmpdir do |dir|
      log = File.join(dir, "log")
      locale = (@platform.os == "darwin") ? "en_US.UTF-8" : "C.UTF-8"
      env = ENV.keys.grep(/\A(?:RUBY|GEM_|GEMRC|BUNDLE_|BUNDLER_)/).to_h { |name| [name, nil] }
        .merge("HOME" => dir, "TERM" => "xterm", "LC_ALL" => locale, "PATH" => "/usr/bin:/bin")
      shown = +""
      PTY.spawn(env, [command.first, command.first], *command.drop(1), mode, log) do |terminal, keyboard, pid|
        terminal.winsize = [24, 80]
        shown << shown_until(terminal, ready)
        keyboard.write(keys)
        Timeout.timeout(30) { drain(terminal, shown) }
      ensure
        stop(pid)
      end
      [shown, File.read(log)]
    end
  end

  # Runs the app, never through a shell, with nothing in its environment
  # but +env+. Windows' network and cryptography libraries need
  # SystemRoot, so on Windows that stays, with a PATH of System32.
  def run_app(env, app, *argv, chdir: Dir.tmpdir, stdin: "")
    Open3.capture3(plain_environment(env), [app, app], *argv, unsetenv_others: true, chdir:, stdin_data: stdin)
  end

  # +env+ as the only environment a program has, with what Windows' own
  # libraries need added there, and elsewhere a UTF-8 locale, as a
  # person's terminal has, unless +env+ names a locale variable: in the C
  # locale, Bundler itself cannot set up a bundle for a Ruby in a folder
  # named outside ASCII, and the apps here are unpacked in one. A locale
  # variable given as nil leaves the program with no locale.
  def plain_environment(env)
    unless @platform.windows?
      named = env.keys.any? { |name| name == "LANG" || name.start_with?("LC_") }
      return (named ? env : { "LANG" => utf8_locale }.merge(env)).compact
    end

    system_root = ENV.fetch("SystemRoot", "C:\\Windows")
    { "SystemRoot" => system_root, "PATH" => File.join(system_root, "System32") }.merge(env)
  end

  # A UTF-8 locale this computer has: macOS has en_US.UTF-8, and glibc
  # has C.UTF-8 built in.
  def utf8_locale = (@platform.os == "darwin") ? "en_US.UTF-8" : "C.UTF-8"

  # What fledge build wrote on standard error about its own build. Left
  # out: the line saying that the runtime it took, this checkout's own,
  # is unchecked, and a line saying that it waits for another process,
  # since the builds of a run share CACHE, where one that joins a runtime
  # holds it against the rest.
  def of_the_build(err)
    err.lines.grep_v(/ is used unchecked, since FLEDGE_RUNTIME_DIR_UNCHECKED is set$/).grep_v(/\Awaiting for another /).join
  end
end
