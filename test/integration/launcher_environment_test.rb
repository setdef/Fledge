# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/launcher_app"

# The macOS and Linux launcher (runtime/launcher/unix.c) of this
# computer's runtime, started with an environment that execve(2) passes
# as it is given.
class LauncherEnvironmentTest < Minitest::Test
  include LauncherApp

  # Runs argv[1] with the environment argv[2..], exactly, whatever its
  # entries are: Ruby's own spawn writes every entry as NAME=value.
  WITH_ENVIRONMENT = <<~C
    #include <stdio.h>
    #include <unistd.h>

    int main(int argc, char **argv) {
        char *arguments[] = {argv[1], NULL};
        (void)argc;
        execve(argv[1], arguments, argv + 2);
        perror("execve");
        return 127;
    }
  C

  # An environment entry need not hold "=": execve takes any string, and
  # getenv, unsetenv, and Ruby's ENV (hash.c, env_each_pair) all pass one
  # by as no variable. A launcher that tried to remove "RUBYOPT" as a
  # variable never could, and scanned the environment again for ever; it
  # must leave such an entry to the app, which sees no variable in it, as
  # under ruby main.rb.
  def test_an_entry_with_no_equals_sign_is_left_alone
    Dir.mktmpdir do |dir|
      root = unpack_runtime("puts ENV.key?('RUBYOPT').inspect\n")
      with_environment = compile(dir, "with_env", WITH_ENVIRONMENT)

      out, err, status = run_for(with_environment, File.join(root, "launcher"), "HOME=#{dir}", "RUBYOPT", seconds: 30)

      assert_equal ["false\n", "", 0], [out, err, status.exitstatus]
    end
  end
end
