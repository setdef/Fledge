# frozen_string_literal: true

require "fileutils"
require_relative "download_cache"
require_relative "parity"
require_relative "ruby_spec/results"
require_relative "ruby_spec/listing"
require_relative "ruby_spec/specs"

# ruby/spec, run by MSpec in a built app. Every example that runs must
# pass: a failure or an error, in any directory, fails the check, whatever
# the same example does in a plain ruby.
#
# The specs are the ones in the source of the Ruby that the app's ruby is
# built from (Specs), and the app's RUBY_DESCRIPTION must name that
# revision, or the run stops (main.rb). The task downloads the source,
# checked against its SHA-256, and writes a project of tasks/ruby_spec/
# main.rb with spec/ruby and spec/mspec beside it, which fledge build
# builds into an app. The app runs mspec-run over DIRECTORIES, one process
# per directory, in a clean environment: a PATH with no Ruby on it, an
# empty home folder, and no locale, as a desktop starts an app. A person's
# hostile Ruby settings are not part of it: they reach the child Rubies the
# specs start through RbConfig.ruby, as they would under ruby main.rb.
#
# A run that ran fewer examples than it should must not pass, and nothing
# says how many that is, since each system's guards leave out another
# set. So a directory passes only when MSpec loaded every spec file the
# directory holds, which is the one way a run can silently leave out
# examples: a guard leaves one out for a reason that is its own, a failing
# hook is an error, and a process that stops prints no totals. What a
# guard leaves out is the specification's own say.
#
# Each run's output is kept in the output folder, with a summary that also
# goes to the job summary in CI. The spec files are data downloaded for the
# run: nothing of ruby/spec or MSpec is committed or shipped.
#
# Run it as rake ruby_spec, after rake runtime or with FLEDGE_RUNTIME_DIR
# set; RUBY_SPEC_OUT names the output folder (default tmp/ruby-spec).
# RubySpec::Phone runs it in phone apps (ruby tasks/ruby_spec.rb ios,
# android-build, and android).
class RubySpec
  ROOT = File.expand_path("..", __dir__)

  # Every directory of ruby/spec that holds specs. optional's specs of the
  # C API compile extensions against the app's Ruby.
  DIRECTORIES = %w[language core library command_line security optional].freeze

  # The platforms of the phones' runs, as the mobile parity check names
  # them (MobileParity::IOS::TARGET, MobileParity::Android#target).
  ANDROID = %w[x86_64-linux-android aarch64-linux-android].freeze
  PHONES = ["arm64-ios-simulator", *ANDROID].freeze

  # Whether glibc's time zone data on this computer, which runs stock
  # Ruby against an Android emulator, has right/UTC, the zone with leap
  # seconds. Ubuntu ships the right/ zones in tzdata-legacy, apart from
  # tzdata: CI's ubuntu-24.04 runner has them, and an Ubuntu 26.04
  # laptop without that package does not.
  RIGHT_UTC = File.exist?("/usr/share/zoneinfo/right/UTC")

  # Whether this process, and so stock Ruby, has no login UID, which
  # Linux gives a process no login session started, such as a service's,
  # and its children inherit. glibc's getlogin names the user of
  # /proc/self/loginuid when it is set, and only when it is the sentinel
  # -1 looks at standard input's terminal (sysdeps/unix/sysv/linux/
  # getlogin_r.c, lines 36 to 62 and 108 to 115 at glibc-2.42), which
  # stock Ruby's run, its standard input /dev/null, has none of. CI's
  # runner, a service, has none; a run under a login session, as on a
  # laptop's job agent with login UID 1002,
  # has one, and getlogin names its user there.
  NO_LOGIN_UID = begin
    File.read("/proc/self/loginuid").strip == "4294967295"
  rescue SystemCallError
    true
  end

  JUSTIFIED = [
    # The phones (RubySpec::Phone), against stock Ruby on the computer
    # that runs the simulator.
    Justification.new(
      examples: [
        "core: File.setuid? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: File.setuid? returns true when the gid bit is set",
        "core: File::Stat#setuid? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: FileTest.setuid? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: File.sticky? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: File.sticky? returns true if the file has sticky bit set",
        "core: File::Stat#sticky? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
        "core: FileTest.sticky? accepts a path in a non-UTF-8, ASCII-compatible encoding containing non-ASCII characters",
      ],
      side: :app, platforms: %w[arm64-ios-simulator],
      reason: "Each example sets the bit by starting chmod (system \"chmod u+s ...\" or \"chmod +t ...\": " \
        "core/file/setuid_spec.rb, line 29; core/file/sticky_spec.rb, line 29; shared/file/setuid.rb, line 10; " \
        "shared/file/sticky.rb, line 32) and then reads it back, and iOS lets no app start a program: Apple's SDK marks " \
        "system() prohibited there, \"On iOS, process spawning is unavailable\" (iPhoneOS27.2.sdk, " \
        "usr/include/_stdlib.h, lines 205 to 208), so the bit is never set. The bits are the app's to set: in the " \
        "Simulator, File.chmod with 04644, 02644, and 01755 set them on the app's own file and folder, and " \
        "File.setuid?, File.setgid?, and File.sticky? read them back (run 43357360436).",
    ),
    Justification.new(
      examples: [
        "core: File.grpowned? takes non primary groups into account",
        "core: File::Stat#grpowned? takes non primary groups into account",
        "core: FileTest.grpowned? takes non primary groups into account",
        "core: Process.euid= sets the effective user id to its own uid if given the username corresponding to its own uid",
      ],
      side: :app, platforms: %w[arm64-ios-simulator],
      reason: "In the iOS Simulator an app runs as the Mac's user, 501 on CI's runner, and the Simulator's user " \
        "database has no entry for it: Etc.getpwuid(501) raises \"can't find user for 501\" in the app, where stock " \
        "Ruby on the same Mac finds the user runner (run 43357360436). Process.groups then raises EINVAL, since " \
        "Darwin's getgroups, which Ruby is built to call, looks the user up with getpwuid and fails when it finds none " \
        "(Libc, sys/getgroups.c, lines 35 to 58 at Libc-1752.120.2). These examples ask for the process's groups or " \
        "its user's name, so any Ruby in the Simulator would fail them; a device runs an app as a user of its own, " \
        "and no run has checked them there.",
    ),
    Justification.new(
      examples: [
        "core: Process.setrlimit when passed a Symbol coerces :STACK into RLIMIT_STACK",
        "core: Process.setrlimit when passed a String coerces 'STACK' into RLIMIT_STACK",
      ],
      side: :app, platforms: %w[arm64-ios-simulator],
      reason: "Each example sets RLIMIT_STACK to the limits Process.getrlimit gave (core/process/setrlimit_spec.rb, " \
        "lines 73 and 153), and Darwin refuses that with EINVAL in a process whose executable asks for its main " \
        "thread's stack with ld's -stack_size, which Fledge's iOS project does for the 64 MB Ruby runs with on the " \
        "main thread: on a Mac, a C program that calls " \
        "setrlimit with what getrlimit returned (cur 8372224, max 67092480) succeeds, and the same program linked " \
        "with -Wl,-stack_size,0x4000000 gets EINVAL with the same limits. Without the flag Apple documents 1 MB for " \
        "an iPhone's main thread, where Ruby recurses about a fifth as deep.",
    ),
    Justification.new(
      examples: [
        "library: Etc.getlogin returns the name associated with the current login activity",
      ],
      side: :app, platforms: %w[arm64-ios-simulator],
      reason: "The example's one expectation for a login name compares it with what logname or id -un prints, and an " \
        "iOS app can start neither, so MSpec finds no expectation in it.",
    ),
    Justification.new(
      examples: [
        "library: RbConfig::CONFIG ['AR'] exists and can be executed",
        "library: RbConfig::CONFIG ['STRIP'] exists and can be executed",
      ],
      side: :app, platforms: ANDROID,
      reason: "RbConfig names the NDK's archiver and strip the runtime was built with, on the computer that built " \
        "it; a phone has no toolchain, and an app needs one only to compile, which Fledge does on the developer's " \
        "computer.",
    ),
    Justification.new(
      examples: [
        "core: Dir.scan handles character devices",
      ],
      side: :app, platforms: ANDROID,
      reason: "The example lists /dev, which Android's SELinux policy forbids an app to read (EACCES).",
    ),
    Justification.new(
      examples: [
        "core: Process.spawn uses the passed env['PATH'] to search the executable",
        "core: Kernel#system executes with `sh` if the command is executable but not binary and there is no shebang",
      ],
      side: :app, platforms: ANDROID,
      reason: "Each example writes a script into a temporary folder and runs it, and Android lets an app run no file " \
        "it writes into its own folders: \"Untrusted apps that target Android 10 cannot invoke execve() directly on " \
        "files within the app's home directory\" (developer.android.com, Android 10 behavior changes), so " \
        "execve fails with EACCES, which Process.spawn raises and Kernel#system answers with nil, where Ruby would " \
        "run the script, or hand one with no shebang to sh. The app's ruby program runs, since the package installer " \
        "extracts it.",
    ),
    # Examples that run on one side only (Listing.compare), beyond those
    # ruby/spec's platform guards leave out.
    Justification.new(
      examples: [
        "core: Dir.scan handles block devices",
        "core: File.ftype returns 'blockSpecial' when the file is a block",
        "core: File::Stat#ftype returns 'blockSpecial' when the file is a block",
      ],
      side: :stock, platforms: %w[arm64-ios-simulator], outcome: :runs, sometimes: true,
      reason: "MSpec's with_block_device runs these only where find /dev /devices -type b finds a block device " \
        "(mspec/guards/block_device.rb, lines 4 to 11 at MSpec 521207f), and iOS lets no app start find: Apple's SDK " \
        "marks system() prohibited there, \"On iOS, process spawning is unavailable\" (iPhoneOS27.2.sdk, " \
        "usr/include/_stdlib.h, lines 205 to 208). The guard runs find again at each describe that uses it, and on " \
        "CI's Mac the find of one of them came back empty while the others found a device (run 45123861976 left " \
        "out Dir.scan's example in stock Ruby, run 45118577919 ran it, on the same stock Ruby and runner image), so " \
        "any of the three may be left out of stock Ruby's run, and then neither side runs it.",
    ),
    Justification.new(
      examples: [
        "core: Dir.scan handles block devices",
        "core: File.ftype returns 'blockSpecial' when the file is a block",
        "core: File::Stat#ftype returns 'blockSpecial' when the file is a block",
      ],
      side: :stock, platforms: ANDROID, outcome: :runs, sometimes: true,
      reason: "MSpec's with_block_device runs these only where find /dev /devices -type b finds a block device " \
        "(mspec/guards/block_device.rb, lines 4 to 11 at MSpec 521207f), and Android's SELinux policy keeps an app " \
        "from reading /dev, as for Dir.scan's example of character devices, so the app finds none. The guard runs " \
        "find again at each describe that uses it, so stock Ruby may leave any of the three out, and then neither " \
        "side runs it.",
    ),
    Justification.new(
      examples: ["core: Time.utc handles real leap seconds in zone 'right/UTC'"],
      side: :stock, platforms: RIGHT_UTC ? ANDROID : [], outcome: :runs,
      reason: "ruby/spec runs it only where the zone right/UTC counts a leap second (core/time/utc_spec.rb, lines 88 " \
        "to 92), and Android's time zone data has no right/ zones: AOSP compiles it with zic from the zones and links " \
        "of IANA's rearguard.zi alone, without zic's -L leapseconds (system/timezone, update-tzdata.py, lines 54 to 66 " \
        "and 178 at 0470df3d), so bionic finds no right/UTC and takes UTC, which has no leap seconds. Stock Ruby " \
        "runs it only where this computer has right/UTC (RIGHT_UTC); where it has not, neither side runs it.",
    ),
    Justification.new(
      examples: [
        "command_line: Processing RUBYOPT prints the version number for '-v'",
        "command_line: Processing RUBYOPT ignores whitespace around the option",
      ],
      side: :stock, platforms: ANDROID, outcome: :runs,
      reason: "ruby/spec runs these only where RbConfig::CONFIG['CROSS_COMPILING'] is not \"yes\" " \
        "(command_line/rubyopt_spec.rb, line 25), and the Android runtime's Ruby is compiled with the NDK on the " \
        "computer that builds it, a cross build.",
    ),
    Justification.new(
      examples: [
        "core: File.expand_path when HOME is not set uses the user database when passed '~' if HOME is nil",
        "core: File.expand_path when HOME is not set uses the user database when passed '~/' if HOME is nil",
      ],
      side: :app, platforms: NO_LOGIN_UID ? ANDROID : [], outcome: :runs,
      reason: "ruby/spec runs these only where Etc.getlogin names a user with USER unset (core/file/expand_path_spec.rb, " \
        "lines 221 to 233). bionic's getlogin names the user of getuid() (libc/bionic/grp_pwd.cpp, lines 629 to 632 " \
        "at 731631f), so the app runs them, and they pass. glibc's names the user of the process's login UID, and " \
        "without one, the user logged in on standard input's terminal, which stock Ruby's run has none of, so stock " \
        "Ruby runs them only where it has a login UID (NO_LOGIN_UID); there both sides run them.",
    ),
  ].freeze

  attr_reader :platform

  def initialize(platform: Fledge::Platform.local, work: File.join(ROOT, "tmp", "ruby-spec-work"),
    out: ENV.fetch("RUBY_SPEC_OUT", File.join(ROOT, "tmp", "ruby-spec")),
    runtimes: ENV.fetch("FLEDGE_RUNTIME_DIR", File.join(ROOT, "tmp", "runtime")), log: $stdout
  )
    @platform = platform
    @work = File.expand_path(work)
    @out = File.expand_path(out)
    @runtimes = runtimes
    @log = log
    @downloads = DownloadCache.new
  end

  # Runs ruby/spec in the built app and returns true when every directory
  # passes (Results::Run#problems).
  def call
    FileUtils.rm_rf([@work, @out])
    FileUtils.mkdir_p([@work, @out])
    specs = Specs.for(platform.name)
    source = unpack(specs)
    folder = project(File.join(@work, "build", "ruby_spec"), source, specs.revision_in(source))
    parity = Parity.new(platform:, work: File.join(@work, "parity"), runtimes: @runtimes, out: @log)
    FileUtils.mkdir_p(File.join(@work, "parity"))
    held = held(folder)
    runs = run("app", [parity.build_app(folder, "RubySpec")], @work)
    problems = runs.flat_map { |run| run.problems(held.fetch(run.directory)) }
    report(runs, problems)
    problems.empty?
  end

  # Downloads +specs+' source into the download cache, checked against its
  # SHA-256, unpacks it into the work folder with the computer's own tar
  # (Fledge::Archive), and returns its folder.
  private def unpack(specs)
    archive = @downloads.fetch(specs.url, specs.sha256, mirrors: specs.mirrors)
    into = File.join(@work, "sources")
    FileUtils.mkdir_p(into)
    Fledge::Archive.unpack(archive, into:)
    specs.folder_in(into)
  end

  # A project in the new folder +into+: main.rb, the revision of Ruby the
  # specs are of, and ruby/spec and MSpec beside it as spec/ and mspec/,
  # copied from the Ruby source in +source+ without MSpec's own specs, and
  # a fledge.kdl naming the app.
  private def project(into, source, revision)
    FileUtils.mkdir_p(into)
    FileUtils.cp(File.join(__dir__, "ruby_spec", "main.rb"), into)
    File.write(File.join(into, "revision.txt"), "#{revision}\n")
    FileUtils.cp_r(File.join(source, "spec", "ruby"), File.join(into, "spec"))
    FileUtils.cp_r(File.join(source, "spec", "mspec"), File.join(into, "mspec"))
    FileUtils.rm_rf(File.join(into, "mspec", "spec"))
    File.write(File.join(into, "fledge.kdl"), "name \"RubySpec\"\n")
    into
  end

  # How many spec files each of DIRECTORIES holds in the project at
  # +path+.
  private def held(path)
    DIRECTORIES.to_h { |directory| [directory, Dir.glob(File.join(path, "spec", directory, "**", "*_spec.rb")).size] }
  end

  # Runs +command+ once per directory of DIRECTORIES from +chdir+, in the
  # clean environment, writes each output to the output folder under
  # +label+, and returns the Results::Run of each.
  private def run(label, command, chdir)
    env = environment(label)
    folder = File.join(@out, label)
    FileUtils.mkdir_p(folder)
    options = ["--timeout", "300"]
    DIRECTORIES.map do |directory|
      file = File.join(folder, "#{directory}.out")
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      pid = Process.spawn(env, *command, *options, directory, chdir:, unsetenv_others: true, out: file, err: %i[child out],
        in: File::NULL)
      Process.wait(pid)
      Results.read(directory, File.binread(file)).tap do |result|
        seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
        @log.puts format("%-5s %-12s %4.0fs  %s", label, directory, seconds, result.totals || "did not finish")
      end
    end
  end

  # What a Windows desktop gives every program of the user's: where the
  # user's folders are, which Windows' own calls read (Dir.home,
  # Etc.systmpdir).
  WINDOWS_USER = %w[USERPROFILE HOMEDRIVE HOMEPATH APPDATA LOCALAPPDATA ProgramData ALLUSERSPROFILE PUBLIC].freeze

  # The environment the app runs in: a PATH with no Ruby, an empty home
  # folder of +label+'s own, a short folder for MSpec's temporary files
  # (a UNIX socket's path may hold no more than 104 bytes on macOS), and
  # no locale. On Windows, what a Windows program needs to start programs
  # (ComSpec, PATHEXT) and to find its folders, and MSYS2's compiler, which
  # optional's specs of the C API run to build extensions as a developer's
  # shell would.
  private def environment(label)
    home = File.join(@work, "home-#{label}")
    temporary = platform.windows? ? File.join(@work, "t-#{label}") : "/tmp/fledge-rs-#{label}"
    FileUtils.rm_rf([home, temporary])
    FileUtils.mkdir_p([home, temporary])
    return { "PATH" => path_without_ruby, "HOME" => home, "SPEC_TEMP_DIR" => temporary } unless platform.windows?

    system_root = ENV.fetch("SystemRoot")
    temp = File.join(@work, "temp-#{label}").tr("/", "\\")
    FileUtils.mkdir_p(temp)
    path = ["\\System32", "", "\\System32\\Wbem", "\\System32\\WindowsPowerShell\\v1.0"].map { |dir| "#{system_root}#{dir}" }
    msys2 = msys2_environment
    {
      "SystemRoot" => system_root,
      "SystemDrive" => ENV.fetch("SystemDrive"),
      "windir" => system_root,
      "ComSpec" => ENV.fetch("ComSpec"),
      "PATHEXT" => ENV.fetch("PATHEXT"),
      **WINDOWS_USER.filter_map { |name| [name, ENV[name]] if ENV[name] }.to_h,
      **msys2,
      "PATH" => [*path, *msys2["PATH"]].join(";"),
      "TEMP" => temp,
      "TMP" => temp,
      "SPEC_TEMP_DIR" => temporary,
    }
  end

  # The variables of MSYS2's environment for this platform, with its
  # compiler's folders in PATH, as Fledge's own builds of a gem set them
  # (Fledge::NativeBuild::Msys2), or raises when this computer has none.
  private def msys2_environment
    msys2 = Fledge::NativeBuild::Msys2
    root = msys2.find(ENV.to_h, topdir: File.dirname(File.dirname(RbConfig.ruby))) or
      raise "#{msys2::MISSING}\noptional's specs of the C API compile extensions with it."
    folders = [File.join(root, msys2::ENVIRONMENTS.fetch(platform.name).fetch(:folder), "bin"), File.join(root, "usr", "bin")].map { |folder| msys2.windows(folder) }
    msys2.variables(ENV.to_h, root:, platform: platform.name, ruby_bin: folders.last).except("TMP", "LANG", "PATH").merge("PATH" => folders.join(";"))
  end

  # A folder of links to the system's programs, less any Ruby and its
  # tools, for PATH.
  private def path_without_ruby
    folder = File.join(@work, "path")
    return folder if File.directory?(folder)

    FileUtils.mkdir_p(folder)
    %w[/usr/local/bin /usr/bin /bin /usr/sbin /sbin].each do |dir|
      Dir.glob(File.join(dir, "*")).each do |program|
        name = File.basename(program)
        next if name.match?(/\A(?:ruby|gem|irb|erb|rake|rdoc|ri|bundle|bundler|rbs|typeprof|racc)[\d.]*\z/)

        link = File.join(folder, name)
        File.symlink(program, link) unless File.exist?(link) || File.symlink?(link)
      end
    end
    folder
  end

  # Prints each of +runs+' totals and the +problems+ they have, and adds
  # them to the summary in the output folder and, in CI, to the job
  # summary.
  private def report(runs, problems)
    record([
      "ruby/spec on #{platform}: #{problems.empty? ? 'passed' : "#{problems.size} problems"}",
      *runs.map { |run| "  #{run.directory}: #{run.totals || 'did not finish'}" },
      *problems,
    ])
  end

  # Prints +lines+, and adds them to the summary in the output folder and,
  # in CI, to the job summary.
  private def record(lines)
    @log.puts lines
    File.write(File.join(@out, "summary.txt"), "#{lines.join("\n")}\n", mode: "a")
    summary = ENV.fetch("GITHUB_STEP_SUMMARY", nil)
    File.write(summary, "```\n#{lines.join("\n")}\n```\n", mode: "a") if summary
  end
end

require_relative "ruby_spec/phone"

if $PROGRAM_NAME == __FILE__
  command, runtimes = ARGV
  options = { runtimes: }.compact
  passed = case command
  when "ios" then RubySpec::Phone.new("ios", **options).ios
  when "android-build" then RubySpec::Phone.new("android", **options).android_build
  when "android" then RubySpec::Phone.new("android").android
  else RubySpec.new(platform: command ? Fledge::Platform.find(command) : Fledge::Platform.local).call
  end
  exit passed
end
