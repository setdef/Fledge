# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"

class RuntimeBuilder
  # The edits the phones' runtimes make to Ruby's own source before they
  # build it. Each replaces lines of Ruby's files that it names, and raises
  # when they are not there, so that a new Ruby whose files moved on fails
  # the build at the edit to look at again, rather than building a Ruby
  # that is quietly different.
  module RubySource
    # The file each edit changes, relative to Ruby's source.
    FILES = {
      psych_extconf: "ext/psych/extconf.rb",
      vm_dump: "vm_dump.c",
      configure_macos_minimum: "configure",
      ruby_c: "ruby.c",
      file_c: "file.c",
      setproctitle_c: "missing/setproctitle.c",
    }.freeze

    # Applies the edits named in +edits+ (keys of FILES) to the source
    # tree +source+.
    def self.apply(source, edits)
      edits.each { |edit| edit(source, edit) }
    end

    # Applies the one edit +edit+ (a key of FILES) to the source tree
    # +source+.
    def self.edit(source, edit)
      path = File.join(source, FILES.fetch(edit))
      File.write(path, public_send(edit, File.read(path)))
    end

    # psych's extconf.rb prefers pkg-config's yaml-0.1, which is the
    # build machine's libyaml (Homebrew's, on a Mac), over the libyaml
    # the build names with --with-libyaml-dir; xord/cruby's Rakefile
    # (lines 312 to 317, at 11d62c4) makes the same edit.
    def self.psych_extconf(text)
      replace(text, /^elsif pkg_config\(['"]yaml-[\d.]+['"]\)$/, "elsif false", "psych's extconf.rb asks pkg-config for yaml-0.1")
    end

    # vm_dump.c starts the command in RUBY_ON_BUG with system() when Ruby
    # crashes; iOS has no system(), and configure is told so
    # (ac_cv_func_system=no), as in xord/cruby's Rakefile (lines 299 to
    # 310).
    def self.vm_dump(text)
      replace(text, /^(\s*)int r = system\(buf\);\n/,
        "#if defined(HAVE_SYSTEM)\n\\1int r = system(buf);\n#else\n\\1int r = -1;\n#endif\n", "vm_dump.c calls system(buf)")
    end

    # configure refuses a darwin target whose MAC_OS_X_VERSION_MIN_REQUIRED
    # is below 10.6 (configure.ac, lines 439 to 451 at 4.1.0-preview1, from
    # ruby/ruby 3e96f16643, "Require Mac OS X 10.6 or later"). An iOS
    # target is darwin too, and the iOS SDK's AvailabilityMacros.h, given
    # no macOS deployment target by clang
    # (__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__), sets the macro to
    # 10.5 (lines 96 to 111), so configure stops with "Unsupported OS X
    # version is required". This keeps the check for a macOS target only,
    # in the generated configure, which needs no autoreconf.
    def self.configure_macos_minimum(text)
      replace(text, /^(\s*)#if MAC_OS_X_VERSION_MIN_REQUIRED < __MAC_10_6$/,
        "\\1#if defined(__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__) && MAC_OS_X_VERSION_MIN_REQUIRED < __MAC_10_6",
        "configure requires Mac OS X 10.6")
    end

    # Built with --enable-load-relative, Ruby derives its prefix from the
    # path of the file that holds libruby (ruby.c, runtime_libruby_path,
    # lines 594 to 663 at 4.1.0-preview1). On Android that file sits in a folder
    # of native libraries alone, and an iOS app may keep Ruby's library
    # anywhere in its bundle, so ruby_embed_libruby_path lets the embedder
    # name the path Ruby would otherwise read from dladdr.
    def self.ruby_c(text)
      edited = replace(text, /^(#elif defined\(HAVE_DLADDR\)\n    Dl_info dli;\n    VALUE fname, path;\n    const void\* addr = .*\n)\n/,
        "\\1\n    extern const char *ruby_embed_libruby_path;\n" \
          "    if (ruby_embed_libruby_path) return rb_str_new_cstr(ruby_embed_libruby_path);\n\n",
        "ruby.c finds libruby with dladdr")
      "#{edited}\nconst char *ruby_embed_libruby_path;\n"
    end

    # rb_group_member, which File::Stat#readable?, #writable?,
    # #executable?, and #grpowned? ask about a file of a group that is
    # not the process's own (file.c, lines 1834 to 1862 at
    # 4.1.0-preview1), takes what getgroups(0, NULL) returns for a
    # count, -1 too, and ALLOCV_N then raises ArgumentError ("malloc:
    # possible integer overflow"). In an iOS app getgroups fails with
    # EINVAL: configure builds Ruby on Darwin with _DARWIN_C_SOURCE
    # (configure.ac, line 1154), which selects Libc's getgroups in place
    # of the kernel's (unistd.h's getgroups$DARWIN_EXTSN), and that one
    # looks the process's user up with getpwuid and fails when it finds
    # none (Libc, sys/getgroups.c, lines 35 to 58 at Libc-1752.120.2), as
    # an iOS app finds no user for its own user ID. The edit answers that
    # the process is in no other group, as file.c answers where there is
    # no getgroups, so the check goes on to the file's permission bits for
    # others, as it does on a desktop for a group the user is not in.
    # Ruby's master has the same lines (file.c, lines 1956 to 1958 at
    # ee74a10ca9).
    def self.file_c(text)
      replace(text, /^(    groups = getgroups\(0, NULL\);\n)(    gary = ALLOCV_N\(GETGROUPS_T, v, groups\);\n)/,
        "\\1    if (groups == -1) return FALSE;\n\\2", "rb_group_member counts the groups with getgroups")
    end

    # $0= and Process.setproctitle write the title over the argv Ruby was
    # started with (missing/setproctitle.c, setproctitle, lines 193 to 232
    # at 4.1.0-preview1, given argv by ruby.c, line 3259), where the
    # kernel reads a process's command line (/proc/PID/cmdline). An
    # Android app's Ruby is a library in a process the zygote forked, and
    # its argv is one fledge_ruby_run allocates, so the title went
    # nowhere the kernel looks. Android names the process by writing the
    # zygote's own argument area: AndroidRuntime::setArgv0 clears it and
    # copies the name in, cut to its length (core/jni/AndroidRuntime.cpp,
    # lines 328 to 347 at android-14.0.0_r1), and hides the call from
    # apps. The kernel names that area in /proc/self/stat (arg_start and
    # arg_end, fields 48 and 49, proc(5)), so where argv[0] is not in it,
    # compat_init_setproctitle's edit points setproctitle there, which
    # then clears and writes it as setArgv0 does. Where the environment's
    # strings follow that area (env_start and env_end, fields 50 and 51),
    # a longer title goes on into them, as Linux's Ruby writes on into
    # its own (compat_init_setproctitle, lines 155 to 166) once it has
    # copied them, and the kernel reads it there only then
    # (fs/proc/base.c, get_mm_cmdline, lines 313 to 320 at v6.12). A ruby program the app
    # starts has its argv in its own area, and keeps Ruby's way. Neither
    # renames a thread: setArgv0 names the thread that calls it, Android's
    # main thread, where Ruby's runs on a thread of its own, and Linux's
    # Ruby leaves the kernel's name for its process as it was.
    #
    # An iOS app's Ruby is given an argv fledge_ruby_run allocates too,
    # where Darwin reads a process's arguments from the strings its
    # process started with (sysctl's KERN_PROCARGS2, which ps reads), so
    # the title went nowhere there either (measured in the Simulator,
    # 2026-11-12: ps and KERN_PROCARGS2 still showed the executable's
    # path). Darwin keeps the process's own argv for anyone to find
    # (_NSGetArgc and _NSGetArgv, crt_externs.h, in the iOS SDK), so
    # there compat_init_setproctitle measures that argv instead of the
    # one it was given, and Ruby then writes over the process's own
    # strings, as macOS's Ruby, started by the kernel, does.
    def self.setproctitle_c(text)
      found = replace(text, /^(void\ncompat_init_setproctitle\(int argc, char \*argv\[\]\)\n\{\n)/,
        "#{ARGUMENT_AREA}\n\\1#{PROCESS_ARGUMENTS}", "setproctitle.c defines compat_init_setproctitle")
      replace(found, %r{^(\talloc_environ\[i\] = environ\[i\] = NULL;\n)(#endif /\* SPT_REUSEARGV \*/\n\}\n)},
        "\\1#if defined(__ANDROID__)\n\tfledge_use_process_argument_area(argv[0]);\n#endif\n\\2",
        "compat_init_setproctitle copies environ")
    end

    # The first lines of compat_init_setproctitle on Darwin: the argv the
    # process started with, in place of the one Ruby was given.
    PROCESS_ARGUMENTS = <<~C
      #if ALLOCATE_ENVIRON && defined(__APPLE__)
      \tif (*_NSGetArgv() != NULL && argv != *_NSGetArgv()) {
      \t\targc = *_NSGetArgc();
      \t\targv = *_NSGetArgv();
      \t}
      #endif
    C

    # The C before compat_init_setproctitle that finds an Android
    # process's argument area, and on Darwin the declarations of the
    # process's own argv.
    ARGUMENT_AREA = <<~C
      #if ALLOCATE_ENVIRON && defined(__APPLE__)
      #include <crt_externs.h>
      #endif
      #if ALLOCATE_ENVIRON && defined(__ANDROID__)
      #include <stdint.h>
      #include <stdio.h>
      #include <string.h>
      /* Fledge: where argv[0] is not in the process's own argument area, as
         an Android app's Ruby's is not, the title goes into that area, which
         the kernel names in /proc/self/stat, as Android's setArgv0 puts a
         process's name there. */
      static void
      fledge_use_process_argument_area(const char *argv0)
      {
          char stat[2048];
          unsigned long start, end, env_start, env_end;
          FILE *file = fopen("/proc/self/stat", "re");
          if (file == NULL) return;
          size_t size = fread(stat, 1, sizeof(stat) - 1, file);
          fclose(file);
          stat[size] = 0;
          char *field = strrchr(stat, ')');
          for (int number = 3; field != NULL && number <= 48; number++) field = strchr(field + 1, ' ');
          if (field == NULL || sscanf(field, "%lu %lu %lu %lu", &start, &end, &env_start, &env_end) != 4 || end <= start) return;
          if ((uintptr_t)argv0 >= start && (uintptr_t)argv0 < end) return;
          argv_start = (char *)start;
          argv_len = argv_env_len = end - start;
          /* As Linux's Ruby writes on into the environment's strings, which
             compat_init_setproctitle has copied, where the kernel reads a
             title on into them: when they follow the arguments. */
          if (env_start == end && env_end > env_start) argv_env_len = env_end - start;
      }
      #endif
    C

    # Writes sys/vnode.h into the folder +stub+, which a build puts first
    # on its include path: the iOS SDK lacks it, and dir.c includes it on
    # Apple systems for the vnode types and file system tags it uses.
    #--
    # SPDX-SnippetBegin
    # SPDX-License-Identifier: MIT
    # SPDX-SnippetCopyrightText: 2014 xord.org
    # SPDX-SnippetComment: The stub sys/vnode.h from xord/cruby's Rakefile,
    #   lines 553 to 560, at 11d62c4.
    #++
    VNODE = <<~H
      #ifndef DUMMY_VNODE_H_INCLUDED
      #define DUMMY_VNODE_H_INCLUDED
      enum {VREG = 1, VDIR = 2, VLNK = 5, VT_HFS = 16, VT_CIFS = 23};
      #endif
    H
    #--
    # SPDX-SnippetEnd
    #++

    def self.write_vnode_stub(stub)
      FileUtils.mkdir_p(File.join(stub, "sys"))
      File.write(File.join(stub, "sys", "vnode.h"), VNODE)
    end

    private_class_method def self.replace(text, pattern, replacement, what)
      raise "Ruby's source has changed: an edit expects #{what}, and it does not" unless text.match?(pattern)

      text.sub(pattern, replacement)
    end
  end
end
