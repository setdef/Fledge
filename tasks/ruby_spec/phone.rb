# frozen_string_literal: true

require "fileutils"
require_relative "../gradle_build"
require_relative "../mobile_parity"
require_relative "c_api_extensions"

class RubySpec
  # ruby/spec on phones: ruby/spec, run by MSpec, in a phone app built as a
  # developer builds one, with fledge ios project or fledge android project
  # and then Xcode or Gradle, in the iOS Simulator, on an iPhone and an
  # iPad, and on an Android emulator, each run launched as the mobile
  # parity check launches its probe (MobileParity). The specs are those of
  # the source of the Ruby the phone's ruby is built from, which Outfit's
  # release names (Specs), and the app stops when its Ruby is of another
  # revision (main.rb). No run on a plain ruby is part of it.
  #
  # The app's report is a file that MSpec's formatter writes
  # (phone_config.rb): RUBY_DESCRIPTION, each failure, and the totals. The
  # app prints the same failures and totals to its standard output too, so
  # that a person watching the log sees them, and prints the file's path
  # last. The check reads the report from the simulator or emulator, and
  # reads nothing else of the log, whose entries a phone may drop without
  # telling the app (docs/contributors/design/parity.md, "Traps"), and
  # whose standard output and standard error interleave as two threads
  # forward them. The check fails a run whose log holds no path to a
  # report, whose report is missing, and whose failures are not as many as
  # its totals count.
  #
  # A phone app takes no arguments and runs Ruby once a launch, so the app
  # runs DIRECTORIES in one mspec-run, with the arguments main.rb reads
  # from arguments.txt, and RubySpecPhoneFormatter names the directory of
  # each failure. Outfit's set for the phone (OutfitSet) says
  # what is left out and which examples may fail, and Fledge adds to it
  # only JUSTIFIED_FAILURES, which Outfit's check can't see. Any other
  # failure fails the check, as does a run that loaded fewer spec files
  # than the phone runs.
  #
  # A phone has no compiler, so the check compiles the extensions of
  # optional's specs of the C API for the phone before it builds the app
  # (CApiExtensions).
  #
  #   ruby tasks/ruby_spec.rb ios RUNTIMES_DIR
  #   ruby tasks/ruby_spec.rb android-build RUNTIMES_DIR
  #   ruby tasks/ruby_spec.rb android
  class Phone < RubySpec
    # What a run that did not finish is called: the one run of all of
    # DIRECTORIES.
    LABEL = "ruby/spec"

    # The app's name and identifier, which iOS and Android know it by.
    NAME = "RubySpec"
    IDENTIFIER = "com.setdef.fledge.RubySpec"

    # Why an iPhone app's Ruby can't set the limit of its stack.
    LINKED_STACK = "An iPhone app's main thread, which runs its Ruby (ADR 105), has at most 1 MB of stack unless the " \
      "app is linked with a bigger one, so Fledge links an iOS app with 64 MB, and its Ruby recurses as deep as " \
      "ruby main.rb does on a Mac. iOS's kernel refuses setrlimit of the stack in any program linked with a stack " \
      "size (bsd/kern/kern_resource.c in xnu-12377.121.6), so Process.setrlimit raises Errno::EINVAL there. " \
      "Outfit's set can't list these examples: Outfit's check runs Ruby on a thread it starts, not on the main " \
      "thread, and nothing refuses them there (issue 471)."

    # Why an app in the iOS Simulator has no user for its process.
    NO_USER = "The iOS Simulator gives an app no user, where an iPhone does: an iPhone's app runs as mobile, which " \
      "its /etc/passwd lists, and an app in the Simulator reads the Mac's /etc/passwd, which lists only the " \
      "system's users. getpwuid then finds no user for the process, and Apple's Libc fails getgroups with EINVAL " \
      "(sys/getgroups.c). Outfit's set can't list these examples: Outfit's check links its app with a library " \
      "that answers for the user, which the app Fledge builds doesn't have (issue 511)."

    # The locale the app starts in, in the iOS Simulator: a UTF-8 one, as
    # the desktops' runs and Outfit's run of a phone's ruby have, since
    # iOS starts an app with none and some examples expect a UTF-8 file
    # system encoding. An app in use keeps the locale its system gives it.
    ENVIRONMENT = { "LANG" => "en_US.UTF-8" }.freeze

    # Examples outside Outfit's set that fail in Fledge's app, by phone,
    # each mapped to the reason it must: a difference in how a phone runs
    # an app's Ruby that Outfit's check can't see. This is the one place a
    # failure that is neither Outfit's nor a defect to fix may be named.
    JUSTIFIED_FAILURES = {
      "ios" => {
        "core: Process.setrlimit when passed a Symbol coerces :STACK into RLIMIT_STACK" => LINKED_STACK,
        "core: Process.setrlimit when passed a String coerces 'STACK' into RLIMIT_STACK" => LINKED_STACK,
        "core: File.grpowned? takes non primary groups into account" => NO_USER,
        "core: File::Stat#grpowned? takes non primary groups into account" => NO_USER,
        "core: FileTest.grpowned? takes non primary groups into account" => NO_USER,
        "core: Process.euid= sets the effective user id to its own uid if given the username corresponding to its own uid" => NO_USER,
        "core: Process.initgroups initializes the supplemental group access list" => NO_USER,
        "library: Etc.getpwuid uses Process.uid as the default value for the argument" => NO_USER,
      }.freeze,
    }.freeze

    # How long a phone may take to run the specs, from launch to its
    # status.
    TIMEOUT = 1800

    # The arguments of mspec-run for a run of +lists+ (OutfitSet::Lists),
    # one to a line in arguments.txt: the formatter, the timeout the
    # desktop's run has, the examples +lists+ leaves out, then DIRECTORIES
    # less the files +lists+ leaves out (MSpecScript#files subtracts a
    # pattern that begins with ^). -P leaves out each example whose whole
    # description its pattern matches, so an anchored pattern leaves out
    # that example alone; -E would also leave out, unseen, every example
    # whose description holds the one given.
    def self.arguments(lists)
      [
        "-B",
        "../phone_config.rb",
        "--timeout",
        "300",
        *lists.examples.flat_map { |example| ["-P", "\\A#{Regexp.escape(example)}\\z"] },
        *DIRECTORIES,
        *lists.files.map { |file| "^#{file}" },
      ]
    end

    # How many spec files a run of +lists+ loads, of the project in
    # +folder+: those of DIRECTORIES less the files and folders +lists+
    # leaves out.
    def self.held(folder, lists)
      spec = File.join(folder, "spec")
      files = DIRECTORIES.flat_map { |directory| Dir.glob(File.join(spec, directory, "**", "*_spec.rb")) }
      files.map { |file| file.delete_prefix("#{spec}/") }.count do |file|
        lists.files.none? { |path| file == path || file.start_with?("#{path}/") }
      end
    end

    # The Ruby a RUBY_DESCRIPTION names: its version and revision.
    def self.ruby(output)
      output[/^ruby (\S+) \([^)]*?\b(\h{7,})\)/] or raise "the run printed no RUBY_DESCRIPTION:\n#{output[0, 500]}"
      "#{Regexp.last_match(1)} (revision #{Regexp.last_match(2)})"
    end

    # The output of the app's run from its log +entries+, without the
    # host's line with its status.
    def self.output(entries)
      "#{entries.grep_v(MobileParity::STATUS).join("\n")}\n"
    end

    # The report of the run whose log is +output+: what MSpec printed, the
    # Ruby's description, each failure, the totals, and the listing of
    # the examples it ran. A phone's run writes it to a file and prints
    # the file's path (phone_config.rb), since a phone's log drops
    # entries without telling the app, as logcat dropped a fifth of the
    # listing on an Android emulator in run 43350707323. The block
    # returns the file's contents, read where the run wrote it. Raises
    # when the log holds no path, or the block returns nothing.
    def self.report(output)
      path = output[%r{^ruby/spec report: in (.+)$}, 1]&.chomp
      raise "the run printed no ruby/spec report path, so it did not finish or its log lost the line:\n#{output.byteslice(-500..)}" unless path

      text = yield(path).to_s.b
      raise "the run's report #{path} is missing or empty" if text.empty?

      text
    end

    def initialize(phone, runtimes: ENV.fetch("FLEDGE_RUNTIME_DIR", File.join(ROOT, "tmp", "runtime")),
      work: File.join(ROOT, "tmp", "ruby-spec-#{phone}-work"), out: ENV.fetch("RUBY_SPEC_OUT", File.join(ROOT, "tmp", "ruby-spec-#{phone}")),
      log: $stdout, lists: nil
    )
      super(platform: Fledge::Platform.local, work:, out:, runtimes:, log:, lists:)
      @phone = phone
    end

    # In the iOS Simulator: writes the project, builds the app with fledge
    # ios project and xcodebuild, runs it on a new iPhone and a new iPad,
    # and returns whether each run passed (Results::Run#problems).
    def ios
      app = prepare
      FileUtils.mkdir_p(File.join(@work, "ios"))
      simulator = MobileParity::IOS.new(runtimes: @runtimes, work: File.join(@work, "ios"), out: @log)
      projects = MobileParity.projects("ios", runtimes: @runtimes, out: File.join(@work, "projects"), apps: [app])
      bundles = projects.to_h { |built, project| [built, simulator.build_app(built, project)] }
      MobileParity::IOS::FAMILIES.map do |family|
        simulator.on_simulator(family, bundles, timeout: TIMEOUT) do |_, logged, device|
          judge(logged.output, MobileParity::IOS::TARGET, device)
        end
      end.all?
    end

    # For an Android emulator, before one runs: writes the project and
    # builds the app's debug APK with fledge android project and the
    # project's Gradle wrapper, keeping the APK in the output folder for
    # #android.
    def android_build
      app = prepare
      project = MobileParity.projects("android", runtimes: @runtimes, out: File.join(@work, "projects"), apps: [app]).fetch(app)
      gradlew = File.join(project, Gem.win_platform? ? "gradlew.bat" : "gradlew")
      log = File.join(@work, "gradle.log")
      GradleDependencies.verify(project)
      built = GradleBuild.with_a_second_try(log, step: "Gradle assembleDebug of the ruby/spec app") do
        system(gradlew, "--no-daemon", "--info", *GradleDependencies.offline_arguments, "--project-dir", project, "assembleDebug", out: [log, "a"], err: %i[child out])
      end
      raise "Gradle did not build the debug APK (#{log}):\n#{GradleBuild.failure(File.read(log))}" unless built

      apk = Dir.glob(File.join(project, "build", "outputs", "apk", "debug", "*-debug.apk")).first or raise "Gradle built no debug APK"
      FileUtils.cp(apk, apk_path)
      true
    end

    # On the running Android emulator: installs the APK #android_build
    # built, runs it, and returns whether the run passed.
    def android
      emulator = MobileParity::Android.new(work: @work, out: @log)
      system("adb", "logcat", "-G", "16M", exception: true)
      system("adb", "install", "-r", apk_path, exception: true)
      judge(emulator.launch(app, timeout: TIMEOUT).output, emulator.target, emulator.device) do |path|
        # As the app, whose files the shell may not read; a debug APK
        # lets run-as do that.
        IO.popen(["adb", "exec-out", "run-as", IDENTIFIER, "cat", path], "rb", &:read)
      end
    end

    # The project to build, in a new folder, and its app.
    private def prepare
      FileUtils.rm_rf([@work, @out])
      FileUtils.mkdir_p([@work, @out])
      specs = Specs.for
      source = unpack(specs, "sources")
      folder = project(File.join(@work, "build", "ruby_spec"), source, specs.revision)
      CApiExtensions.new(phone: @phone, runtimes: @runtimes, work: File.join(@work, "c-api"), log: @log).call(folder)
      app(folder)
    end

    # The app, from the project in +path+.
    private def app(path = File.join(@work, "build", "ruby_spec"))
      MobileParity::App.new(path:, name: NAME, identifier: IDENTIFIER, prints: nil, environment: ENVIRONMENT)
    end

    # RubySpec#project, with the phone's identifier in fledge.kdl, and
    # the formatter and arguments.txt beside main.rb.
    private def project(into, source, revision)
      super
      File.write(File.join(into, "fledge.kdl"), "name #{NAME.inspect}\nidentifier #{IDENTIFIER.inspect}\n")
      FileUtils.cp(File.join(__dir__, "phone_config.rb"), into)
      File.write(File.join(into, "arguments.txt"), "#{Phone.arguments(lists).join("\n")}\n")
      into
    end

    # How many spec files the app's run loads, from the project #prepare
    # wrote, which an earlier process may have written.
    private def held_files
      Phone.held(File.join(@work, "build", "ruby_spec"), lists)
    end

    # The phone is Outfit's name for its platform.
    private def outfit_platform
      @phone
    end

    # Judges the app's run on +device+, of the platform +target+, from the
    # report it wrote to a file (Phone.report), as the app's log +entries+
    # name it, prints and records what is wrong with it, and returns
    # whether nothing is. A failure that Outfit's set lists for the phone
    # (or JUSTIFIED_FAILURES) is no problem, and neither is a listed
    # example that passed. The log is kept beside the report, and is not
    # read for anything else.
    private def judge(entries, target, device, &app_file)
      name = device.gsub(/[^\w.-]+/, "-")
      log = Phone.output(entries)
      File.binwrite(File.join(@out, "#{name}.log"), log)
      output = Phone.report(log, &app_file || -> (path) { File.binread(path) })
      File.binwrite(File.join(@out, "#{name}.out"), output)
      run = Results.read(nil, output).with(directory: LABEL)
      in_set = run.failures.keys & lists.failing
      justified = run.failures.keys & JUSTIFIED_FAILURES.fetch(@phone, {}).keys
      problems = run.problems(held_files, excused: in_set | justified)
      record([
        "ruby/spec on #{target} (#{device}), Ruby #{Phone.ruby(output)}: #{problems.empty? ? 'passed' : "#{problems.size} problems"}",
        "  #{run.totals || 'did not finish'}, with #{in_set.size} failures in Outfit's set and #{justified.size} justified",
        *problems,
      ])
      problems.empty?
    end

    private def apk_path
      File.join(@out, "#{IDENTIFIER}.apk")
    end
  end
end
