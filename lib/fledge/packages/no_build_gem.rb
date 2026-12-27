# frozen_string_literal: true

require "fileutils"
require "rubygems"
require_relative "gem_page"
require_relative "repeatable_gem"

module Fledge
  class Packages
    # The gem for the platform +ruby+, which RubyGems and Bundler take on a
    # computer that the app has no build for. Bundler locks the platform
    # +ruby+, as a phone's app needs, only while each gem has one. It holds
    # no app and no command: RubyGems runs its extconf.rb as it installs a
    # gem, and that says what a person can do, and fails.
    #
    # It has the same bytes from each platform's build, so it can't say
    # which platforms the app has builds for.
    class NoBuildGem
      # The script that stops the installation, relative to the gem.
      SCRIPT = "ext/extconf.rb"

      # What the script does after it has the app's NAME and VERSION, and
      # the options LIST that gem list needs. It runs on any Ruby that runs
      # gem, before anything asks for a compiler, so it requires no mkmf,
      # which some Linux distributions package apart. It writes the
      # computer's platform as gem list writes a build's: without the
      # version of macOS, and with the gnu that RubyGems leaves out.
      STOP = <<~'RUBY'
        local = Gem::Platform.local
        platform =
          if local.os == "darwin" then "#{local.cpu}-darwin"
          elsif local.os == "linux" && local.version.nil? then "#{local}-gnu"
          else local.to_s
          end

        abort <<MESSAGE
        #{NAME} #{VERSION} wasn't installed. This gem is for computers that #{NAME} has no build for, and has no app in it.

        This computer's platform is #{platform}. To list the platforms that #{NAME} has builds for, run this ("ruby" in the list is this gem):

            gem list #{LIST} #{NAME}

        If #{platform} is in the list, run these in your project, whose Gemfile.lock lacks it:

            bundle lock --add-platform #{platform}
            bundle install

        If it isn't, #{NAME} can't be installed on this computer.
        MESSAGE
      RUBY

      # The gem of an app whose gems' +page+ is a Fledge::Packages::GemPage.
      def initialize(page)
        @page = page
      end

      # The name of the gem's file.
      def file_name
        specification.file_name
      end

      # Writes the gem into the folder +to+, working in the folder +work+,
      # and returns its path.
      def write(to:, work:)
        staging = File.join(work, "no-build-gem")
        script = File.join(staging, SCRIPT)
        FileUtils.mkdir_p(File.dirname(script))
        File.binwrite(script, extconf)
        File.chmod(0o644, script)
        RepeatableGem.write(specification, staging, to:)
      end

      private def specification
        @page.specification.tap do |spec|
          spec.extensions = [SCRIPT]
          spec.files = [SCRIPT]
        end
      end

      private def extconf
        spec = specification
        list = ["--remote", "--exact", *("--prerelease" if Gem::Version.new(spec.version).prerelease?)].join(" ")
        "# Written by fledge build: stops the installation of #{spec.name} on a computer it has no build for.\n" \
          "NAME = #{spec.name.dump}\nVERSION = #{spec.version.to_s.dump}\nLIST = #{list.dump}\n\n#{STOP}"
      end
    end
  end
end
