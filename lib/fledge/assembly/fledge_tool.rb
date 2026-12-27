# frozen_string_literal: true

require "rubygems"
require_relative "../entry"
require_relative "../error"
require_relative "../license_policy"
require_relative "../version"

module Fledge
  class Assembly
    # Fledge, as an app built with +build-tools+ holds it, in its
    # <tt>tools/fledge</tt> folder: a copy of the launcher, whose
    # <tt>fledge.cfg</tt> has it run on the app's Ruby (launcher.h,
    # FLEDGE_OUTER_RUBY), and an app folder with the Fledge that runs the
    # build and its gems, compiled extensions among them. A RubyGems home
    # of those gems alone, so that the copy activates them, and copies
    # itself, as an installed Fledge does.
    class FledgeTool # :nodoc:
      # The tool's folder in the app's tools folder, and its program's
      # name.
      NAME = "fledge"

      # The files and folders of Fledge's that it reads when it runs.
      OWN = %w[lib exe docs/reference/fledge.usage.kdl].freeze

      # The notices of the Rust code compiled into Fledge's gems, which
      # Fledge's app has (tasks/fledge_app.rb) and no gem of Fledge's
      # does.
      NOTICES = "NOTICES.txt"

      # The names of a license or notice at a gem's top, or of a folder
      # of them.
      LEGAL = /(?:licen[sc]es?|copying|notices?|unlicense|bsdl)(?:\W.*)?\z/i

      # What building an extension leaves beside it, which names the
      # folders of the computer that built it.
      BUILD_LOGS = %w[gem.build_complete gem_make.out mkmf.log].freeze

      # The program the launcher starts, which activates the copy's
      # Fledge.
      PROGRAM = <<~RUBY
        # fledge build wrote this: Fledge, on the Ruby of the app around it.
        Gem.use_paths(Gem.dir, [__dir__, *Gem.path])
        gem "fledge", "= #{VERSION}"
        load Gem.loaded_specs.fetch("fledge").bin_file("fledge")
      RUBY

      # What an app without +build-tools+ holds of Fledge: nothing.
      class Absent # :nodoc:
        def files
          [] # : Array[Entry]
        end

        def entries(launcher:, program:)
          files
        end
      end

      # Fledge from the folder +root+, the running Fledge's by default,
      # with its gems, those of +specs+ it depends on, which were compiled
      # for a Ruby of the version +api+ (Gem.ruby_api_version).
      def initialize(root = File.expand_path("../../..", __dir__.to_s), specs: Gem.loaded_specs, api: Gem.ruby_api_version)
        @api = api
        @root = root
        @specs = specs
      end

      # Raises Fledge::Error when this Fledge can't be put in an app.
      def check
        unless File.file?(File.join(@root, NOTICES))
          raise Error, "build-tools puts Fledge in the app, and #{@root} has no #{NOTICES}, the notices of the Rust code compiled into Fledge's gems, " \
            "which no app may be without. Build with Fledge's app, from its release."
        end

        refused = gems.reject { |spec| LicensePolicy.ruling(LicensePolicy.gem_license(spec.licenses)) == :both }
        return if refused.empty?

        raise Error, "build-tools puts Fledge in the app, with its gems, and Outfit doesn't rule the license of #{refused.map(&:full_name).join(', ')} \"both\", " \
          "so no app may hold it. This is a fault in Fledge: report it at https://github.com/setdef/Fledge/issues."
      end

      # Raises Fledge::Error when this Fledge couldn't start on +choice+, the
      # release of Outfit's (a Fledge::RubyChoice) that the app's ruby is
      # from, whose version for extensions is +library+: a preview or a
      # development build of Ruby loads no extension that was compiled for
      # another version.
      def check_ruby(library, choice)
        return if library == @api

        raise Error, "build-tools puts Fledge in the app, and Fledge's gems, compiled for Ruby #{@api}, don't load on #{choice}, whose version for extensions is #{library}. " \
          "In fledge.kdl, take build-tools out, or in place of #{choice.node} choose a release whose version for extensions is #{@api}, as a release of Ruby has and a preview hasn't."
      end

      # The entries of the tool's gems, with paths relative to the app's
      # folder.
      def files
        @files ||= begin
          check
          gems.flat_map { |spec| gem_entries(spec) }.uniq(&:path)
        end
      end

      # The entries of the whole tool: a copy of the launcher at
      # +launcher+ named +program+, its <tt>fledge.cfg</tt>, and #files.
      def entries(launcher:, program:)
        [
          entry(program, File.binread(launcher), mode: 0o755),
          entry(CONFIG, "# Written by fledge build: Fledge, on the Ruby of the app around it.\nentry = main.rb\nruby = ../..\n"),
          entry("app/main.rb", PROGRAM),
          *files,
        ]
      end

      private def entry(path, content, mode: 0o644)
        Entry.file("#{TOOLS}/#{NAME}/#{path}", content, mode:)
      end

      # Fledge's gem and each gem it depends on.
      private def gems
        @gems ||= with_dependencies(NAME, {}).values
      end

      # +found+, gems by name, with the gem +name+ and each it depends on.
      private def with_dependencies(name, found)
        return found if found.key?(name)

        spec = @specs.fetch(name) do
          raise Error, "build-tools puts Fledge in the app, with its gems, and the gem #{name} isn't activated. Build with Fledge's app, from its release."
        end
        found[name] = spec
        spec.runtime_dependencies.each { |dependency| with_dependencies(dependency.name, found) }
        found
      end

      # The entries of the gem +spec+ in the tool's RubyGems home: its
      # specification, its libraries and executables, and its licenses.
      private def gem_entries(spec)
        full_name = "#{spec.name}-#{spec.version}"
        folder = "app/gems/#{full_name}"
        root, libraries, own = source(spec)
        [
          entry("app/specifications/#{full_name}.gemspec", specification(spec)),
          *libraries.flat_map { |library| copies(library, "#{folder}/lib") },
          *[*own, *Dir.children(root).grep(LEGAL)].flat_map { |path| copies(File.join(root, path), "#{folder}/#{path}") },
        ]
      end

      # Where the files of the gem +spec+ are: its folder, the folders of
      # its libraries, and its other files that it reads when it runs. A gem
      # that Bundler takes from a folder has its compiled files in lib alone,
      # though RubyGems gives an extensions folder for it too.
      private def source(spec)
        return [@root, [], OWN] if spec.name == NAME

        libraries = spec.full_require_paths.select { |path| File.directory?(path) }
        [spec.full_gem_path, libraries, spec.executables.map { |name| "#{spec.bindir}/#{name}" }]
      end

      # The entries at +path+, a file or a folder, put at +to+ in the
      # tool.
      private def copies(path, to)
        return [entry(to, File.binread(path), mode: File.executable?(path) ? 0o755 : 0o644)] unless File.directory?(path)

        Entry.walk(path) { |_, full| built_with?(full) }.map { |found| found.with(path: "#{TOOLS}/#{NAME}/#{to}/#{found.path}") }
      end

      private def built_with?(path)
        BUILD_LOGS.include?(File.basename(path)) || path.end_with?(".dSYM")
      end

      # The specification of the copy of the gem +spec+, whose compiled
      # files are in its library, with nothing left to build, and whose
      # dependencies are the copies.
      private def specification(spec)
        Gem::Specification.new do |copy|
          copy.name = spec.name
          copy.version = spec.version
          copy.date = spec.date
          copy.summary = spec.summary
          copy.authors = spec.authors
          copy.licenses = spec.licenses
          copy.bindir = spec.bindir
          copy.executables = spec.executables
          spec.runtime_dependencies.each { |dependency| copy.add_dependency(dependency.name, "= #{@specs.fetch(dependency.name).version}") }
        end.to_ruby
      end
    end
  end
end
