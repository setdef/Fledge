# frozen_string_literal: true

require_relative "../binary"
require_relative "../config/macos"

module Fledge
  class NativeBuild
    # What a compiled file needs of the system it runs on beyond what the
    # runtime needs: a newer macOS, a newer glibc, or a newer libstdc++, which a compiler
    # targets when it builds on a newer computer. A file for another
    # processor than the platform's (Binary#for?), which a build may leave
    # beside its own as a gem for every platform carries one for each,
    # never loads in the app, so its needs are nothing.
    #
    # On macOS that is a problem, whether Fledge compiled the file or a gem
    # came with it: the app would stop on the systems it promises, unless
    # the project says the app needs that macOS too (Config::Macos). Fledge
    # compiles for the oldest macOS the app runs on
    # (MACOSX_DEPLOYMENT_TARGET), so a file it compiled that needs a newer
    # one was built against that on purpose. On Linux it is a warning: a file
    # needs the glibc it was compiled with or a newer one, as glibc's
    # symbol versions make it, so the app needs this computer's glibc,
    # which a Linux with an older one would not have; the app's
    # <tt>.deb</tt> says so (Fledge::Deb), and building on an older
    # system lowers it. A file also needs the libstdc++ symbol versions
    # (GLIBCXX, CXXABI) of the symbols it uses, which the code and the
    # compiler decide, so a build on AlmaLinux 8 with a gcc-toolset
    # compiler lowers them. The app records no need for them, so the
    # warning says only that a Linux with the runtime's oldest glibc may
    # lack them (Fledge::LinuxFloor#libstdcxx).
    module Floors # :nodoc:
      # The problems of +gem+'s compiled +entries+ on +platform+, one per
      # file for its processor that needs a newer macOS than the app's
      # oldest, as Fledge::Binary reads them. For +came_with+ files, which
      # the gem came with and Fledge did not compile, the problem says so,
      # and what the developer can do about such a file.
      def self.problems(gem, entries, platform, came_with: false)
        floor = platform.macos_minimum
        return [] unless floor

        advice = came_with ? came_with_macos_advice(floor) : compiled_macos_advice(floor)
        needing(:macho, entries, platform, &:macos_minimum).filter_map do |path, found|
          next unless newer?(found, floor)

          "#{gem}'s #{path} needs macOS #{found}, and the app for #{platform} runs on macOS #{floor} and later. To have the app " \
            "need macOS #{found}, write #{Config::Macos.line(found)} in fledge.kdl. #{advice}"
        end
      end

      # The warnings about +gem+'s compiled +entries+ on +platform+, one
      # per file for its processor that needs a newer glibc than +floor+'s
      # (Fledge::LinuxFloor), which the app then needs, and one per file that
      # needs a newer libstdc++ than every Linux of that floor has, which
      # the app may not load there; none for a platform without one, whose
      # +floor+ is +nil+. A file whose bytes
      # an earlier one has is one file to the app (a build installs an
      # extension into the gem's require path, and RubyGems keeps a copy
      # in the extensions folder: Fledge::CompiledGem), so it warns once,
      # at the first path. For +precompiled+ files, which a gem's authors
      # compiled and Fledge did not, the warning says so and what lowers
      # the need: a build of the gem against an older glibc or libstdc++. For
      # files that the app named +holder+ has, it says who can lower it.
      def self.warnings(gem, entries, platform, floor:, precompiled: false, holder: nil)
        return [] unless floor

        entries = entries.uniq { |entry| (entry.type == :file) ? entry.content.to_s : entry.path }
        glibc_warnings(gem, entries, platform, floor, glibc_advice(floor, precompiled, holder)) +
          libstdcxx_warnings(gem, entries, platform, floor, libstdcxx_advice(floor, precompiled, holder))
      end

      # The glibc an app for +platform+ needs whose own files, beside its
      # runtime's, are +entries+: the newest any of their files for its
      # processor needs, as auditwheel reads a wheel's
      # (Binary#glibc_minimum), and at least +floor+, the runtime's
      # (Fledge::LinuxFloor#glibc), since the runtime's build holds its
      # files to that. +nil+ for a platform without glibc. Only +entries+
      # that are ELF files are read, so for an app with none this reads
      # nothing and needs no tool.
      def self.glibc(entries, platform, floor:)
        return nil unless floor

        needed = needing(:elf, entries, platform, &:glibc_minimum).map(&:last)
        [floor, *needed].max_by { |version| Gem::Version.new(version) }
      end

      private_class_method def self.glibc_warnings(gem, entries, platform, floor, advice)
        needing(:elf, entries, platform, &:glibc_minimum).filter_map do |path, found|
          next unless newer?(found, floor.glibc)

          "#{gem}'s #{path} needs glibc #{found}, so the app for #{platform} runs only on Linux with glibc #{found} or newer, " \
            "where Fledge's runtime runs on glibc #{floor.glibc} and later. #{advice}"
        end
      end

      # One warning for each file whose GLIBCXX or CXXABI symbol versions
      # are newer than +floor+'s, naming each family
      # that is. Unlike glibc, no tool or app records what the app then
      # needs, so the warning says only what may fail.
      private_class_method def self.libstdcxx_warnings(gem, entries, platform, floor, advice)
        allowed = floor.libstdcxx
        newer = allowed.map do |family, version|
          needing(:elf, entries, platform) { |binary| binary.symbol_versions[family] }.select { |_, found| newer?(found, version) }
            .to_h { |path, found| [path, "#{family}_#{found}"] }
        end
        paths = newer.flat_map(&:keys).uniq
        paths.map do |path|
          needs = newer.filter_map { |found| found[path] }.join(" and ")
          "#{gem}'s #{path} needs #{needs} of libstdc++, so the app for #{platform} may not start on a Linux with glibc #{floor.glibc}, " \
            "the oldest Fledge's runtime runs on, where libstdc++ may have no newer than #{allowed.map { |family, version| "#{family}_#{version}" }.join(' and ')}. #{advice}"
        end
      end

      # What to do instead about a file Fledge compiled for a newer macOS.
      private_class_method def self.compiled_macos_advice(floor)
        "Otherwise compile the gem with MACOSX_DEPLOYMENT_TARGET=#{floor}, which Fledge sets, so check its extconf.rb does not override it."
      end

      # What to do instead about a file its gem came with.
      private_class_method def self.came_with_macos_advice(floor)
        "Otherwise, since the gem came with this file, use a version of the gem whose file runs on macOS #{floor}, or, for a gem " \
          "published compiled, have Bundler compile it from its source, with force_ruby_platform: true on its line in the Gemfile."
      end

      # What lowers the glibc a file needs: one that the app named +holder+
      # has, one that is +precompiled+, or else one that Fledge compiled.
      private_class_method def self.glibc_advice(floor, precompiled, holder)
        return "#{holder} has the file so. Whoever builds #{holder} can lower that, on a Linux with an older glibc, such as #{floor.distribution}." if holder

        precompiled ? precompiled_advice(floor) : compiled_advice(floor)
      end

      # What lowers the glibc a file Fledge compiled needs.
      private_class_method def self.compiled_advice(floor)
        "Fledge compiled it on this computer, and a compiled file needs the glibc it was compiled with or a newer one: " \
          "build the app on a Linux with an older glibc, such as #{floor.distribution}, to lower that."
      end

      # What lowers the glibc a file its gem's authors compiled needs.
      private_class_method def self.precompiled_advice(floor)
        "The gem arrived compiled, and a compiled file needs the glibc it was compiled with or a newer one: use a " \
          "build of the gem for an older glibc if it has one, or have Bundler compile it from its source, with " \
          "force_ruby_platform: true on its line in the Gemfile, on a Linux with an older glibc, such as #{floor.distribution}."
      end

      # What lowers the libstdc++ a file needs.
      private_class_method def self.libstdcxx_advice(floor, precompiled, holder)
        return "#{holder} has the file so. Whoever builds #{holder} can lower that, on #{floor.distribution} with its #{floor.compiler}." if holder

        where = "on #{floor.distribution} with its #{floor.compiler}, to lower that."
        return "Fledge compiled it on this computer: build the app #{where}" unless precompiled

        "The gem arrived compiled: have Bundler compile it from its source, with force_ruby_platform: true on its line in the Gemfile, #{where}"
      end

      # Each of +entries+ of +format+ for the platform's processor, by
      # path, with the version of the system it needs that the block
      # reads from its Binary, when it names one.
      private_class_method def self.needing(format, entries, platform)
        files = entries.filter_map do |entry|
          content = entry.content.to_s
          [entry.path, content] if entry.type == :file && Binary.format_of(content.byteslice(0, 8).to_s) == format
        end
        Binary.parse(files.to_h).filter_map do |path, binary|
          found = yield(binary) if binary.for?(platform.cpu)
          [path, found] if found
        end
      end

      private_class_method def self.newer?(found, floor)
        Gem::Version.new(found) > Gem::Version.new(floor)
      end
    end
  end
end
