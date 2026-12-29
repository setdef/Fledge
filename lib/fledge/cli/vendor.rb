# frozen_string_literal: true

require_relative "../app"
require_relative "../app_around"
require_relative "../archive"
require_relative "../bundle/gemspec_loads"
require_relative "../cross_build"
require_relative "../disk"
require_relative "../error"
require_relative "../mobile_project"
require_relative "../platform"
require_relative "../project_files"
require_relative "../vendored_gems"
require_relative "workshop"

module Fledge
  class CLI
    # The <tt>fledge vendor</tt> and <tt>fledge ios vendor</tt> commands,
    # which compile an app's gems on a Mac and keep the results in the
    # project (Fledge::VendoredGems), where <tt>fledge build --target
    # arm64-darwin</tt> and <tt>fledge ios project</tt> use them on any
    # system.
    #
    # The gems go through what a build takes them through, its checks among
    # them, so that a gem no Mac app may hold is refused here. What a file
    # of the project already does for isn't compiled again, and its file
    # stays as it is.
    #
    # Use it through the +fledge+ executable, or through Fledge::CLI.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   options = Fledge::CLI::Vendor::Options.new(path: "my_app", prune: false)
    #   Fledge::CLI::Vendor.new(out: $stdout, err: $stderr).perform(options) # => 0
    #--
    # SPDX-SnippetEnd
    #++
    class Vendor
      # What the arguments ask for: the one PATH, and whether to delete the
      # files that nothing uses.
      class Options < Data.define(:path, :prune)
        ##
        # :attr_reader: path
        # The program, or its project's folder.

        ##
        # :attr_reader: prune
        # Whether to delete the files that nothing uses.

        # The options that +values+ hold, by the spec's names.
        def self.of(values)
          new(path: values.fetch("path"), prune: values["prune"] == "true")
        end
      end

      # The platform of a Mac app.
      MAC = Platform.find("arm64-darwin")

      # Creates the command. The arguments are Fledge::CLI::Build.new's, of
      # the same names: with a +phone+, which is iOS, it is <tt>fledge ios
      # vendor</tt>.
      def initialize(out:, err:, env: ENV, host: Gem::Platform.local, ruby: RUBY_VERSION, sums: nil, gemspec_loads: Bundle::GemspecLoads.new, phone: nil, around: AppAround.find)
        @out = out
        @err = err
        @workshop = Workshop.new(err:, env:, host:, ruby:, sums:, gemspec_loads:, around:)
        @phone = phone
        @name = phone ? "fledge #{phone.name} vendor" : "fledge vendor"
        @mac = MAC
      end

      # Runs the command as +options+ ask, and returns the exit status: 0
      # when each gem that has to be compiled has its file, 1 otherwise.
      def perform(options)
        check_computer
        app = App.at(options.path)
        @mac = app.on(MAC)
        check_libraries(app)
        app.gemfile ? vendor(app, options) : say_nothing_to_compile(app)
        0
      rescue Error => e
        e.message.each_line { |line| @err.puts "#{@name}: #{line.chomp}" }
        1
      end

      private def platform
        @phone || @mac
      end

      private def check_computer
        computer = @workshop.computer
        return if computer == MAC

        raise Error, "Apple's tools, which compile a gem for #{@phone ? 'iOS' : 'macOS'}, run only on a Mac, and this computer is #{computer}. " \
          "Run #{@name} on a Mac, such as a CI service's, and bring its #{VendoredGems::Folder::NAME} folder here."
      end

      # Refuses an app whose files no computer but this kind could use.
      private def check_libraries(app)
        return if @phone || app.config.shipped_libraries("darwin").empty?

        raise Error, "#{Config::FILE}'s #{Config::AdditionalLicenseObligations.block('libraries')} copies macOS libraries from the computer that " \
          "builds, so the app is built only on a Mac, which compiles its gems in each build. Take libraries out to build the app elsewhere."
      end

      private def vendor(app, options)
        project = ProjectFiles.new(app).ask
        runtimes = @workshop.runtimes_for(app)
        @workshop.bundle(app)
        @workshop.folders do |work, names|
          contents = @workshop.contents(runtimes.archive(platform), platform, under: @phone ? MobileProject::IOS.ruby_under : "")
          @workshop.say_ruby(runtimes, platform)
          folder = VendoredGems::Folder.new(app.root, platform)
          folder.check
          store = @workshop.vendored(folder, platform, runtimes, contents)
          if (phone = @phone) then keep_for_phone(app, project, phone, runtimes, contents, store, folder, work, names)
          else keep_for_mac(app, project, runtimes, contents, store, folder, work)
          end
          report(app, store, folder, options)
        end
      end

      private def keep_for_mac(app, project, runtimes, contents, store, folder, work)
        kept = VendoredGems::Desktop.new(store, @mac)
        compiler = VendoredGems::Compiler.new(kept, @workshop.compiler(app, runtimes, work, platform: @mac))
        gems = @workshop.gems(app, project:, runtimes:, work:, compiler:, disk: Disk.new)
        @workshop.advising(contents, gems) { gems.for(@mac, runtime: contents) }
        [*gems.notes, *gems.warnings.map { |warning| "#{@name}: warning: #{warning}" }].each { |line| @err.puts line }
        compiler.fresh.each { |gem, compiled| kept.keep(gem, compiled, into: folder, hidden: @workshop.hidden(app, work)) }
      end

      private def keep_for_phone(app, project, phone, runtimes, contents, store, folder, work, names)
        kept = VendoredGems::Phone.new(store)
        gems = @workshop.gems(app, project:, runtimes:, work:, compiler: @workshop.compiler(app, runtimes, work), disk: Disk.new, kept:)
        @workshop.advising(contents, gems) do
          gems.for(phone, runtime: contents)
          gems.notes.each { |note| @err.puts note }
          extensions = @workshop.extensions(app, gems, phone, runtimes, work, contents, names, kept:)
          next unless extensions.is_a?(VendoredGems::PhoneExtensions) && extensions.lacking?

          tree = Archive.unpack(contents.path, into: File.join(work, "runtime"))
          extensions.builds(File.join(tree, Dir.children(tree).first.to_s))
          extensions.fresh.each { |gem, builds| kept.keep(gem, builds, into: folder, hidden: @workshop.hidden(app, work)) }
        end
      end

      # Prints the path of each gem's file, and says what else the developer
      # has to know of the folder.
      private def report(app, store, folder, options)
        say_nothing_to_compile(app) if store.kept.empty?
        store.kept.map { |gem| folder.path(gem) }.sort.each { |file| @out.puts file }
        remove(store, folder, options)
        ignored = folder.ignored(store.kept) or return
        @err.puts "#{@name}: warning: git ignores #{ignored}, so a commit leaves these files out. Take the pattern that matches it out of " \
          ".gitignore, or hand the files on another way."
      end

      private def say_nothing_to_compile(app)
        why = app.gemfile ? "each is Ruby alone, or #{@workshop.bundle(app).lockfile} locks a build of it" : "it has no Gemfile"
        @err.puts "#{@name}: #{app.name} has no gem to compile for #{platform}: #{why}."
      end

      # Says which files nothing uses, and deletes them if +options+ ask.
      private def remove(store, folder, options)
        unused = folder.unused(store.asked)
        return if unused.empty?
        return @err.puts("#{@name}: Nothing uses #{unused.join(', ')} any longer. To delete such files, run #{@name} --prune.") unless options.prune

        @err.puts "#{@name}: Deleted #{folder.prune(store.asked).join(', ')}, which nothing used."
      end
    end
  end
end
