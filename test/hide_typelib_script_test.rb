# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"

# .github/scripts/hide-typelib.sh, run with a pkg-config that gives a
# folder of the test's as gobject-introspection's typelibdir.
class HideTypelibScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../.github/scripts/hide-typelib.sh", __dir__)

  def test_it_moves_gdk_pixbufs_typelib_from_the_typelibdir_into_the_folder_given
    Dir.mktmpdir("hide-typelib") do |dir|
      typelibdir = File.join(dir, "girepository-1.0")
      FileUtils.mkdir_p([typelibdir, File.join(dir, "bin")])
      File.write(File.join(typelibdir, "GdkPixbuf-2.0.typelib"), "typelib")
      File.write(File.join(typelibdir, "GLib-2.0.typelib"), "glib")
      File.write(File.join(dir, "bin", "pkg-config"),
        "#!/bin/sh\n[ \"$*\" = '--variable=typelibdir gobject-introspection-1.0' ] && echo '#{typelibdir}'\n", perm: 0o755)
      hidden = File.join(dir, "hidden")

      _out, err, status = Open3.capture3({ "PATH" => "#{File.join(dir, 'bin')}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}" }, "sh", SCRIPT, hidden)

      assert_predicate status, :success?, err
      assert_equal [["GLib-2.0.typelib"], ["GdkPixbuf-2.0.typelib"]], [Dir.children(typelibdir), Dir.children(hidden)]
    end
  end
end
