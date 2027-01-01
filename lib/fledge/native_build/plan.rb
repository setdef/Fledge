# frozen_string_literal: true

require_relative "../error"
require_relative "../gem_package"
require_relative "../git_package"
require_relative "../path_package"

module Fledge
  class NativeBuild
    # What the Ruby that compiles does for one app (SCRIPT): a job for each
    # gem to install or build, in order.
    class Plan # :nodoc:
      # A plan to compile +wanted+, those of +packages+ (by gem) with an
      # extension to compile, into the gem folder +home+, with the options
      # that +build_args+ has by a gem's name.
      def initialize(packages, wanted:, home:, build_args:)
        @packages = packages
        @wanted = wanted
        @home = home
        @build_args = build_args
      end

      # Each gem's job, by gem, in the order to do them. Copies the folder of
      # each gem from git or a folder into the gem folder.
      def jobs
        needed = order.flat_map { |gem| @packages.fetch(gem).spec.dependencies.map(&:name) }
        order.to_h { |gem| [gem, job(gem, needed: needed.include?(gem.name))] }
      end

      # The package of each gem that gets compiled, by gem: the wanted ones, and
      # those with an extension that one of them needs.
      def compiled
        order.to_h { |gem| [gem, @packages.fetch(gem)] }.select { |_, package| package.extensions? }
      end

      # The gems to install for the build, each after the gems it depends on:
      # every gem with an extension, and the gems that any of them needs,
      # which its extconf.rb may require (rb_sys, or
      # mini_portile2). A gem with an extension also needs the development
      # dependencies the lockfile locks, which gem install --development
      # installs first and which its extconf.rb may activate (Lota's activates
      # Rice, whose headers it compiles against).
      private def order
        @order ||= begin
          by_name = @packages.keys.to_h { |gem| [gem.name, gem] }
          order = [] # : Array[locked_gem]
          seen = [] # : Array[locked_gem]
          visit = lambda do |gem|
            next if seen.include?(gem)

            seen << gem
            spec = @packages.fetch(gem).spec
            needs = @wanted.key?(gem) ? spec.dependencies : spec.runtime_dependencies
            needs.each { |dependency| by_name[dependency.name]&.then { |needed| visit.call(needed) } }
            order << gem
          end
          @wanted.each_key { |gem| visit.call(gem) }
          order
        end
      end

      # The job for +gem+. +needed+ is whether another gem of the plan
      # depends on it.
      private def job(gem, needed:)
        package = @packages.fetch(gem)
        planned = case package
        when GemPackage then { "gem" => package.path }
        when GitPackage, PathPackage then folder_job(package, needed:)
        else raise Error, "#{gem} is neither a gem from a gem server nor one from git"
        end
        planned.merge("build_args" => @build_args.fetch(gem.name, []))
      end

      # The job for a gem from git or a folder, in a copy of its folder. The
      # gems of one repository share a copy.
      private def folder_job(package, needed:)
        checkout = File.join(@home, "bundler", "gems", package.scope)
        package.copy_to(checkout) unless package.is_a?(GitPackage) && File.directory?(checkout)
        {
          "gemspec" => File.join(checkout, package.gemspec),
          "scope" => package.scope,
          "extensions" => package.extensions?,
          "needed" => (installed(package.spec) if needed),
        }
      end

      # The name and specification under which RubyGems finds the gem of
      # +spec+ once it is built, with nothing left to build.
      private def installed(spec)
        copy = spec.dup
        copy.extensions = []
        { "name" => spec.full_name, "specification" => copy.to_ruby }
      end
    end
  end
end
