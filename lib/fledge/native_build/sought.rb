# frozen_string_literal: true

module Fledge
  class NativeBuild
    # The libraries that a gem's extconf.rb looked for as it was compiled for
    # another platform, by their names, their headers, or their packages of
    # pkg-config, from the +lines+ that TargetRuby's code wrote, and what is
    # said of those it didn't find.
    #
    # A build on the target may find more: whatever its developer installed
    # there. This computer's libraries can't stand in for them, so a build
    # for another platform finds only what the target's runtime and its
    # compiler have, and a gem that can do without a library compiles
    # without it and says nothing. So Fledge does.
    class Sought # :nodoc:
      # A line that TargetRuby's code wrote.
      ANSWER = /\A(found|missed) (library|header|package) (.+)/

      # The folders of headers that a system has, and no library.
      SYSTEMS = %r{\A(?:arpa|asm|bits|libkern|linux|mach|machine|net|netinet|os|sys)/}

      # The headers beside them that one system has and another lacks, of
      # Windows, the BSDs and macOS, Solaris, POSIX, glibc, and the processors.
      # A gem looks for one to learn which system it is on, and nothing that
      # anyone could install would have it be found.
      OTHERS = %w[
        aio.h
        alloca.h
        arm_neon.h
        byteswap.h
        cpuid.h
        crt_externs.h
        direct.h
        dlfcn.h
        elf.h
        emmintrin.h
        endian.h
        execinfo.h
        fnmatch.h
        ftw.h
        glob.h
        grp.h
        ifaddrs.h
        intrin.h
        io.h
        langinfo.h
        libgen.h
        libproc.h
        libutil.h
        link.h
        malloc.h
        malloc_np.h
        netdb.h
        poll.h
        port.h
        priv.h
        process.h
        pthread_np.h
        pty.h
        pwd.h
        regex.h
        resolv.h
        spawn.h
        strings.h
        stropts.h
        syslog.h
        termios.h
        ucontext.h
        util.h
        utmpx.h
        windows.h
        winsock2.h
        wordexp.h
        ws2tcpip.h
        x86intrin.h
        xlocale.h
      ].freeze

      def initialize(lines)
        answers = lines.filter_map { |line| line.match(ANSWER)&.captures }
        libraries = missing(answers, "library") { |name| name.to_s.delete_prefix("lib") }
        headers = missing(answers, "header").reject { |name| name.match?(SYSTEMS) || OTHERS.include?(name) || libraries.include?(stem(name)) }
        @missed = libraries + headers + packages(answers).reject { |name| (libraries + headers).any? { |other| stem(other) == stem(name) } }
      end

      # The warnings about +gem+, which compiled for +platform+ from +files+,
      # its paths. A gem that has a folder named for a library compiles that one
      # when it finds no other, as ffi does.
      def warnings(gem, platform, files: [])
        carried = files.flat_map { |path| File.dirname(path).split("/") }.uniq.map { |folder| stem(folder) }
        missed = @missed.reject { |name| carried.include?(stem(name)) }
        return [] if missed.empty?

        said = "#{gem} was compiled for #{platform} without #{names(missed)}, which its extconf.rb looked for and didn't find. A build on #{platform} " \
          "finds a library that is installed there. If the app needs what the gem does with one, lock a build of the gem for #{platform}, or " \
          "build the app there."
        [said]
      end

      # What to say after a gem that failed to compile for +platform+.
      def advice(platform)
        return [] if @missed.empty?

        said = "Its extconf.rb looked for #{names(@missed)} and didn't find #{(@missed.size == 1) ? 'it' : 'them'}. fledge gives a gem compiled for " \
          "#{platform} no library of this computer's, which couldn't load there."
        [said]
      end

      # The names of the +kind+ that were looked for, each as the block has it,
      # and never found.
      private def missing(answers, kind)
        found, missed = %w[found missed].map do |answer|
          answers.select { |given, of, _| given == answer && of == kind }.map { |_, _, name| block_given? ? yield(name) : name.to_s }.uniq
        end
        missed.to_a - found.to_a
      end

      # The packages that weren't there, but for one after which the next thing
      # looked for was found: an extconf.rb that finds no package looks for its
      # libraries themselves.
      private def packages(answers)
        [*answers, nil].each_cons(2).filter_map { |(answer, kind, name), after| name if answer == "missed" && kind == "package" && after&.first != "found" }
      end

      # The library that +name+, its own, its header's, or its package's, is of.
      private def stem(name)
        File.basename(name, ".h").delete_prefix("lib")
      end

      private def names(missed)
        *most, last = missed
        most.empty? ? last.to_s : "#{most.join(', ')} and #{last}"
      end
    end
  end
end
