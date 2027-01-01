# frozen_string_literal: true

module Fledge
  class Linkage
    class Refusals # :nodoc:
      def initialize(os)
        @os = os
      end

      def unprovided(label, path, libraries)
        them = libraries.one? ? "it" : "them"
        problem = "#{label}'s #{path} needs #{list(libraries)}, which neither #{@os}, nor Fledge's runtime, nor the gem itself provides, so " \
          "the app could not load #{them} on another computer. Build the gem so that it carries " \
          "#{libraries.one? ? 'the library' : 'the libraries'}, or links #{them} statically"
        case Binary::LOADED_BY.fetch(@os)
        when :elf
          "#{problem}, or, when every computer the app goes to has #{them} from its Linux distribution, list " \
            "#{them} in fledge.kdl as linux { system-libraries #{libraries.map(&:inspect).join(' ')} }."
        when :macho
          "#{problem}, or, if you may distribute #{them}, list #{them} in fledge.kdl as " \
            "#{Config::AdditionalLicenseObligations.block("libraries #{libraries.map { |library| File.basename(library).inspect }.join(' ')}")} to have the app ship " \
            "#{them} from this computer."
        else "#{problem}."
        end
      end

      def built_for_glibc(label, path, library)
        "#{label}'s #{path} needs #{library}, of glibc, so it was built for Linux with glibc, and could not load on Linux with " \
          "musl, which has no glibc. Use a build of the gem for musl Linux, or, if the gem's source compiles here, have Bundler " \
          "install the gem from its source, with force_ruby_platform: true on its line in the Gemfile."
      end

      def android(label, path, libraries)
        them = libraries.one? ? "it" : "them"
        "#{label}'s #{path} needs #{list(libraries)}, which neither Android, nor Fledge's runtime, nor the app's own native " \
          "libraries provide, so the app could not load #{them} on a phone. Build the gem so that it carries " \
          "#{libraries.one? ? 'the library' : 'the libraries'}, or links #{them} statically."
      end

      def android_host(label, path, libraries)
        them = libraries.one? ? "it" : "them"
        android(label, path, libraries).delete_suffix(".") + ", or, when the app's host adds #{them} through " \
          "its own Gradle dependencies, list #{them} in fledge.kdl as android { host-libraries #{libraries.map(&:inspect).join(' ')} }."
      end

      def visual_c(label, path, libraries)
        "#{label}'s #{path} needs #{list(libraries)}, of Microsoft's Visual C++ runtime, which Windows does not include, so the app could " \
          "not load #{libraries.one? ? 'it' : 'them'} on a computer without the Visual C++ Redistributable. Write " \
          "#{Config::AdditionalLicenseObligations::BLOCK_VISUAL_C} in fledge.kdl to copy the runtime from this computer into the app, under the " \
          "Microsoft Software License Terms for licensed Visual Studio users, which are yours to read and comply with, or windows { visual-c-runtime central } if every computer the " \
          "app goes to has the Redistributable; or use a build of the gem that links the runtime statically (/MT)."
      end

      def gcc(label, path, libraries)
        "#{gcc_need(label, path, libraries)} The gem arrived compiled: have fledge build compile it from its source, which links " \
          "GCC's runtime into it, with force_ruby_platform: true on its line in the Gemfile."
      end

      def gcc_compiled(label, path, libraries)
        "#{gcc_need(label, path, libraries)} fledge build puts GCC's static libraries in the folder where a build that mkmf writes " \
          "looks first, RbConfig::CONFIG[\"libdir\"], and this gem's build doesn't look there: have its link search that folder, or " \
          "link GCC's runtime statically."
      end

      def unreached(label, path, found)
        searched = found.first.searched
        them = found.one? ? "it" : "them"
        "#{label}'s #{path} needs #{list(found.map(&:library))}, which the gem carries at #{found.flat_map(&:copies).join(', ')}, but " \
          "none of the run paths dyld would search for #{them} (#{searched.empty? ? 'it has none' : searched.join(', ')}) " \
          "leads there, so the app could not load #{them} on another computer.#{took_out(found.flat_map(&:removed).uniq)} Give the file a run " \
          "path that does, such as #{list(found.map { |entry| loader_path(path, entry.folder) }.uniq)} (install_name_tool -add_rpath), or " \
          "build the gem so that it has one."
      end

      def unplaced(label, path, found)
        many = found.size > 1
        carried = found.map { |entry| "#{File.basename(entry.library)} at #{entry.copies.join(', ')}" }
        "#{label}'s #{path} needs #{list(found.map(&:library))}, which #{many ? 'are' : 'is'} not there: the gem carries " \
          "#{list(carried)}, so the app could not load #{many ? 'them' : 'it'} on another computer. Build the gem so that the file names " \
          "#{many ? 'them' : 'the library'} where #{many ? 'they are' : 'it is'}, such as " \
          "#{list(found.map { |entry| loader_path(path, entry.copies.first.to_s) })}."
      end

      private def gcc_need(label, path, libraries)
        "#{label}'s #{path} needs #{list(libraries)}, of GCC's C++ runtime, which MSYS2 has and neither Windows nor Fledge's runtime " \
          "does, so the app could not load #{libraries.one? ? 'it' : 'them'} on another computer."
      end

      # The sentence that says Fledge took +removed+ out of a file's run
      # paths, or none: each leads to a folder that is not relative to the
      # file, so it leads somewhere else on every computer the app goes to.
      private def took_out(removed)
        return "" if removed.empty?

        " Fledge took #{list(removed)} out of its run paths, because a run path that isn't relative to the file (@loader_path) leads " \
          "to a different folder on each computer the app goes to."
      end

      # +target+, a path in the gem's folder, as the file at +path+ reaches
      # it from <tt>@loader_path</tt>.
      private def loader_path(path, target)
        relative = Pathname(target).relative_path_from(Pathname(File.dirname(path))).to_s
        (relative == ".") ? "@loader_path" : "@loader_path/#{relative}"
      end

      # "a", "a and b", or "a, b, and c".
      private def list(names)
        return names.first.to_s if names.one?

        (names.size == 2) ? names.join(" and ") : "#{names.first(names.size - 1).join(', ')}, and #{names.last}"
      end
    end
  end
end
