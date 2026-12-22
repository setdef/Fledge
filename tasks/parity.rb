# frozen_string_literal: true

require "bundler"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "stringio"
require "yaml"
require_relative "runtime_builder"
require_relative "carried_gems"
require_relative "../lib/fledge/cli"
require_relative "parity/difference"
require_relative "parity/justification"
require_relative "parity/reports"
require_relative "parity/mobile"
require_relative "parity/windowed"

# The parity check: an app's Ruby code must see the
# same Ruby under Fledge as it does run as its developer runs it.
#
# It builds the probe app in test/fixtures/parity with fledge build, from
# this computer's runtime, runs it, then runs the same main.rb with the
# very Ruby the runtime was made from (its own bin/ruby, unpacked from
# the runtime's archive, without Fledge's RubyGems defaults), as
# ruby main.rb from the app's folder. Then it does the same for a
# gem-shaped app: test/fixtures/my_cool_app with the probe as its
# exe/my_cool_app, built with its locked gems, against bundle exec ruby
# exe/my_cool_app on the same Ruby, with the bundle installed there as
# its developer would install it (bundle install, into GEM_HOME); and
# again for test/fixtures/bundled_with, whose Gemfile.lock names a
# Bundler no runtime's Ruby ships, which bundle exec runs; and again for
# test/fixtures/time_zones, whose report holds what Time and a gem's zone
# data answer in named zones, against bundle exec ruby main.rb. Each
# pair gets the same arguments and the same environment: the caller's,
# without the caller's own Ruby settings, plus a GEM_HOME, a RUBYOPT, and
# two markers that stand for a person's. It normalizes paths (the app's
# folder, its project's root, each Ruby's prefix, the home folder, the
# work folder), and compares every fact.
#
# Every difference is either listed in JUSTIFIED, with the reason it is
# right, or fails the check. On Windows it runs the script check again
# under code page 437, as a console in the United States starts. On
# macOS and Linux it runs it again with no locale at all, as a desktop
# starts an app, and under LC_ALL=C and LC_CTYPE=C, which a person sets
# on purpose. Then it builds the probe as a windowed app and
# starts it, and ruby main.rb, as each desktop starts an app: through
# Launch Services on macOS, ShellExecuteEx on Windows, and GLib's gio
# launch of a desktop entry on Linux (Parity::Windowed).
#
# Run it as rake parity, after rake runtime or with FLEDGE_RUNTIME_DIR set.
# On any platform (every one has an opt-in runtime, ADR 111), rake
# "parity[PLATFORM,optin]" runs every check again on apps built on that
# runtime: each app's project says accept-additional-license-obligations { opt-in-components },
# and the reference is the Ruby the opt-in runtime came from, which is
# Outfit's opt-in ruby. A platform's opt-in runtime has its own Ruby, so a
# difference on one runtime says nothing of the other.
class Parity
  ROOT = File.expand_path("..", __dir__)
  PROBE = File.join(ROOT, "test", "fixtures", "parity")
  # The gem-shaped app whose exe/my_cool_app the probe stands in for.
  GEM_APP = File.join(ROOT, "test", "fixtures", "my_cool_app")
  # The app whose Gemfile.lock names another Bundler than the runtime's,
  # whose exe/bundled_with the probe stands in for.
  BUNDLED_WITH_APP = File.join(ROOT, "test", "fixtures", "bundled_with")
  # The app that reports what Time and a gem's zone data answer in named
  # zones, whose Ruby the check compares as it compares the probe's.
  TIME_ZONES = File.join(ROOT, "test", "fixtures", "time_zones")
  ARGUMENTS = ["one", "two words", "ünïcödé"].freeze

  # Where bundle install puts a gem's files for the person, and where
  # fledge build puts them in the app.
  PERSON_GEMS = %r{<work>/person-gems}
  APP_GEMS = %r{<prefix>/lib/ruby/gems/#{ABI}}o

  # The variables Bundler sets for the bundle it set up, whose values
  # name where the gems are.
  BUNDLE_LOCATIONS = /\A"(?<name>GEM_HOME|PATH)"=/

  # PATH, as Windows itself spells it.
  SPELLED_LOCATIONS = /\A"(?<name>Path)"=/

  # The variables bundle exec sets that name where its Bundler is, when
  # that is a gem bundle install installed for the person, or fledge
  # build for the app: its bundle program, its bundler/setup, and its lib
  # folder (Bundler::SharedHelpers#set_bundle_variables, #set_rubyopt, and
  # #set_rubylib, at Bundler 4.0.20).
  BUNDLER_VARIABLES = /\A"(?<name>BUNDLE_BIN_PATH|BUNDLER_SETUP|RUBYLIB|RUBYOPT)"="(?<before>[^"]*)/

  # What the gem commands' children say, as the runtime's ruby.exe
  # answers, or as a child does that ended with Windows' Ctrl-C exit,
  # before or after it printed its answer, with the question cmd.exe adds
  # when it runs the command's batch file; and how the "ruby" child
  # ended. Only the commands whose answer holds the child's exit are
  # here: system's holds false for any failure, and a child Ruby's holds
  # no exit.
  WINDOWED_LOST_CHILD = [
    %r{\A"(?:backquotes|Open3|ruby -S|Gem\.bin_path)"=\["<prefix>/bin/ruby\.exe \d+(?:\.\d+)+",true\]\z},
    %r{\A"(?:backquotes|Open3|ruby -S|Gem\.bin_path)"=\["(?:<prefix>/bin/ruby\.exe \d+(?:\.\d+)+)?(?:Terminate batch job \(Y/N\)\? (?:\\n)?)?",null\]\z},
    /\A"ruby"=\["",null\]\z/,
    %r{\A"ruby"=\["<prefix>/bin/ruby\.exe",true\]\z},
    /\A"ruby's status"=\{"to_i":0,"exitstatus":0,"termsig":null,"inspect":"#<Process::Status: exit 0>"\}\z/,
    /\A"ruby's status"=\{"to_i":80386,"exitstatus":null,"termsig":2,"inspect":"#<Process::Status: SIGINT \(signal 2\)>"\}\z/,
  ].freeze

  # Each element of the Windows fact that compares what a child Ruby
  # answers with what its parent finds.
  WINDOWED_CHILD_COMPARISON = /\A"child's (?:code page|narrow DLL load) is its parent's"=(?:true|false)\z/

  JUSTIFIED = [
    *%w[$0 __FILE__ $PROGRAM_NAME].map do |fact|
      Justification.new(fact:, reference: [/\A"main\.rb"\z/], app: [%r{\A"<app>/main\.rb"\z}], checks: %i[script],
        reason: "ruby main.rb names the script as typed. The launcher runs it by its absolute path, as " \
          "ruby /path/to/app/main.rb would, since a person may start the app from any folder.")
    end,
    *%w[$0 __FILE__ $PROGRAM_NAME].map do |fact|
      Justification.new(fact:, reference: [%r{\A"exe/(?:my_cool_app|bundled_with)"\z}], app: [%r{\A"<app>/(?:my_cool_app|bundled_with)"\z}],
        checks: %i[bundle],
        reason: "bundle exec ruby exe/my_cool_app names the program as typed. The launcher runs it by its absolute " \
          "path, since a person may start the app from any folder.")
    end,
    Justification.new(fact: "$LOAD_PATH", reference: [%r{\A"#{PERSON_GEMS}/(?<gem>(?:gems|extensions)/.*)\z}],
      app: [%r{\A"#{APP_GEMS}/(?<gem>(?:gems|extensions)/.*)\z}], checks: %i[bundle],
      reason: "bundle install put the gems in the person's GEM_HOME; fledge build put the same gems in the runtime's gem " \
        "folder, beside Ruby's own. " \
        "Bundler sets up the same gems, in the same order, from each, and a gem compiled as it installs, as ledger " \
        "is on a Ruby its prebuilt gems do not support, adds its extensions folder from each."),
    Justification.new(fact: "$LOADED_FEATURES", reference: [%r{\A"#{PERSON_GEMS}/gems/(?<file>bundler-(?!.*/bundler/feature_flag\.rb"\z).*)\z}],
      app: [%r{\A"#{APP_GEMS}/gems/(?<file>bundler-.*)\z}],
      checks: %i[bundle],
      reason: "bundle exec runs the Bundler the lockfile names, which bundle install put in the person's GEM_HOME; " \
        "fledge build put the same Bundler in the runtime's gem folder, and the app runs it. The same files " \
        "load, in the same order, from each."),
    *["ENV", "child ENV"].map do |fact|
      Justification.new(fact:, reference: [%r{#{BUNDLER_VARIABLES}#{PERSON_GEMS}/gems/(?<after>bundler-.*)\z}],
        app: [%r{#{BUNDLER_VARIABLES}#{APP_GEMS}/gems/(?<after>bundler-.*)\z}], checks: %i[bundle],
        reason: "bundle exec names the Bundler it runs in BUNDLE_BIN_PATH, BUNDLER_SETUP, RUBYLIB, and RUBYOPT: the " \
          "lockfile's, in the person's GEM_HOME on their computer and in the runtime's gem folder in the app. " \
          "The rest of each value is the same in both.")
    end,
    *["ENV", "child ENV"].map do |fact|
      Justification.new(fact:, reference: [BUNDLE_LOCATIONS], app: [BUNDLE_LOCATIONS], checks: %i[bundle],
        reason: "Bundler points GEM_HOME and PATH at the bundle's gems, as bundle exec does: the person's GEM_HOME on " \
          "their computer, the runtime's gem folder in the app. Everything else Bundler sets, it sets over the " \
          "person's own values in both, and records theirs as BUNDLER_ORIG_*.")
    end,
    *["ENV", "child ENV", "Bundler.original_env", "Bundler.unbundled_env", "original child ENV", "unbundled child ENV"].map do |fact|
      Justification.new(fact:, reference: [SPELLED_LOCATIONS], app: [SPELLED_LOCATIONS], platforms: %w[x64-mingw-ucrt aarch64-mingw-ucrt],
        checks: %i[spelled],
        reason: "As for GEM_HOME and PATH: Bundler puts the bundle's gems first in PATH, which Windows spells Path, the " \
          "person's GEM_HOME on their computer and the runtime's gem folder in the app. Bundler's EnvironmentPreserver " \
          "looks PATH up by its own spelling, so under bundle exec, as in the app, Bundler.original_env keeps that Path " \
          "rather than the person's.")
    end,
    *["ENV", "child ENV"].map do |fact|
      Justification.new(fact:, reference: [/\A"bundle_gemfile"=(?<gemfile>.*)\z/], app: [/\A"BUNDLE_GEMFILE"=(?<gemfile>.*)\z/],
        platforms: %w[x64-mingw-ucrt aarch64-mingw-ucrt], checks: %i[spelled],
        reason: "The same Gemfile, spelled as Bundler spells it. bundle exec keeps the person's spelling, bundle_gemfile, " \
          "since Ruby's ENV writes keep a variable's name. But Bundler's settings read ENV by Bundler's spelling alone " \
          "(bundler/settings.rb, Settings#initialize), and Bundler.setup takes the Gemfile from them (bundler.rb, " \
          "configure_custom_gemfile), so with the person's spelling a Ruby the app starts with bundler/setup sets up " \
          "the Gemfile the person's own .bundle/config names.")
    end,
    *["Bundler.original_env", "Bundler.unbundled_env", "original child ENV", "unbundled child ENV"].map do |fact|
      Justification.new(fact:, reference: [/\A"bundle_gemfile"=/], platforms: %w[x64-mingw-ucrt aarch64-mingw-ucrt],
        checks: %i[spelled],
        reason: "bundle exec's Bundler.original_env takes bundle_gemfile, and the Gemfile ENV names, from ENV under the " \
          "person's spelling (bundler/environment_preserver.rb, restore), and Bundler.unbundled_env keeps it, since it " \
          "removes BUNDLE_ variables by Bundler's spelling. The app's ENV spells it BUNDLE_GEMFILE, as the difference in " \
          "ENV says why, and a restart inherits only ENV, so the app's Bundler.original_env holds no bundle_gemfile, " \
          "before a restart or after it.")
    end,
    Justification.new(fact: "$VERBOSE", reference: [/\Anull\z/], app: [/\Afalse\z/],
      reason: "The person's RUBYOPT (-W0 here) is hidden from the app's boot, " \
        "so it cannot change how the app runs; it still reaches the app's ENV and every program the app starts."),
    Justification.new(fact: "$LOADED_FEATURES", reference: [%r{\A"(?:<prefix>/lib/ruby/#{ABI}|#{PERSON_GEMS}/gems/bundler-[^/"]+/lib)/bundler/feature_flag\.rb"\z}o],
      checks: %i[bundle],
      reason: "With no setting that says where the bundle's gems are, Bundler asks its feature flags whether to use " \
        "Ruby's own gem folder; the app's settings say so (path.system, as Warbler's does), so it never asks."),
    Justification.new(fact: "Gem.path", reference: [%r{\A"<work>/person-gems"\z}, /\A"<user-gems>"\z/],
      reason: "The app's gems are the runtime's alone: the person's GEM_HOME, GEM_PATH, and " \
        "Gem.user_dir never shadow them, wherever RubyGems puts that (under the home folder, or under " \
        "XDG_DATA_HOME, rubygems/defaults.rb's Gem.user_dir and Gem.data_home). Their ENV still reaches the app and its child processes."),
    Justification.new(fact: "Gem.dir", reference: [%r{\A"<work>/person-gems"\z}], app: [%r{\A"<prefix>/lib/ruby/gems/#{ABI}"\z}o],
      reason: "As for Gem.path: RubyGems installs into the runtime's gem folder, never the person's GEM_HOME."),
    Justification.new(fact: "$LOADED_FEATURES", app: [%r{\A"<prefix>/lib/ruby/#{ABI}/rubygems/defaults/operating_system\.rb"\z}o],
      platforms: ["arm64-darwin", "x86_64-linux", "aarch64-linux", "x86_64-linux-musl", "aarch64-linux-musl", "x64-mingw-ucrt", "aarch64-mingw-ucrt", *MOBILE],
      reason: "Fledge's RubyGems defaults keep RubyGems to the runtime's gems; " \
        "the Ruby a runtime is built from ships no such file."),
    Justification.new(fact: "gem commands", platforms: %w[x64-mingw-ucrt], checks: %i[windowed],
      reference: WINDOWED_LOST_CHILD, app: WINDOWED_LOST_CHILD,
      reason: "Quarantined (issue 342): in the windowed check, a console program either side starts can end with " \
        "Windows' Ctrl-C exit (STATUS_CONTROL_C_EXIT, which Ruby reports as SIGINT), most often before it prints " \
        "anything, on the reference side or the app's. On one x64 Windows 11 computer, 24 of 120 starts lost a child " \
        "of the gem commands so, through backquotes, Open3, and Gem.bin_path, as often under RubyInstaller's Ruby " \
        "as under Outfit's as the Ruby that ran the check. Only that end, against the child's usual answer, is " \
        "allowed; the script check holds the same commands to ruby main.rb's answers from a console."),
    Justification.new(fact: "Windows", platforms: %w[x64-mingw-ucrt], checks: %i[windowed],
      reference: [WINDOWED_CHILD_COMPARISON], app: [WINDOWED_CHILD_COMPARISON],
      reason: "Quarantined (issue 342), as for the gem commands: the child Ruby whose answer each of these compares " \
        "with its parent's is a console program the windowed program starts, and one lost to Windows' Ctrl-C exit " \
        "prints nothing, which reads as false. The script check holds both to ruby main.rb's from a console."),
    *MOBILE_JUSTIFIED,
  ].freeze

  # What fledge.kdl says to build an app on its platform's opt-in runtime
  # (ADR 111), where the platform has one.
  OPT_IN = "accept-additional-license-obligations { opt-in-components }"

  attr_reader :platform

  def initialize(platform: Fledge::Platform.local, work: File.join(ROOT, "tmp", "parity"),
    runtimes: ENV.fetch("FLEDGE_RUNTIME_DIR", File.join(ROOT, "tmp", "runtime")), out: $stdout, opt_in: false,
    builder: RuntimeBuilder.new(platform:, opt_in:)
  )
    @platform = platform
    @opt_in = opt_in
    @work = File.expand_path(work)
    @runtimes = runtimes
    @out = out
    @builder = builder
  end

  # Runs the check and returns true when every difference is justified.
  def call
    FileUtils.rm_rf(@work)
    FileUtils.mkdir_p(@work)
    @launcher = build_app(project_for(PROBE))
    @ruby = unpack_reference
    @reference_app = File.join(@work, "reference-app")
    FileUtils.cp_r(PROBE, @reference_app)
    results = [check("", nil)]
    results << check(" under code page 437", "437") if platform.windows?
    unless platform.windows?
      results << check(" with no locale", nil, locale: {})
      results << check(" under LC_ALL=C", nil, locale: { "LC_ALL" => "C" })
      results << check(" under LC_CTYPE=C", nil, locale: { "LC_CTYPE" => "C" })
    end
    results << check_windowed
    results << check_bundle
    results << check_bundle(BUNDLED_WITH_APP, "bundled_with", "BundledWith", " of an app whose lockfile names another Bundler")
    results << check_time_zones
    results.all?
  end

  # The gem-shaped check: the probe as the program exe/PROGRAM of
  # +source+ (test/fixtures/my_cool_app's exe/my_cool_app, unless given), built
  # with its locked gems as the app +name+, against bundle exec ruby
  # exe/PROGRAM, with the bundle installed into the person's GEM_HOME by
  # bundle install, which installs the Bundler the lockfile names, as it
  # does for a developer.
  private def check_bundle(source = GEM_APP, program = "my_cool_app", name = "MyCoolApp", label = " of a gem-shaped app with bundle exec")
    env = environment
    project = relocked(Parity.gem_probe(File.join(@work, "#{program}-app"), source:, program:))
    reference = relocked(Parity.gem_probe(File.join(@work, "reference-#{program}-app"), source:, program:))
    # The developer's bundle install here takes every group. Without a
    # settings file, bundle exec defines no Psych, and neither does the
    # launcher, which hands Bundler the app's settings in the environment.
    FileUtils.rm_rf(File.join(reference, ".bundle"))
    opt_in(project)
    bundle = install_bundle(env, reference)
    launcher = build_app(File.join(project, "exe", program), name)
    expected = run([@ruby, bundle, "exec", @ruby, "exe/#{program}", *ARGUMENTS], reference, developer(env))
    actual = run([launcher, *ARGUMENTS], File.join(File.dirname(launcher), "app"), env)
    differences = Reports.compare(Reports.normalize(expected, work: @work), Reports.normalize(actual, work: @work),
      platform: platform.name, check: :bundle)
    report(label, env, differences)
    return differences.all?(&:justified?) unless platform.windows? && program == "my_cool_app"

    [differences.all?(&:justified?), check_spelled_otherwise(env, [@ruby, bundle, "exec", @ruby, "exe/#{program}"], reference, launcher)].all?
  end

  # +project+, a copy of a fixture, locked to the gems the runtime
  # carries (CarriedGems).
  private def relocked(project) = CarriedGems.relock(project, runtime: carried_runtime)

  # The runtime the check builds its apps on.
  private def carried_runtime = File.join(@runtimes, Fledge::Runtimes.file_name(platform, opt_in: @opt_in))

  # Runs bundle install in +reference+ as a developer does, into the
  # person's GEM_HOME, with the lockfile frozen and the Bundler the
  # lockfile names, and returns the bundle program.
  private def install_bundle(env, reference)
    bundle = File.join(File.dirname(@ruby), "bundle")
    install_bundler(env, reference)
    system(developer(env).merge("BUNDLE_FROZEN" => "true"), @ruby, bundle, "install", "--quiet", chdir: reference, unsetenv_others: true, exception: true)
    bundle
  end

  # The time zone check: TIME_ZONES built with its locked gem, against
  # bundle exec ruby main.rb with the gem installed into the person's
  # GEM_HOME. The report holds facts and no path, so nothing is
  # normalized.
  private def check_time_zones
    env = environment
    reference = File.join(@work, "reference-time-zones")
    FileUtils.cp_r(TIME_ZONES, reference)
    relocked(reference)
    launcher = build_app(project_for(TIME_ZONES), "TimeZones")
    expected = bundle_exec_report(reference, env)
    actual = run([launcher], File.join(File.dirname(launcher), "app"), env)
    differences = Reports.compare(expected, actual, platform: platform.name, check: :facts)
    report(" of the time zone app with bundle exec", env, differences)
    differences.all?(&:justified?)
  end

  # The report of the project in +reference+, run as a developer runs
  # one with gems: bundle install of its lockfile, then bundle exec ruby
  # main.rb, in +env+, whose GEM_HOME is the person's. The mobile check
  # compares a phone's report with it too.
  def bundle_exec_report(reference, env)
    reference_ruby
    bundle = install_bundle(env, reference)
    run([@ruby, bundle, "exec", @ruby, "main.rb"], reference, developer(env))
  end

  # Installs into the person's GEM_HOME the Bundler that +project+ keeps
  # a .gem file of in its vendor/cache, which a developer's bundle install
  # would download from RubyGems.org and install there, so the check
  # reaches no server (setdef/Fledge#314). A project whose lockfile locks
  # the Bundler the Ruby ships keeps none. It runs RubyGems' command as
  # Ruby's bin/gem does, since Ruby's own MinGW build installs that
  # command as gem.cmd alone, which only cmd.exe runs.
  private def install_bundler(env, project)
    gem = Parity.bundler_gem(project) or return
    system(developer(env), @ruby, "-e", "require 'rubygems/gem_runner'; Gem::GemRunner.new.run(ARGV)",
      "install", "--local", "--no-document", "--quiet", gem, unsetenv_others: true, exception: true)
  end

  # The .gem file of the Bundler that +project+'s Gemfile.lock locks, in
  # its vendor/cache, or nil when it keeps none there.
  def self.bundler_gem(project)
    version = Bundler::LockfileParser.new(File.read(File.join(project, "Gemfile.lock"))).bundler_version
    file = File.join(project, "vendor", "cache", "bundler-#{version}.gem")
    file if File.file?(file)
  end

  # On Windows, whose variable names ignore case, the gem-shaped check
  # again with Bundler's variables spelled as a person may spell them:
  # bundle_gemfile, naming the reference's Gemfile, and Path, as Windows
  # itself spells it. Bundler's EnvironmentPreserver looks its keys up
  # case-sensitively, so bundle exec keeps both in ENV as spelled, and
  # Bundler.original_env takes their values from ENV. Then each restarts through
  # RbConfig.ruby, and the app's restart must say what bundle exec's says.
  private def check_spelled_otherwise(env, stock, reference, launcher)
    path = env.keys.find { |name| name.casecmp?("PATH") }
    env = env.except(path).merge("Path" => env.fetch(path), "bundle_gemfile" => File.join(reference, "Gemfile"))
    app = File.join(File.dirname(launcher), "app")
    expected = run([*stock, *ARGUMENTS], reference, developer(env))
    actual = run([launcher, *ARGUMENTS], app, env)
    differences = Reports.compare(Reports.normalize(expected, work: @work), Reports.normalize(actual, work: @work),
      platform: platform.name, check: :spelled)
    label = " of a gem-shaped app with bundle exec, with bundle_gemfile and Path so spelled"
    report(label, env, differences)
    restarts = [[[*stock, "restart"], reference, developer(env)], [[launcher, "restart"], app, env]].map do |command, chdir, given|
      Open3.capture3(given, *command, chdir:, unsetenv_others: true).then { |out, err, status| [out, err, status.exitstatus] }
    end
    @out.puts "Restart#{label}: bundle exec's #{restarts[0].inspect}, the app's #{restarts[1].inspect}"
    differences.all?(&:justified?) && restarts[0] == ["restarted as itself\n", "", 0] && restarts[1] == restarts[0]
  end

  # Writes the gem-shaped probe into the new folder +project+: a copy of
  # +source+ (test/fixtures/my_cool_app, unless given), whose
  # .bundle/config says which groups ship, with the probe as its
  # exe/PROGRAM, and with
  # +name+, when given, as the app's name in its fledge.kdl. Returns
  # +project+. installed.yml's delivery builds one, and test/integration/built_app_test.rb for
  # the built app's tests.
  def self.gem_probe(project, name: nil, source: GEM_APP, program: "my_cool_app")
    FileUtils.cp_r(source, project)
    FileUtils.cp(File.join(PROBE, "main.rb"), File.join(project, "exe", program))
    File.write(File.join(project, "fledge.kdl"), "name #{name.inspect}\n") if name
    project
  end

  # The project to build at +path+: +path+ itself, or on the opt-in
  # runtime, a copy of it in the work folder that asks for that runtime,
  # since the fixtures are Fledge's and ask for none. The copy keeps the
  # folder's name, which names an app whose fledge.kdl doesn't.
  def project_for(path)
    path = CarriedGems.fixture(path, runtime: carried_runtime, into: File.join(@work, "carried"))
    return path unless @opt_in

    copy = File.join(@work, "optin", File.basename(path))
    FileUtils.mkdir_p(File.dirname(copy))
    FileUtils.cp_r(path, copy)
    opt_in(copy)
  end

  # Makes the project in +folder+ ask for its platform's opt-in runtime,
  # when this check is of apps built on one, and returns +folder+. The
  # setting goes in the project's fledge.kdl, after what it says already.
  def opt_in(folder)
    return folder unless @opt_in

    File.write(File.join(folder, Fledge::Config::FILE), "#{OPT_IN}\n", mode: "a")
    folder
  end

  # Runs both, on Windows under +code_page+ when it is given, and with
  # +locale+, when it is given, in place of the caller's locale variables
  # (LANG and LC_*), reports the differences, and returns whether all are
  # justified for +check+.
  private def check(label, code_page, locale: nil, check: :script)
    env = environment(locale)
    reference, app = with_code_page(code_page) do
      [run([@ruby, "main.rb", *ARGUMENTS], @reference_app, developer(env)), run([@launcher, *ARGUMENTS], File.join(File.dirname(@launcher), "app"), env)]
    end
    differences = Reports.compare(Reports.normalize(reference, work: @work), Reports.normalize(app, work: @work), platform: platform.name,
      check:)
    report(label, env, differences)
    differences.all?(&:justified?)
  end

  # The windowed check (Parity::Windowed): the probe as a windowed app
  # against ruby main.rb, each started as the desktop starts an app, in
  # the caller's environment as for the script check.
  private def check_windowed
    env = environment
    reference, app = Windowed.new(self, ruby: @ruby, script: File.join(@reference_app, "main.rb"), work: @work).reports(env)
    differences = Reports.compare(Reports.normalize(reference, work: @work), Reports.normalize(app, work: @work), platform: platform.name,
      check: :windowed)
    report(" of a windowed app, started as the desktop starts one", env, differences)
    differences.all?(&:justified?)
  end

  # Runs the block with the console's code page set to +code_page+, as
  # chcp sets it for a person, and then puts the old one back. Programs
  # this process starts share its console, and Ruby on Windows takes
  # Encoding.default_external from the console's code page.
  private def with_code_page(code_page)
    return yield unless code_page

    original = `chcp.com`[/\d+/] or raise "chcp printed no code page"
    system("chcp.com", code_page, out: File::NULL, exception: true)
    begin
      yield
    ensure
      system("chcp.com", original, out: File::NULL, exception: true)
    end
  end

  private def report(label, env, differences)
    lines = [
      "Parity on #{@opt_in ? "#{platform}'s opt-in runtime" : platform}#{label}: #{differences.count(&:justified?)} justified, " \
        "#{differences.count { |difference| !difference.justified? }} unjustified differences",
      "Both ran with the caller's #{env.size - PERSON.size - 1} variables, less their Ruby settings, " \
        "an empty HOME, and #{PERSON.join(', ')}",
      *differences.map(&:to_s),
    ]
    @out.puts lines
    summary = ENV.fetch("GITHUB_STEP_SUMMARY", nil)
    File.write(summary, "```\n#{lines.join("\n")}\n```\n", mode: "a") if summary
  end

  # Settings that stand for a person's own Ruby: an empty GEM_HOME, a
  # RUBYOPT that only quiets warnings, and RUBY_ and BUNDLE_ variables no
  # Ruby reads.
  PERSON = %w[GEM_HOME RUBYOPT RUBY_PARITY_PERSON BUNDLE_PARITY_PERSON].freeze

  # The caller's environment without their own Ruby settings (as for a
  # person who has none), with an empty home folder, so the caller's own
  # gems stay out of both runs, plus PERSON. With +locale+, the caller's
  # LANG and LC_* variables give way to it: {} stands for an app a
  # desktop starts, with no locale at all.
  private def environment(locale = nil)
    clean = ENV.to_h.reject { |name, _| name.upcase.start_with?("RUBY", "GEM_", "GEMRC", "BUNDLE_", "BUNDLER_") }
    clean = clean.reject { |name, _| name == "LANG" || name.start_with?("LC_") }.merge(locale) if locale
    home = File.join(@work, "home")
    person_gems = File.join(@work, "person-gems")
    FileUtils.mkdir_p([home, person_gems])
    clean.merge("HOME" => home, PERSON[0] => person_gems, PERSON[1] => "-W0", PERSON[2] => "1", PERSON[3] => "1")
  end

  # +env+ as a developer's shell hands it to the Ruby they run: with that
  # Ruby's bin folder first on PATH, where the shell found ruby and
  # bundle, as a version manager or RubyInstaller's installer puts it, and
  # where gem install writes the gems' commands. A command bundle install
  # writes runs the ruby PATH finds (Gem::Installer#bash_prolog_script and
  # #windows_stub_script), so without it the reference's would run
  # whatever Ruby the caller has.
  def developer(env)
    name = env.keys.find { |key| key.casecmp?("PATH") } || "PATH"
    env.merge(name => [File.dirname(@ruby), env[name]].compact.join(File::PATH_SEPARATOR))
  end

  private def run(command, chdir, env)
    out, err, status = Open3.capture3(env, *command, chdir:, unsetenv_others: true)
    raise "#{command.join(' ')} failed (#{status}):\n#{out}\n#{err}" unless status.success?

    Reports.report(out)
  end

  # Builds +path+ (default: the probe) with fledge build into the work
  # folder, which must exist, and returns its launcher, the program
  # +name+. The ruby/spec run (tasks/ruby_spec.rb) builds its app with it
  # too.
  # The runtime is one this checkout built, which no release lists,
  # so the build is told so (FLEDGE_RUNTIME_DIR_UNCHECKED) and says it
  # is unchecked.
  def build_app(path = PROBE, name = "Parity")
    out = StringIO.new
    err = StringIO.new
    env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1")
    status = Fledge::CLI::Build.new(out:, err:, env:).call(["-o", File.join(@work, "dist"), path])
    raise "fledge build failed: #{err.string}" unless status.zero?

    File.join(@work, "dist", "#{name}-#{platform}", platform.executable(name))
  end

  # Unpacks the ruby the runtime came from into the work folder, which
  # must exist, and returns its ruby program. That ruby is Outfit's as its
  # release publishes it, whose bin/ruby is Outfit's, not the runtime's,
  # without Fledge's RubyGems defaults, so that the check sees what a plain
  # ruby does where Fledge's bin/ruby differs.
  # Against that reference parity checks what Fledge adds, the launcher and
  # Bundler's setup.
  def unpack_reference
    archive = reference_archive
    into = File.join(@work, "reference")
    FileUtils.mkdir_p(into)
    # tar reads the archive from its own folder, since the GNU tar that
    # Git and MSYS2 put on Windows' PATH reads C: in an archive's path
    # as the name of a remote host.
    system("tar", "-xzf", File.basename(archive), "-C", File.expand_path(into), chdir: File.dirname(archive), exception: true)
    FileUtils.rm_f(Dir.glob(File.join(into, "**", "rubygems", "defaults", "operating_system.rb")))
    # In the archive's top folder alone, since the sources that a ruby's
    # notices hold can have a bin/ruby too.
    rubies = Dir.glob(File.join(into, "*", "bin", platform.executable("ruby")))
    raise "#{archive} holds no single ruby: #{rubies}" unless rubies.size == 1

    rubies.first.to_s
  end

  # The reference Ruby's program: the one #unpack_reference found, or
  # that, unpacked now, for a Parity that no check has run.
  def reference_ruby = @ruby ||= unpack_reference

  # The archive #unpack_reference unpacks.
  private def reference_archive
    @builder.fetch_pin(@builder.outfit_pin)
  end
end

if $PROGRAM_NAME == __FILE__
  platform = ARGV.first ? Fledge::Platform.find(ARGV.first) : Fledge::Platform.local
  exit Parity.new(platform:, opt_in: RuntimeBuilder.opt_in?(ARGV[1])).call
end
