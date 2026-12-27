# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Bundle
    # The gems a lockfile locks that one platform's app ships: each gem the
    # Gemfile's dependencies reach there, in the groups the app sets up and
    # not the gems the Gemfile limits to other platforms, each the build Bundler
    # would choose on that platform's runtime (Bundler::MatchPlatform).
    class Selection # :nodoc:
      # The gem on RubyGems.org that holds the Fledge app.
      FLEDGE = "fledge"

      # A selection from +definition+, of the Gemfile at the path +gemfile+
      # and the lockfile at the path +lockfile+,
      # for +platform+, whose runtime is Ruby +ruby_version+ on the RubyGems
      # platform +target+, setting up +groups+ (symbols). +runs+ answers
      # whether a locked specification's +required_ruby_version+ admits
      # the runtime's Ruby, and is asked only when a gem has a build to
      # fall back to.
      def initialize(definition, gemfile:, lockfile:, platform:, ruby_version:, target:, groups:, runs:)
        @definition = definition
        @gemfile = gemfile
        @lockfile = lockfile
        @platform = platform
        @ruby_version = ruby_version
        @target = target
        @groups = groups
        @runs = runs
      end

      # The locked specifications the app's dependencies reach on the
      # platform, each the one Bundler would choose there.
      def specs
        lookup = @definition.locked_gems.specs.group_by(&:name)
        queue = @definition.dependencies.select { |dependency| ships?(dependency) }
          .map { |dependency| [dependency.name, dependency.force_ruby_platform || false, dependency.groups, nil] } # : Array[[String, bool, Array[Symbol], String?]]
        seen = {} # : Hash[String, bool]
        specs = [] # : Array[Bundler::LazySpecification]
        missing = [] # : Array[String]
        while (name, force_ruby, groups, parent = queue.shift)
          next if seen[name] || name == "bundler"

          seen[name] = true
          refuse_fledge(groups, parent) if name == FLEDGE && from_a_gem_server?(lookup[name])
          spec = best(lookup, name, force_ruby, groups)
          next missing << no_build(name, lookup.fetch(name), groups) unless spec

          specs << spec
          spec.dependencies.each { |dependency| queue << [dependency.name, false, groups, spec.name] unless dependency.type == :development }
        end
        raise Error, missing.join("\n") unless missing.empty?

        specs
      end

      # The groups of +left_out+ that hold a gem Bundler would set up on
      # the platform and that is none of +specs+, those the app gets.
      # A gem that is Fledge's, or needs it, is none, since no app may ship
      # Fledge.
      def lacking(left_out, specs)
        names = specs.map(&:name) << "bundler"
        lacked = @definition.dependencies.select { |dependency| set_up?(dependency) && !names.include?(dependency.name) }
        left_out & (lacked - bringing_fledge).flat_map(&:groups)
      end

      # The groups that would ship Fledge's gem, which an app can't.
      def unshippable
        bringing_fledge.flat_map(&:groups)
      end

      # The Gemfile's lines that would bring Fledge's gem into an app.
      private def bringing_fledge
        lookup = @definition.locked_gems.specs.group_by(&:name)
        @definition.dependencies.select { |dependency| brings_fledge?(lookup, dependency.name) }
      end

      # Whether the gem +name+, or one that any locked build of it needs,
      # however many gems between, is Fledge's from a gem server.
      private def brings_fledge?(lookup, name)
        names = [name]
        names.each do |each|
          return true if each == FLEDGE && from_a_gem_server?(lookup[each])

          needed = lookup.fetch(each, []).flat_map(&:dependencies).map(&:name) # : Array[String]
          names.concat(needed.uniq - names)
        end
        false
      end

      # A gem named fledge from a folder or from git is source, such as
      # Fledge's own checkout, which ships as the Fledge app.
      private def from_a_gem_server?(candidates)
        candidates.to_a.any? { |spec| spec.source.instance_of?(Bundler::Source::Rubygems) }
      end

      # The gem holds an app with its own Ruby, which an app would carry
      # and never run. Leaving it out in silence would leave the app's
      # Bundler looking for a gem that its Gemfile asks for.
      private def refuse_fledge(groups, parent)
        culprit = parent ? "#{parent}, which the app ships, depends on fledge" : "#{@gemfile} lists fledge in a group the app ships (#{(groups & @groups).join(', ')})"
        raise Error, "#{culprit}, and the app would carry a second Ruby and all of Fledge, more than 100 MB that its program never runs. " \
          "#{parent ? 'Take that dependency out of the app, and build again.' : keep_out(groups)} For an app that builds apps, write build-tools in fledge.kdl."
      end

      # What takes fledge, of +groups+, out of the app. A group other than
      # the default one ships because Bundler's with or only setting lists
      # it.
      private def keep_out(groups)
        return "Move gem \"fledge\" to a group that doesn't ship, such as development, and build again." if groups.include?(:default)

        "Take #{(groups & @groups).join(' and ')} out of Bundler's with or only setting, and build again."
      end

      # The build of +name+ Bundler would set up: the best match for the
      # target's platform, or, when its +required_ruby_version+ excludes
      # the runtime's Ruby (as sqlite3 2.10.2's precompiled builds exclude
      # Ruby 4.1), the gem's source build, which Fledge compiles. With no
      # build that admits the runtime's Ruby, the best match stays, and
      # Fledge::AppGems names it, as a frozen Bundler would fail on it.
      #
      # A frozen Bundler 4.0.20 materializes a locked build against its
      # source's specifications, which carry +required_ruby_version+
      # (Bundler::MatchMetadata#matches_current_ruby?,
      # <tt>bundler/match_metadata.rb</tt>, lines 9 to 11), and skips one
      # that does not match: Bundler::LazySpecification#choose_compatible
      # (<tt>bundler/lazy_specification.rb</tt>, lines 236 to 250) finds
      # none, so #materialize_for_installation (lines 137 to 152) tries
      # each of #candidate_platforms (lines 203 to 206), the local
      # platform and then +ruby+, "since it requires compilation, but
      # works when precompiled gems are incompatible", and with none
      # compatible keeps the locked platform's build
      # (#frozen_bundle_fallback, lines 211 to 216). The lockfile does not
      # record +required_ruby_version+, so +runs+ reads it from the build's
      # <tt>.gem</tt>.
      #--
      # SPDX-SnippetBegin
      # SPDX-License-Identifier: MIT
      # SPDX-SnippetCopyrightText: 2010-2019 André Arko, 2009 Engine Yard
      # SPDX-SnippetComment: Bundler::LazySpecification#find_compatible_platform_spec,
      #   #candidate_platforms, and #frozen_bundle_fallback, adapted from
      #   bundler/lazy_specification.rb at Bundler 4.0.20 (lines 192 to 216),
      #   with the runtime's platform as Bundler's local one.
      #++
      private def best(lookup, name, force_ruby, groups)
        candidates = lookup[name] or raise Error, "#{@lockfile} locks no #{name}. Run fledge bundle lock, then build again."
        force_ruby ||= @platform.force_ruby_platform?
        builds = [@target, Gem::Platform::RUBY].uniq.map do |platform|
          Bundler::MatchPlatform.select_best_platform_match(candidates, platform, force_ruby:)
        end
        locked = builds.first.first or return
        choices = builds.flatten.uniq
        return locked if choices.one?

        choices.find { |spec| @runs.call(spec) } || locked
      end
      #--
      # SPDX-SnippetEnd
      #++

      # Why a gem has no build, saying what to run. A gem of the Gemfile's groups other
      # than the default, +groups+, ships because Bundler's +with+ or
      # +only+ setting lists one of them, so it can be left out by taking
      # them out of that setting.
      private def no_build(name, candidates, groups)
        unless groups.include?(:default)
          advice = " If the app never needs it, take #{groups.join(' and ')} out of Bundler's with or only setting, then build again."
        end
        "#{@lockfile} locks no build of #{name} for #{@platform}, only for " \
          "#{candidates.map { |spec| spec.platform.to_s }.sort.join(', ')}. If #{name} has one, run fledge bundle lock " \
          "--add-platform #{@platform.lockfile_names.first}, then build again.#{advice}"
      end

      # Whether the dependency is one Bundler sets up on the platform, in
      # one of the groups the app sets up.
      private def ships?(dependency)
        (dependency.groups & @groups).any? && set_up?(dependency)
      end

      # Whether Bundler sets up the dependency on the platform, when it
      # sets up its group.
      private def set_up?(dependency)
        return false unless dependency.should_include && dependency.current_env?

        dependency.platforms.empty? || dependency.platforms.any? { |name| on_platform?(name.to_s) }
      end

      # Whether a Gemfile's <tt>platforms:</tt> name holds on the platform,
      # as Bundler::CurrentRuby answers it on that platform's runtime, a
      # CRuby: +windows+ (and its old names +mswin+, +mingw+, and
      # +x64_mingw+) on Windows, +ruby+ and +mri+ everywhere else, never
      # +jruby+ or +truffleruby+, each with an optional Ruby version, such
      # as +mri_40+.
      private def on_platform?(name)
        base, digits = name.match(/\A(.+?)(?:_(\d+))?\z/)&.captures
        holds = case base
                when "windows", "mswin", "mswin64", "mingw", "x64_mingw" then @platform.windows?
                when "ruby", "mri" then !@platform.windows?
                else false
        end
        holds && (digits.nil? || @ruby_version.start_with?("#{digits.to_s.chars.join('.')}."))
      end
    end
  end
end
