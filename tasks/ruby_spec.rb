# frozen_string_literal: true

# Run as a program, this sets up the bundle before it loads anything, so
# that a plain ruby finds the gems Gemfile takes from git.
if $PROGRAM_NAME == __FILE__
  ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../Gemfile", __dir__)
  require "bundler/setup"
end

require "fileutils"
require_relative "download_cache"
require_relative "parity"
require_relative "ruby_spec/outfit_set"
require_relative "ruby_spec/results"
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
# empty home folder, and the first UTF-8 locale the computer has, as
# Ruby's make test-spec runs in a developer's terminal, since examples
# such as Dir.chdir's with a Windows-31J path expect a UTF-8 file system
# encoding whatever Ruby runs them. An app started with no locale is the
# parity check's to compare with ruby main.rb (tasks/parity.rb). A person's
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

  attr_reader :platform

  def initialize(platform: Fledge::Platform.local, work: File.join(ROOT, "tmp", "ruby-spec-work"),
    out: ENV.fetch("RUBY_SPEC_OUT", File.join(ROOT, "tmp", "ruby-spec")),
    runtimes: ENV.fetch("FLEDGE_RUNTIME_DIR", File.join(ROOT, "tmp", "runtime")), log: $stdout, may_fail: nil
  )
    @platform = platform
    @may_fail = may_fail
    @work = File.expand_path(work)
    @out = File.expand_path(out)
    @runtimes = runtimes
    @log = log
    @downloads = DownloadCache.new
  end

  # How many spec files each of DIRECTORIES holds in the project at
  # +path+.
  def self.held(path)
    DIRECTORIES.to_h { |directory| [directory, Dir.glob(File.join(path, "spec", directory, "**", "*_spec.rb")).size] }
  end

  # Runs ruby/spec in the built app and returns true when every directory
  # passes (Results::Run#problems).
  def call
    FileUtils.rm_rf([@work, @out])
    FileUtils.mkdir_p([@work, @out])
    specs = Specs.for
    source = unpack(specs, "sources")
    folder = project(File.join(@work, "build", "ruby_spec"), source, specs.revision)
    parity = Parity.new(platform:, work: File.join(@work, "parity"), runtimes: @runtimes, out: @log)
    FileUtils.mkdir_p(File.join(@work, "parity"))
    held = RubySpec.held(folder)
    runs = run("app", [parity.build_app(folder, "RubySpec")], @work)
    found = problems(runs, held)
    report(runs, found)
    found.empty?
  end

  # What is wrong with +runs+, given +held+, how many spec files each of
  # DIRECTORIES holds (Results::Run#problems).
  private def problems(runs, held)
    runs.flat_map { |run| run.problems(held.fetch(run.directory), excused: excused(run)) }
  end

  # The failures of +run+ that are no problem: those Outfit's set lists
  # for a musl Linux platform, and none for any other desktop, where
  # every example passes.
  private def excused(run)
    platform.musl? ? run.failures.keys & may_fail : []
  end

  # What Outfit's set says of this platform, read once from the archive of
  # the pinned commit of its builder (OutfitSet).
  private def may_fail
    @may_fail ||= begin
      set = OutfitSet.for
      set.may_fail(unpack(set, "outfit-set")).fetch(outfit_platform)
    end
  end

  # The name Outfit's set gives this platform.
  private def outfit_platform
    platform.name
  end

  # Downloads +pin+'s archive (Specs, OutfitSet) into the download cache,
  # checked against its SHA-256, unpacks it into a new folder +name+ of the
  # work folder with the computer's own tar (Fledge::Archive), and returns
  # its folder.
  private def unpack(pin, name)
    archive = @downloads.fetch(pin.url, pin.sha256, mirrors: pin.mirrors)
    into = File.join(@work, name)
    FileUtils.rm_rf(into)
    FileUtils.mkdir_p(into)
    Fledge::Archive.unpack(archive, into:)
    pin.folder_in(into)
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
  # the first UTF-8 locale the computer has (RubySpec.utf8_locale). On
  # Windows, which has no C locale, what a Windows program needs to start programs
  # (ComSpec, PATHEXT) and to find its folders, and MSYS2's compiler, which
  # optional's specs of the C API run to build extensions as a developer's
  # shell would.
  private def environment(label)
    home = File.join(@work, "home-#{label}")
    temporary = platform.windows? ? File.join(@work, "t-#{label}") : "/tmp/fledge-rs-#{label}"
    FileUtils.rm_rf([home, temporary])
    FileUtils.mkdir_p([home, temporary])
    unless platform.windows?
      return { "PATH" => path_without_ruby, "HOME" => home, "SPEC_TEMP_DIR" => temporary, "LANG" => RubySpec.utf8_locale }
    end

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

  # The names of a UTF-8 locale, in the order the run tries them:
  # en_US.UTF-8, which macOS and most Linux desktops have, then C.UTF-8,
  # C.utf8, and UTF-8, of which a stock Ubuntu or a container that
  # generated no locale has C.UTF-8 alone.
  UTF8_LOCALES = %w[en_US.UTF-8 C.UTF-8 C.utf8 UTF-8].freeze

  # The first of UTF8_LOCALES this computer has: the first under which
  # Ruby's Encoding.locale_charmap is UTF-8, as the block, if given,
  # reports it for a LANG. Raises when the computer has none.
  def self.utf8_locale(&charmap)
    charmap ||= lambda do |name|
      IO.popen({ "LANG" => name }, [RbConfig.ruby, "--disable-gems", "-e", "print Encoding.locale_charmap"], unsetenv_others: true, &:read)
    end
    UTF8_LOCALES.find { |name| charmap.call(name).casecmp?("UTF-8") } or
      raise "this computer has no UTF-8 locale: Ruby reads text as UTF-8 under none of LANG=#{UTF8_LOCALES.join(', ')}. " \
        "Generate one, such as C.UTF-8, for ruby/spec to run in"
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
      *("  #{runs.sum { |run| excused(run).size }} failures in Outfit's set" if platform.musl?),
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
