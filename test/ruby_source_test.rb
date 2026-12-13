# frozen_string_literal: true

require "rbconfig"
require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# The edits the mobile runtimes make to Ruby 4.1.0-preview1's source, each
# against the lines of Ruby's own files it changes, and each failing loudly when
# a new Ruby no longer has those lines, so that moving the Ruby pin shows which
# edit to look at again.
class RubySourceTest < Minitest::Test
  Edits = RuntimeBuilder::RubySource

  def test_psych_stops_asking_pkg_config_for_the_build_machines_libyaml
    text = "  # default to pre-installed libyaml\nelsif pkg_config('yaml-0.1')\n  # found with pkg-config\n"

    assert_equal "  # default to pre-installed libyaml\nelsif false\n  # found with pkg-config\n", Edits.psych_extconf(text)
    assert_raises(RuntimeError) { Edits.psych_extconf("elsif have_library('yaml')\n") }
  end

  def test_the_crash_report_runs_no_command_where_there_is_no_system
    text = "        int r = system(buf);\n        if (r == -1) {\n"

    edited = Edits.vm_dump(text)
    assert_includes edited, "#if defined(HAVE_SYSTEM)\n        int r = system(buf);\n#else\n        int r = -1;\n#endif\n"
    assert_raises(RuntimeError) { Edits.vm_dump("int status = system(buf);\n") }
  end

  # The check configure makes for a macOS deployment target of 10.6 or
  # later (generated from configure.ac, lines 439 to 451, at 4.1.0-preview1,
  # tab-indented as autoconf writes it). The iOS SDK's AvailabilityMacros.h
  # sets the macro to 10.5, so the edit makes the check apply only where
  # clang names a macOS deployment target.
  def test_configure_keeps_its_macos_minimum_check_for_a_macos_target_only
    check = "#include <AvailabilityMacros.h>\n\t#if MAC_OS_X_VERSION_MIN_REQUIRED < __MAC_10_6\n\t#error pre OS X 10.6\n" \
      "\t[!<===== pre OS X 10.6 =====>]\n\t#endif\n"

    assert_equal "#include <AvailabilityMacros.h>\n\t#if defined(__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__) && " \
      "MAC_OS_X_VERSION_MIN_REQUIRED < __MAC_10_6\n\t#error pre OS X 10.6\n\t[!<===== pre OS X 10.6 =====>]\n\t#endif\n",
      Edits.configure_macos_minimum(check)
    assert_raises(RuntimeError) { Edits.configure_macos_minimum(check.sub("< __MAC_10_6", "< __MAC_10_7")) }
  end

  # An embedder names the file Ruby would derive its prefix from, as the
  # binary that holds libruby, since on Android that binary is in a folder
  # of native libraries alone, and an iOS app may keep Ruby's library
  # anywhere in its bundle.
  def test_ruby_lets_its_embedder_name_where_libruby_is
    text = "#elif defined(HAVE_DLADDR)\n    Dl_info dli;\n    VALUE fname, path;\n    const void* addr = (void *)(VALUE)expand_include_path;\n\n" \
      "    if (!dladdr((void *)addr, &dli)) {\n"

    edited = Edits.ruby_c(text)
    assert_includes edited, "    const void* addr = (void *)(VALUE)expand_include_path;\n\n" \
      "    extern const char *ruby_embed_libruby_path;\n    if (ruby_embed_libruby_path) return rb_str_new_cstr(ruby_embed_libruby_path);\n"
    assert_match(/\nconst char \*ruby_embed_libruby_path;\n\z/, edited)
    assert_raises(RuntimeError) { Edits.ruby_c("#elif defined(HAVE_DLADDR)\n    Dl_info info;\n") }
  end

  # An Android app's Ruby is given an argv its host allocates, so the
  # title $0= writes over it never reaches /proc/PID/cmdline. The edit
  # points setproctitle at the process's own argument area, which
  # /proc/self/stat names, once compat_init_setproctitle has measured the
  # argv it was given.
  def test_an_android_apps_ruby_titles_the_process_in_its_own_argument_area
    edited = Edits.setproctitle_c(SETPROCTITLE_LINES)

    assert_includes edited, "#if ALLOCATE_ENVIRON && defined(__ANDROID__)\n"
    assert_includes edited, "FILE *file = fopen(\"/proc/self/stat\", \"re\");\n"
    assert_includes edited, "&start, &end, &env_start, &env_end) != 4 || end <= start) return;\n"
    assert_includes edited, "    argv_len = argv_env_len = end - start;\n"
    assert_includes edited, "    if (env_start == end && env_end > env_start) argv_env_len = env_end - start;\n}\n#endif\n\n" \
      "void\ncompat_init_setproctitle(int argc, char *argv[])\n"
    assert_includes edited, "\talloc_environ[i] = environ[i] = NULL;\n#if defined(__ANDROID__)\n" \
      "\tfledge_use_process_argument_area(argv[0]);\n#endif\n#endif /* SPT_REUSEARGV */\n}\n"
    assert_raises(RuntimeError) { Edits.setproctitle_c(SETPROCTITLE_LINES.sub("NULL;\n#endif", "NULL;\n\n#endif")) }
    assert_raises(RuntimeError) { Edits.setproctitle_c(SETPROCTITLE_LINES.sub("int argc, char *argv[]", "int argc, char **argv")) }
  end

  # An iOS app's Ruby is given an argv its host allocates too, and Darwin
  # reads a process's arguments from the strings it started with, so the
  # edit has compat_init_setproctitle measure the process's own argv,
  # which _NSGetArgv keeps, before anything else.
  def test_an_ios_apps_ruby_titles_the_process_over_its_own_arguments
    edited = Edits.setproctitle_c(SETPROCTITLE_LINES)

    assert_includes edited, "#if ALLOCATE_ENVIRON && defined(__APPLE__)\n#include <crt_externs.h>\n#endif\n"
    assert_includes edited, "void\ncompat_init_setproctitle(int argc, char *argv[])\n{\n" \
      "#if ALLOCATE_ENVIRON && defined(__APPLE__)\n\tif (*_NSGetArgv() != NULL && argv != *_NSGetArgv()) {\n" \
      "\t\targc = *_NSGetArgc();\n\t\targv = *_NSGetArgv();\n\t}\n#endif\n\targv_env_len"
    assert_raises(RuntimeError) { Edits.setproctitle_c(SETPROCTITLE_LINES.sub("char *argv[])\n{", "char *argv[]) {")) }
  end

  # compat_init_setproctitle's first and last lines in
  # missing/setproctitle.c, lines 116 to 118 and 166 to 172 at
  # 4.1.0-preview1.
  SETPROCTITLE_LINES = "void\ncompat_init_setproctitle(int argc, char *argv[])\n{\n" \
    "\targv_env_len = lastenvp - argv[0];\n\n\tfor (i = 0; envp[i] != NULL; i++)\n" \
    "\t\talloc_environ[i] = environ[i] = ruby_strdup(envp[i]);\n\talloc_environ[i] = environ[i] = NULL;\n" \
    "#endif /* SPT_REUSEARGV */\n}\n"

  def test_applies_each_edit_to_its_file_in_a_source_tree
    Dir.mktmpdir do |source|
      FileUtils.mkdir_p(File.join(source, "ext", "psych"))
      File.write(File.join(source, "ext", "psych", "extconf.rb"), "elsif pkg_config('yaml-0.1')\n")
      File.write(File.join(source, "vm_dump.c"), "int r = system(buf);\n")

      Edits.apply(source, %i[psych_extconf vm_dump])

      assert_equal "elsif false\n", File.read(File.join(source, "ext", "psych", "extconf.rb"))
      assert_includes File.read(File.join(source, "vm_dump.c")), "#if defined(HAVE_SYSTEM)"
    end
  end

  # The iOS SDK lacks sys/vnode.h, which dir.c includes on Apple systems
  # for the vnode types; xord/cruby writes a stub with XNU's values.
  def test_writes_the_vnode_header_the_ios_sdk_lacks
    Dir.mktmpdir do |stub|
      Edits.write_vnode_stub(stub)

      assert_includes File.read(File.join(stub, "sys", "vnode.h")), "enum {VREG = 1, VDIR = 2, VLNK = 5, VT_HFS = 16, VT_CIFS = 23};"
    end
  end

  def write(path, content)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end
end
