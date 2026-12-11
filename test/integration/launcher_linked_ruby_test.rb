# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/launcher_app"

# The macOS and Linux launcher with a static libruby linked into it
# (runtime/launcher/linked_ruby.c), compiled with the Ruby running these
# tests.
class LauncherLinkedRubyTest < Minitest::Test
  include LauncherApp

  # Ruby takes its prefix from the folder of the file that holds libruby,
  # and takes that folder's parent when it is named bin, in any case, or
  # lib (ruby.c, ruby_init_loadpath). The file is the launcher, so an app
  # in such a folder would look for its standard library beside its
  # folder, not in it.
  def test_an_app_in_a_folder_ruby_takes_the_parent_of_says_so_and_does_not_run
    %w[bin Bin lib].each do |folder|
      Dir.mktmpdir do |dir|
        out, err, status = run_for(compile_app(dir, "puts :ran\n", folder:), seconds: 30)

        assert_equal ["", 70], [out, status.exitstatus]
        assert_equal "Probe: this app cannot run from a folder named \"#{folder}\"; rename the folder or move the app out of it\n", err
      end
    end
  end
end
