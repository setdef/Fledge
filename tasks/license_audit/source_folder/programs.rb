# frozen_string_literal: true

require_relative "../source_folder"

class LicenseAudit
  class SourceFolder
    # The source of Fledge's launcher and bin/ruby, and how to link them
    # again.
    class Programs < SourceFolder
      def name = "fledge-programs"

      private def title = @entry.fetch("name")

      # Fledge's own source, which no pin names: the folder of the repository
      # the entry's own_source names, with Fledge's license and Ruby's.
      private def add_source(folder)
        own = @entry.fetch("own_source")
        FileUtils.cp_r(File.join(ROOT, own), File.join(folder, File.basename(own)))
        FileUtils.cp(File.join(ROOT, "LICENSE"), folder)
        FileUtils.cp(Dir.glob(File.join(Notices::NOTICES, "ruby", "*")), folder)
      end

      # How Fledge's launcher and bin/ruby were built, which is how to link
      # them again with another glibc (LGPL-2.1, section 6(a)).
      private def instructions
        require_relative "../../runtime_builder"
        launcher = RuntimeBuilder::OutfitLinux::LAUNCHER_FILES.join(" ")
        ruby = RuntimeBuilder::OutfitLinux::RUBY_FILES.join(" ")
        "#{launcher} #{ruby}".split.each { |file| here("launcher/#{file}") }
        compile = [*RuntimeBuilder::WARNINGS, *RuntimeBuilder::Hardening::COMPILE.fetch(:glibc)].join(" ")
        link = RuntimeBuilder::Hardening::LINK.fetch(:glibc).join(" ")
        <<~BUILD
          The launcher and bin/ruby in Fledge's #{platform} opt-in runtime are programs Fledge
          compiled from the files of #{here('launcher/')} in this folder, which are the
          files of runtime/launcher/ at Fledge commit #{commit}
          (https://github.com/setdef/Fledge/tree/#{commit}), with the GCC of the
          manylinux_2_28 image that runtime/sources.yml pins, and glibc 2.28.
          Each holds glibc's start code, sysdeps/aarch64/start.S, linked in by
          GCC, which is under the GNU Lesser General Public License, version 2.1
          (or later), and which glibc 2.28's source, in ../../outfit/sources/glibc/,
          holds. This says how to link the programs again with another glibc.
          The BUILD.txt there is Outfit's, and its paths start at the folder of
          Outfit's ruby: where it says notices/sources/, read
          ../../outfit/sources/, which is notices/outfit/sources/ in a runtime or
          an app, and outfit/sources/ in the source bundle.

          With RUBY the runtime's own folder, whose include/ has Ruby's headers
          (ARCH is the folder of them that holds ruby/config.h), and LIBRUBY the
          file name of the library in RUBY/lib, which Ruby's LIBRUBY_SONAME names,
          compile each file in launcher/ with

            cc -std=gnu11 -O2 #{compile} -isystem ARCH -isystem RUBY/include/ruby-* -I launcher FLAGS -c FILE -o FILE.o

          where FLAGS is -DFLEDGE_LIBRUBY=\\"LIBRUBY\\" for the launcher's files and none
          for bin/ruby's, and link them against the glibc you want with

            launcher:  cc #{launcher.split.map { |file| file.sub('.c', '.o') }.join(' ')} #{link} -static-libgcc -ldl -o launcher
            bin/ruby:  cc #{ruby.split.map { |file| file.sub('.c', '.o') }.join(' ')} #{link} -static-libgcc -LRUBY/lib -Wl,-rpath-link,RUBY/lib -lruby -ldl -Wl,--disable-new-dtags,-rpath,'$ORIGIN/../lib' -o bin/ruby

          and then strip --strip-unneeded each. Put them in the runtime, or in the
          app, in place of the programs they replace.

          The launcher's own files are Fledge's, under the MIT License, in this
          folder's #{here('LICENSE')}; its rb_main, and bin/ruby, are Ruby's main.c with
          Fledge's code in it, under Ruby's license, in #{here('COPYING')} and #{here('BSDL')} here.
        BUILD
      end
    end
  end
end
