# frozen_string_literal: true

require_relative "../gem_dependencies"
require_relative "../git_package"

module Fledge
  class AppAround
    # Takes a Fledge::NativeBuild's place for a Fledge that is in an app: it
    # hands out the gems that were compiled for the app, and has the rest
    # compiled.
    class Compiler # :nodoc:
      # Takes the gems of +kept+, a VendoredGems::Desktop of the Gems of +app+
      # (an AppAround), and the others from +native+, a Fledge::NativeBuild,
      # with the repositories of +git+, a Fledge::GitCheckout. Says on +log+
      # which gems those are, and why.
      def initialize(app, kept:, native:, git:, log:)
        @app = app
        @kept = kept
        @native = native
        @git = git
        @log = log
      end

      # The Fledge::Platform it compiles for.
      def platform
        @native.platform
      end

      # +packages+ with each of +only+ that has an extension compiled, as
      # Fledge::NativeBuild#call gives them.
      #
      # It says what differs before anything compiles, since a computer with no
      # compiler ends the build there.
      def call(packages, build_args:, only: packages.keys)
        kept = @kept.compiled(packages, build_args:, only:)
        @kept.notes.each { |note| @log.puts note }
        lacking = only.select { |gem| packages.fetch(gem).extensions? } - kept.keys
        return packages.merge(kept) if lacking.empty?

        @native.call(whole(packages, lacking), build_args:, only: lacking).merge(kept)
      end

      # +packages+ with a checkout from git in place of the app's for each
      # repository that has a gem to compile. The app has only a gem's folder of
      # a repository, with what its build left there, and a build may need any
      # file of the repository. A build has one checkout of a repository, so all
      # of its gems take that one.
      private def whole(packages, lacking)
        compiling = lacking.to_h { |gem| [gem, packages.fetch(gem)] }
        needed = GemDependencies.of(compiling.values.flat_map { |package| package.spec.dependencies.map(&:name) }, packages)
        repositories = compiling.merge(needed).filter_map { |gem, package| gem.scope if gem.is_a?(GitGem) && package.extensions? }
        packages.to_h do |gem, package|
          [gem, (gem.is_a?(GitGem) && repositories.include?(gem.scope) && @app.checkout(gem)) ? GitPackage.new(gem, @git.checkout(gem)) : package]
        end
      end
    end
  end
end
