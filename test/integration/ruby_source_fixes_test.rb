# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "../test_helper"
require_relative "../../tasks/runtime_builder"

# The edits that mend Ruby 4.1.0-preview1 where a phone's C library meets
# a bug of CRuby's that a desktop's does not, each against the lines of Ruby's
# own files it changes, and each failing loudly when a new Ruby no longer
# has them. Where the bug can be shown on this computer, the edited C is
# compiled with mkmf against this Ruby and run, beside the C as Ruby has
# it.
class RubySourceFixesTest < Minitest::Test
  Edits = RuntimeBuilder::RubySource

  # In an iOS app getgroups fails, and rb_group_member took its -1 for a
  # count, so File::Stat#readable? raised ArgumentError for a file of
  # another group. The edit answers that the process is in no other
  # group, and the check goes on to the bits for others.
  def test_a_failing_getgroups_puts_the_process_in_no_other_group
    assert_equal "    groups = getgroups(0, NULL);\n    if (groups == -1) return FALSE;\n" \
      "    gary = ALLOCV_N(GETGROUPS_T, v, groups);\n", Edits.file_c(GROUP_MEMBER_LINES)
    assert_raises(RuntimeError) { Edits.file_c("    groups = getgroups(0, NULL);\n    if (groups < 0) return FALSE;\n") }
  end

  def test_rb_group_member_answers_false_where_getgroups_fails
    skip "the phones' runtimes are built on macOS and Linux" if Gem.win_platform?
    assert_equal "malloc: possible integer overflow", compile_and_run("member", GROUP_MEMBER_HARNESS, GROUP_MEMBER_SCRIPT)[0, 33]
    assert_equal "false\n", compile_and_run("member", Edits.file_c(GROUP_MEMBER_HARNESS), GROUP_MEMBER_SCRIPT)
  end

  # rb_group_member's lines that count the process's groups, at
  # 4.1.0-preview1.
  GROUP_MEMBER_LINES = "    groups = getgroups(0, NULL);\n    gary = ALLOCV_N(GETGROUPS_T, v, groups);\n"

  # The lines inside an extension of this Ruby's, with a getgroups that
  # fails as an iOS app's does.
  GROUP_MEMBER_HARNESS = <<~C
    #include <ruby.h>
    #include <errno.h>
    #include <unistd.h>
    #define GETGROUPS_T gid_t
    static int fails(int size, GETGROUPS_T *list) { (void)size; (void)list; errno = EINVAL; return -1; }
    #define getgroups fails
    static int
    member(GETGROUPS_T gid)
    {
        int rv = FALSE;
        int groups;
        VALUE v = 0;
        GETGROUPS_T *gary;
        int anum = -1;

    #{GROUP_MEMBER_LINES.chomp}
        anum = getgroups(groups, gary);
        while (--anum >= 0) if (gary[anum] == gid) rv = TRUE;
        if (v) ALLOCV_END(v);
        return rv;
    }
    static VALUE member_p(VALUE self, VALUE gid) { (void)self; return member((GETGROUPS_T)NUM2INT(gid)) ? Qtrue : Qfalse; }
    void Init_member(void) { rb_define_global_function("fledge_group_member?", member_p, 1); }
  C

  GROUP_MEMBER_SCRIPT = <<~RUBY
    require %<extension>s
    begin
      p fledge_group_member?(12_345)
    rescue ArgumentError => e
      puts e.message
    end
  RUBY

  private def compile_and_run(name, source, script)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "#{name}.c"), source)
      sh(dir, RbConfig.ruby, "-rmkmf", "-e", "create_makefile(#{name.dump})")
      sh(dir, "make")
      sh(dir, RbConfig.ruby, "-e", format(script, extension: File.join(dir, name).dump))
    end
  end

  private def sh(dir, *command)
    out, status = Open3.capture2e(*command, chdir: dir)
    assert status.success?, "#{command.join(' ')} failed:\n#{out}"
    out
  end
end
