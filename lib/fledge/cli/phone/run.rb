# frozen_string_literal: true

require "stringio"
require_relative "../../app"
require_relative "../../command"
require_relative "../../error"
require_relative "../../mobile_platform"
require_relative "../../phone_run"
require_relative "../../platform"
require_relative "../build"
require_relative "../command_line"
require_relative "../settings"

module Fledge
  class CLI
    # The commands that run a program on a phone, <tt>fledge ios run</tt>
    # and <tt>fledge android run</tt> (Fledge::CLI::Phone::Run).
    module Phone
      # The <tt>fledge ios run</tt> and <tt>fledge android run</tt>
      # commands: run a program inside a phone's app, on an iOS Simulator
      # or an Android emulator or device, and report its result to the
      # terminal.
      #
      # Logic a developer tests with Minitest on their own computer, but
      # the code that drives a phone's own widgets runs only inside the
      # app Fledge builds, so it is tested only there. As Briefcase's
      # <tt>briefcase run iOS --test</tt> builds the app with a test entry
      # point in place of its own and reads the suite's result from the
      # app's log, this command writes the phone's project with the
      # program PATH in place of the app's program, as <tt>fledge ios
      # project PATH</tt> writes it, builds it with Xcode or Gradle, runs
      # it on the booted Simulator or adb's device with Fledge::PhoneRun,
      # prints what the program prints, standard error's to the error
      # stream, and returns the program's exit status, as a shell returns
      # <tt>ruby PATH</tt>'s. A failed build or run becomes lines
      # beginning <tt>fledge PHONE run:</tt> on the error stream and
      # status 1; a mistake in its arguments raises Fledge::UsageError.
      #
      # === Examples
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   # From a terminal, in examples/basket, with a Simulator booted:
      #   #   $ fledge ios run test/phone.rb
      #   #   ...
      #   #   12 runs, 20 assertions, 0 failures, 0 errors, 0 skips
      #
      #   android = Fledge::MobilePlatform.new(name: "android")
      #   Fledge::CLI::Phone::Run.new(out: $stdout, err: $stderr, phone: android).call(["test/phone.rb"]) # => 0
      #--
      # SPDX-SnippetEnd
      #++
      class Run
        # What the command's arguments ask for, as the usage spec reads
        # them: the program PATH, the <tt>--out</tt> folder, and the
        # device <tt>--device</tt> names, if any.
        class Options < Data.define(:path, :out, :device)
          # The options that +values+ hold, by the spec's names.
          def self.of(values)
            new(path: values.fetch("path"), out: values.fetch("out"), device: values["device"])
          end

          # Creates the options, with no device when a line names none.
          def initialize(path:, out:, device: nil)
            super
          end
        end

        # Creates the command for +phone+, which builds as
        # Fledge::CLI::Build does with +env+, and runs the app with +run+,
        # a Fledge::PhoneRun's +follow+ by default.
        #
        # [out] Where the program's standard output goes.
        # [err] Where its standard error, errors, and progress go.
        # [phone] The Fledge::MobilePlatform to run on.
        # [env] The environment Fledge::Runtimes and the Android SDK are
        #       found in (default: +ENV+).
        # [name] The command each line of an error begins with (default:
        #        <tt>fledge PHONE run</tt>).
        # [build] Writes the project, given the Fledge::CLI::Build::Options
        #         of <tt>fledge PHONE project</tt> and where it prints
        #         (default: a Fledge::CLI::Build's +perform+).
        # [run] Builds, installs, and follows the app, given the phone,
        #       the Fledge::App, the project's folder, and the device
        #       <tt>--device</tt> names or +nil+, and returns the program's
        #       status (default: #run).
        # [host] The platform of the computer (default: this one), which
        #        has to have the system's tools.
        def initialize(out:, err:, phone:, env: ENV, name: nil, build: nil, run: nil, host: Gem::Platform.local)
          @out = out
          @err = err
          @phone = phone
          @env = env
          @name = name || "fledge #{phone.name} run"
          @build = build || -> (options, printed) { Build.new(out: printed, err:, env:, phone:, name: @name).perform(options) }
          @run = run || method(:run)
          @host = host
        end

        # Runs the command with the arguments after +run+, and returns the
        # program's exit status, or 1 when the app could not be built or
        # run. Raises Fledge::UsageError for arguments it cannot make
        # sense of.
        def call(argv)
          perform(Options.of(CommandLine.values_of([@phone.name, "run"], argv)))
        end

        # Runs the command as +options+ ask, and returns the same exit
        # status #call does.
        def perform(options)
          app = App.at(options.path)
          @phone.check_build_host(Platform.local(@host))
          printed = StringIO.new
          built = @build.call(Build::Options.new(out: options.out, path: options.path), printed)
          return built unless built.zero?

          status = @run.call(@phone, app, File.expand_path(printed.string.strip), options.device)
          status.between?(0, 255) ? status : 1
        rescue UsageError
          raise
        rescue Error => e
          e.message.each_line { |line| @err.puts "#{@name}: #{line.chomp}" }
          1
        end

        # Builds the project at +project+ for +phone+ with the system's
        # own tools, runs it on +device+, a Simulator's UDID or adb's
        # serial, or else on the one booted Simulator or adb's device, and
        # returns the status of +app+'s program.
        private def run(phone, app, project, device)
          name = app.name
          identifier = app.identity.identifier.to_s
          follower = PhoneRun.new(out: @out, err: @err)
          if phone.name == "ios"
            @err.puts "Building #{name} for the iOS Simulator with xcodebuild"
            bundle = PhoneRun::IOS.build(project, name)
            udid = device || PhoneRun::IOS.booted(Fledge::Command.run("xcrun", "simctl", "list", "devices", "booted", "-j", install: PhoneRun::IOS::INSTALL))
            launched = PhoneRun::IOS.new(name:, identifier:, udid:)
            launched.launch(bundle)
          else
            @err.puts "Building #{name}'s debug APK with Gradle"
            apk = PhoneRun::Android.build(project)
            adb = PhoneRun::Android.adb(Settings.new(@env)["android.sdk"])
            launched = PhoneRun::Android.new(name:, identifier:, adb:, serial: device)
            launched.launch(apk)
          end
          @err.puts "Running #{name} on the #{(phone.name == 'ios') ? 'Simulator' : 'device'}"
          follower.follow(launched)
        end
      end
    end
  end
end
