# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/assembly"
require_relative "support/gems"
require_relative "support/recorded_commands"
require "rubygems/package"
require "zlib"

# Dir.children lists a folder in its file system's order, which differs
# from one computer to the next, so a test that needs the code to sort
# what it lists can't leave the order to the file system: a mutation that
# drops the sort would pass wherever the file system sorts anyway. With
# this on, Dir.children lists in reverse, the order a sort has to undo.
module ChildrenListedBackwards
  KEY = :assembly_test_children_listed_backwards

  def children(...) = Thread.current[KEY] ? super.sort.reverse : super
end
Dir.singleton_class.prepend(ChildrenListedBackwards)

# Fledge::Assembly with fake runtimes, on the computer the tests run on:
# each platform's app is built on that platform, so a test of
# what only one platform's tools make runs only there, and CI runs the
# tests on every platform. test/integration/assembly_tools_test.rb has
# those tools make what only they make.
class AssemblyTest < Minitest::Test
  include AssemblyHelpers
  include RecordedCommands

  RUNTIME_FILES = %w[
    lib
    lib/current
    lib/ruby
    lib/ruby/4.1.0+5
    lib/ruby/4.1.0+5/fake-arch
    lib/ruby/4.1.0+5/fake-arch/rbconfig.rb
    lib/ruby/gems
    lib/ruby/gems/4.1.0+5
    lib/ruby/gems/4.1.0+5/plugins
    lib/ruby/gems/4.1.0+5/plugins/rdoc_plugin.rb
    lib/ruby/gems/4.1.0+5/specifications
    lib/ruby/gems/4.1.0+5/specifications/csv-3.3.5.gemspec
    lib/ruby/gems/4.1.0+5/specifications/default
    lib/ruby/gems/4.1.0+5/specifications/default/json-2.18.0.gemspec
    lib/ruby/gems/4.1.0+5/specifications/rdoc-7.0.4.gemspec
    lib/ruby/stdlib.rb
  ].freeze

  # What a runtime keeps for installers, in its installer folder.
  APPIMAGE_RUNTIME = Fledge::Entry.file("tools/appimage-runtime", "\x7FELF runtime".b, mode: 0o755)

  def test_the_runtime_and_app_land_in_a_folder_and_an_archive_with_the_launcher_renamed
    unix!
    Dir.mktmpdir do |dir|
      app = FakeApp.write(dir)
      File.write(File.join(app, "helper.rb"), "")

      archive = assemble(dir, app)

      assert_equal File.join(dir, "dist", "Hello-x86_64-linux.tar.gz"), archive
      folder = File.join(dir, "dist", "Hello-x86_64-linux")
      assert_equal %w[Hello app fledge.cfg lib notices], Dir.children(folder).sort
      assert_equal FakeRuntime::LAUNCHER, File.read(File.join(folder, "Hello"))
      assert_equal "puts 'hi'\n", File.read(File.join(folder, "app/main.rb"))
      assert_equal "ruby", File.readlink(File.join(folder, "lib/current"))
      assert_equal ["Hello-x86_64-linux"], left_in(dir) - [File.basename(archive)], "no work folder is left"
      assert Fledge::CacheTag.tagged?(File.join(dir, "dist")), "the folder the build made is tagged"

      place = unpacked(dir, archive)
      top = File.join(place, "Hello-x86_64-linux")
      assert_equal ["Hello", "app", "app/helper.rb", "app/main.rb", "fledge.cfg", "notices", "notices/sbom.spdx.json", *RUNTIME_FILES].sort, tree(top)
      assert_equal 0o755, File.stat(File.join(top, "Hello")).mode & 0o777
      assert File.symlink?(File.join(top, "lib/current"))
    end
  end

  # The runtime's RUBY_DESCRIPTION is for fledge build to read
  # (Fledge::RuntimeContents), and no app holds it.
  def test_the_runtimes_ruby_description_stays_out_of_the_app
    unix!
    Dir.mktmpdir do |dir|
      description = Fledge::Entry.file(Fledge::RuntimeContents::DESCRIPTION, "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f)\n")

      archive = assemble(dir, FakeApp.write(dir), runtime: FakeRuntime.write(dir, LINUX, extra: [description]))

      assert_equal %w[Hello app fledge.cfg lib notices], Dir.children(File.join(dir, "dist", "Hello-x86_64-linux")).sort
      refute_includes tree(unpacked(dir, archive)), "Hello-x86_64-linux/RUBY_DESCRIPTION"
    end
  end

  # A BUILD.txt in the runtime's notices/ gives paths to files there, such
  # as an object file of glibc's relinking, which lead there in an app too.
  def test_the_app_holds_every_file_of_the_runtimes_notices
    unix!
    Dir.mktmpdir do |dir|
      paths = %w[notices/outfit/sources/glibc/relink/bin/ruby/main.o notices/sources/libfuse/BUILD.txt]
      extra = paths.map { |path| Fledge::Entry.file(path, "#{path}\n") }

      archive = assemble(dir, FakeApp.write(dir), runtime: FakeRuntime.write(dir, LINUX, extra:))

      paths.each { |path| assert_includes tree(unpacked(dir, archive)), "Hello-x86_64-linux/#{path}" }
    end
  end

  # The headers, static libraries, and pkg-config files a runtime holds
  # for compiling gems (OpenSSL's and libyaml's) are fledge build's, and
  # no app holds them; Ruby's own headers and the static libruby, which
  # an app's own mkmf reads, stay.
  def test_what_a_runtime_holds_for_compiling_gems_stays_out_of_the_app
    unix!
    Dir.mktmpdir do |dir|
      extra = %w[
        include/ruby-4.1.0+5/ruby.h
        include/openssl/ssl.h
        include/yaml.h
        lib/libruby.4.1-static.a
        lib/libssl.a
        lib/libcrypto.a
        lib/libyaml.a
        lib/pkgconfig/openssl.pc
        lib/pkgconfig/yaml-0.1.pc
      ].map { |path| Fledge::Entry.file(path, "x") }

      archive = assemble(dir, FakeApp.write(dir), runtime: FakeRuntime.write(dir, LINUX, extra:))

      held = tree(File.join(unpacked(dir, archive), "Hello-x86_64-linux"))
      assert_includes held, "include/ruby-4.1.0+5/ruby.h"
      assert_includes held, "lib/libruby.4.1-static.a"
      assert_empty held.grep(%r{\Ainclude/(?:openssl|yaml)|\Alib/(?:libssl|libcrypto|libyaml|pkgconfig)})
    end
  end

  # A Windows runtime holds Ruby in its ruby folder, and so holds there
  # what it keeps for compiling gems, which stays out of the app as well.
  def test_what_a_windows_runtime_holds_for_compiling_gems_stays_out_of_the_app
    Dir.mktmpdir do |dir|
      platform = Fledge::Platform.find("x64-mingw-ucrt")
      extra = %w[
        ruby/include/ruby-4.1.0+5/ruby.h
        ruby/include/openssl/ssl.h
        ruby/include/yaml.h
        ruby/lib/libx64-ucrt-ruby410.dll.a
        ruby/lib/libssl.a
        ruby/lib/libcrypto.a
        ruby/lib/pkgconfig/libcrypto.pc
      ].map { |path| Fledge::Entry.file(path, "x") }
      archive = FakeRuntime.write(dir, platform, extra:)

      folder = Fledge::Assembly::RuntimeFolder.new(archive, platform:, app_names: ["Hello"], work: File.join(dir, "work"))
      folder.move_into(File.join(dir, "app"))

      held = Dir.glob("**/*", base: File.join(dir, "app")).select { |path| File.file?(File.join(dir, "app", path)) }
      assert_includes held, "ruby/include/ruby-4.1.0+5/ruby.h"
      assert_includes held, "ruby/lib/libx64-ucrt-ruby410.dll.a"
      assert_empty held.grep(%r{\Aruby/(?:include/(?:openssl|yaml)|lib/(?:libssl|libcrypto|pkgconfig))})
    end
  end

  RUBYS_GEMS = "lib/ruby/gems/4.1.0+5"

  # The source of a gem, which a license has the runtime hold.
  GEM_SOURCE = "notices/outfit/sources/ruby/gems/rdoc-7.0.4.gem"

  # The gems of a Ruby: rdoc, unpacked and as the .gem file it came in, and
  # odd, which has only its .gem file; and what the runtime has in notices.
  def rubys_gems(under = "")
    gems = %w[gems/rdoc-7.0.4/lib/rdoc.rb cache/rdoc-7.0.4.gem cache/odd-1.0.gem].map { |path| "#{under}#{RUBYS_GEMS}/#{path}" }
    [*gems, GEM_SOURCE].map { |path| Fledge::Entry.file(path, "x") }
  end

  def test_an_app_has_a_gem_of_rubys_unpacked_alone_and_all_of_the_runtimes_notices
    Fledge::Platform.names.map { |name| Fledge::Platform.find(name) }.each do |platform|
      under = platform.windows? ? "ruby/" : ""
      Dir.mktmpdir do |dir|
        archive = FakeRuntime.write(dir, platform, extra: rubys_gems(under))
        folder = Fledge::Assembly::RuntimeFolder.new(archive, platform:, app_names: ["Hello"], work: File.join(dir, "work"))

        moved = folder.move_into(File.join(dir, "app")).map(&:path)

        [moved, tree(File.join(dir, "app"))].each do |paths|
          assert_equal ["#{under}#{RUBYS_GEMS}/cache/odd-1.0.gem", GEM_SOURCE].sort, paths.grep(/\.gem\z/).sort, platform
          assert_includes paths, "#{under}#{RUBYS_GEMS}/gems/rdoc-7.0.4/lib/rdoc.rb"
        end
      end
    end
  end

  # A disk may keep no executable bit, as NTFS keeps none, so the modes
  # and links the archive gives the runtime's files are those the
  # runtime's archive lists, wherever the files are moved.
  def test_the_runtimes_files_keep_the_modes_its_archive_lists_whatever_the_disk_keeps
    Dir.mktmpdir do |dir|
      runtime = FakeRuntime.write(dir, LINUX, extra: [
        Fledge::Entry.file("libexec/tool", "#!", mode: 0o755),
        APPIMAGE_RUNTIME,
        Fledge::Entry.file("lib/libcompiling.a", ""),
        Fledge::Entry.file("lib/pkgconfig/ruby.pc", ""),
      ])
      unpacked = Fledge::Assembly::RuntimeFolder.new(runtime, platform: LINUX, app_names: ["Hello"], work: File.join(dir, "work"))
      Dir.glob("**/*", base: dir).map { |path| File.join(dir, "work", path) }.select { |path| File.file?(path) }.each { |path| File.chmod(0o600, path) }

      moved = unpacked.move_into(File.join(dir, "app")).to_h { |entry| [entry.path, entry.mode] }

      assert_equal 0o755, moved.fetch("libexec/tool")
      refute_includes moved.keys, "lib/libcompiling.a"
      refute_includes moved.keys, "lib/pkgconfig"
      refute_includes moved.keys, "lib/pkgconfig/ruby.pc"
      refute_includes moved.keys, "launcher"
      assert_equal 0o755, unpacked.launcher_entry("launcher").mode
    end
  end

  # What the archive is written from says what this disk, which keeps
  # them, says: nothing the build put in the app was left unsaid. The disk
  # gives a folder or a file the build makes the umask's mode, and the
  # archive 0755 or 0644, which are the same under a umask of 022.
  def test_the_archive_gives_every_file_the_mode_and_link_the_folder_has
    unix!
    umask = File.umask(0o022)
    Dir.mktmpdir do |dir|
      root = WindowedApp.write(dir)
      File.write(File.join(root, "run.sh"), "#!/bin/sh\n")
      File.chmod(0o755, File.join(root, "run.sh"))
      File.symlink("main.rb", File.join(root, "start.rb"))

      archive = assemble(dir, root)

      assert_equal listing(Fledge::Archive::Members.new(archive.delete_suffix(".tar.gz"), known: nil).to_a.map { |member| [member.name, member.type, member.mode, member.link] }),
        listing(Fledge::Archive::Headers.read(archive).map { |entry| [entry.path, entry.type, entry.mode, entry.link] })
    end
  ensure
    File.umask(umask) if umask
  end

  # +members+ by name, but the modes of links, which no system reads.
  def listing(members)
    members.to_h { |name, type, mode, link| [name, [type, (mode unless type == :symlink), link]] }
  end

  # A text file written as text ends its lines with CRLF on Windows, and
  # an app is the same files wherever it is built.
  def test_fledge_cfg_ends_its_lines_the_same_on_every_computer
    Dir.mktmpdir do |dir|
      assemble(dir, FakeApp.write(dir), platform: Fledge::Platform.find("x64-mingw-ucrt"))

      refute_includes File.binread(File.join(dir, "dist/Hello-x64-mingw-ucrt/fledge.cfg")), "\r"
    end
  end

  # The launcher reads fledge.cfg, beside it, to learn what to run
  # (runtime/launcher/config.c).
  def test_fledge_cfg_names_the_entry_point_and_a_gemfile
    unix!
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, ".git"))
      hello = FakeApp.write(dir)
      assemble(dir, hello)
      assert_equal "# Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's program runs.\n# Main program: Hello\n# Needs glibc 2.28 or newer, the newest any of its compiled files needs.\nentry = main.rb\n",
        File.read(File.join(dir, "dist/Hello-x86_64-linux/fledge.cfg"))

      project = FakeProject.write(dir, name: "my_cool_app")
      assemble(dir, File.join(project, "exe/my_cool_app"))
      assert_equal "# Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's program runs.\n# Main program: MyCoolApp\n# Needs glibc 2.28 or newer, the newest any of its compiled files needs.\n" \
        "entry = exe/my_cool_app\ngemfile = Gemfile\n", File.read(File.join(dir, "dist/MyCoolApp-x86_64-linux/fledge.cfg"))
    end
  end

  def test_app_files_replace_or_join_the_projects_and_files_join_the_runtimes
    unix!
    Dir.mktmpdir do |dir|
      app = FakeApp.write(dir)
      File.write(File.join(app, "hello.gemspec.txt"), "original\n")
      gem = Fledge::Entry.file("lib/ruby/gems/4.1.0+5/gems/foo-1.0.0/lib/foo.rb", "# foo\n")
      info = Fledge::Entry.file("lib/ruby/gems/4.1.0+5/build_info/foo-1.0.0.info", "--with-foo\n")

      archive = assemble(dir, app, app_files: { "hello.gemspec.txt" => "evaluated\n", ".bundle/config" => "---\n" },
        files: [gem, Fledge::Entry.directory("lib/ruby/gems/4.1.0+5"), info])

      folder = File.join(dir, "dist", "Hello-x86_64-linux")
      assert_equal "evaluated\n", File.read(File.join(folder, "app/hello.gemspec.txt"))
      assert_equal "---\n", File.read(File.join(folder, "app/.bundle/config"))
      assert_equal "# foo\n", File.read(File.join(folder, gem.path))
      top = File.join(unpacked(dir, archive), "Hello-x86_64-linux")
      assert_equal "# foo\n", File.read(File.join(top, gem.path))
      assert_equal "--with-foo\n", File.read(File.join(top, info.path))
    end
  end

  def test_an_added_file_may_not_replace_the_runtimes_and_nothing_is_left
    unix!
    Dir.mktmpdir do |dir|
      runtime = FakeRuntime.write(dir, LINUX)
      clash = Fledge::Entry.file("lib/ruby/gems/4.1.0+5/specifications/csv-3.3.5.gemspec", "# mine\n")

      error = assert_raises(Fledge::Error) { assemble(dir, FakeApp.write(dir), runtime:, files: [clash]) }

      assert_equal "#{clash.path} is in #{runtime} already, so the build can't add its own", error.message
      assert_empty left_in(dir)
    end
  end

  # Each program is a copy of the launcher in the one folder, beside one
  # runtime and one app folder, and fledge.cfg gives each its section.
  def test_several_programs_share_one_folder_runtime_and_project
    unix!
    Dir.mktmpdir do |dir|
      archive = assemble(dir, Programs.write(dir))

      folder = File.join(dir, "dist", "Game-x86_64-linux")
      assert_equal File.join(dir, "dist", "Game-x86_64-linux.tar.gz"), archive
      assert_equal ["Play Game", "app", "com.example.Game.desktop", "fledge.cfg", "game-cli", "lib", "notices", "share", "tui"], Dir.children(folder).sort
      ["Play Game", "game-cli", "tui"].each do |program|
        assert_equal FakeRuntime::LAUNCHER, File.read(File.join(folder, program)), program
        assert_equal 0o755, File.stat(File.join(folder, program)).mode & 0o777, program
      end
      assert_includes File.read(File.join(folder, "com.example.Game.desktop")), "Exec=\"Play Game\"\n"
      assert_equal <<~CFG, File.read(File.join(folder, "fledge.cfg"))
        # Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's programs run.
        # Main program: Play Game
        # Needs glibc 2.28 or newer, the newest any of its compiled files needs.
        [Play Game]
        entry = gui.rb
        identifier = com.example.Game

        [game-cli]
        entry = bin/cli

        [tui]
        entry = bin/tui
        identifier = com.example.GameTui
      CFG
      assert_equal ["Play Game", "app", "com.example.Game.desktop", "fledge.cfg", "game-cli", "lib", "notices", "share", "tui"],
        Dir.children(File.join(unpacked(dir, archive), "Game-x86_64-linux")).sort
    end
  end

  # The Gemfile all the programs share stays above their sections.
  def test_several_programs_share_one_gemfile
    Dir.mktmpdir do |dir|
      root = Programs.write(dir)
      File.write(File.join(root, "Gemfile"), "")

      text = Fledge::Assembly.launch_config(Fledge::App.at(root))
      assert text.start_with?("# Written by fledge build: what this app's programs run.\ngemfile = Gemfile\n\n[Play Game]\n"), text
      assert_equal 1, text.scan("gemfile").size
      text = Fledge::Assembly.launch_config(Fledge::App.at(root), bundler: "4.0.19")
      assert text.start_with?("# Written by fledge build: what this app's programs run.\ngemfile = Gemfile\nbundler = 4.0.19\n\n" \
        "[Play Game]\n"), text
    end
  end

  # The Bundler the app runs in place of the runtime's own
  # follows its Gemfile, for the launcher; an app without one runs no
  # Bundler, so names none.
  def test_fledge_cfg_names_the_bundler_beside_the_gemfile
    Dir.mktmpdir do |dir|
      hello = FakeApp.write(dir)
      assert_equal "# Written by fledge build: what this app's program runs.\nentry = main.rb\n",
        Fledge::Assembly.launch_config(Fledge::App.at(hello), bundler: "4.0.19")
      assert_equal "# Written by fledge build: what this app's program runs.\n# Needs glibc 2.34 or newer, the newest any of its compiled files needs.\n" \
        "entry = main.rb\n", Fledge::Assembly.launch_config(Fledge::App.at(hello), glibc: "2.34")
      File.write(File.join(hello, "Gemfile"), "")
      assert_equal "# Written by fledge build: what this app's program runs.\nentry = main.rb\ngemfile = Gemfile\nbundler = 4.0.19\n",
        Fledge::Assembly.launch_config(Fledge::App.at(hello), bundler: "4.0.19")
    end
  end

  # A phone's project is written by the phone's own command, which its
  # fledge.cfg names in the first line.
  def test_fledge_cfg_names_the_command_that_wrote_it
    Dir.mktmpdir do |dir|
      hello = FakeApp.write(dir)
      assert_equal "# Written by fledge ios project: what this app's program runs.\nentry = main.rb\n",
        Fledge::Assembly.launch_config(Fledge::App.at(hello), writer: "fledge ios project")
    end
  end

  # The libraries fledge.kdl lists as the Linux distribution's
  # reach a Linux launcher, which says which one a computer lacks before
  # Ruby starts, once for all the programs; other systems' launchers are
  # not told.
  def test_a_linux_launcher_is_told_the_system_libraries_the_gems_load
    unix!
    Dir.mktmpdir do |dir|
      hello = FakeApp.write(dir)
      File.write(File.join(hello, "fledge.kdl"), "linux {\n    system-libraries \"libgtk-3.so.0\" \"libwebkit2gtk-4.1.so.0\"\n}\n")
      assemble(dir, hello)
      assert_equal "# Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's program runs.\n# Main program: Hello\n# Needs glibc 2.28 or newer, the newest any of its compiled files needs.\nentry = main.rb\n" \
        "system_libraries = libgtk-3.so.0 libwebkit2gtk-4.1.so.0\n", File.read(File.join(dir, "dist/Hello-x86_64-linux/fledge.cfg"))
      assert_equal "# Written by fledge build: what this app's program runs.\nentry = main.rb\n",
        Fledge::Assembly.launch_config(Fledge::App.at(hello))

      root = Programs.write(dir)
      File.write(File.join(root, "Gemfile"), "")
      File.write(File.join(root, "fledge.kdl"), "#{File.read(File.join(root, 'fledge.kdl'))}linux {\n    system-libraries \"libgtk-3.so.0\"\n}\n")
      text = Fledge::Assembly.launch_config(Fledge::App.at(root), system_libraries: ["libgtk-3.so.0"])
      assert text.start_with?("# Written by fledge build: what this app's programs run.\ngemfile = Gemfile\n" \
        "system_libraries = libgtk-3.so.0\n\n[Play Game]\n"), text
    end
  end

  # The typelibs fledge.kdl lists as the Linux distribution's reach a
  # Linux launcher, after the libraries, which says which one a computer
  # lacks before Ruby starts, once for all the programs; other systems'
  # launchers are not told.
  def test_a_linux_launcher_is_told_the_system_typelibs_the_gems_load
    unix!
    Dir.mktmpdir do |dir|
      hello = FakeApp.write(dir)
      File.write(File.join(hello, "fledge.kdl"), "linux {\n    system-libraries \"libgirepository-1.0.so.1\"\n    system-typelibs \"Gtk-4.0\" \"GdkPixbuf-2.0\"\n}\n")
      assemble(dir, hello)
      assert_equal "# Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's program runs.\n# Main program: Hello\n# Needs glibc 2.28 or newer, the newest any of its compiled files needs.\nentry = main.rb\n" \
        "system_libraries = libgirepository-1.0.so.1\nsystem_typelibs = Gtk-4.0 GdkPixbuf-2.0\n", File.read(File.join(dir, "dist/Hello-x86_64-linux/fledge.cfg"))
      assert_equal "# Written by fledge build: what this app's program runs.\nentry = main.rb\n",
        Fledge::Assembly.launch_config(Fledge::App.at(hello))

      root = Programs.write(dir)
      File.write(File.join(root, "Gemfile"), "")
      text = Fledge::Assembly.launch_config(Fledge::App.at(root), system_typelibs: ["Gtk-4.0"])
      assert text.start_with?("# Written by fledge build: what this app's programs run.\ngemfile = Gemfile\n" \
        "system_typelibs = Gtk-4.0\n\n[Play Game]\n"), text
    end
  end

  # The DLLs of Microsoft's Visual C++ runtime the gems need, with
  # windows: { visual_c_runtime: central }, reach the launcher, which
  # says which one System32 lacks before Ruby starts, once for all the
  # programs; an app given none is told nothing.
  def test_a_launcher_is_told_the_visual_c_runtime_the_gems_assume
    Dir.mktmpdir do |dir|
      hello = FakeApp.write(dir)
      assert_equal "# Written by fledge build: what this app's program runs.\nentry = main.rb\nvisual_c_runtime = msvcp140.dll vcruntime140.dll\n",
        Fledge::Assembly.launch_config(Fledge::App.at(hello), visual_c_runtime: %w[msvcp140.dll vcruntime140.dll])
      assert_equal "# Written by fledge build: what this app's program runs.\nentry = main.rb\n",
        Fledge::Assembly.launch_config(Fledge::App.at(hello), visual_c_runtime: [])

      root = Programs.write(dir)
      File.write(File.join(root, "Gemfile"), "")
      text = Fledge::Assembly.launch_config(Fledge::App.at(root), visual_c_runtime: %w[vcruntime140.dll])
      assert text.start_with?("# Written by fledge build: what this app's programs run.\ngemfile = Gemfile\n" \
        "visual_c_runtime = vcruntime140.dll\n\n[Play Game]\n"), text
    end
  end

  # One of the programs, built on its own, is an app of one program, as
  # a project with no programs builds.
  def test_one_of_several_programs_builds_alone
    unix!
    Dir.mktmpdir do |dir|
      assemble(dir, File.join(Programs.write(dir), "bin/cli"))

      folder = File.join(dir, "dist", "game-cli-x86_64-linux")
      assert_equal %w[app fledge.cfg game-cli lib notices], Dir.children(folder).sort
      assert_equal "# Written by fledge build #{Fledge::VERSION} for x86_64-linux: what this app's program runs.\n# Main program: game-cli\n# Needs glibc 2.28 or newer, the newest any of its compiled files needs.\nentry = bin/cli\n",
        File.read(File.join(folder, "fledge.cfg"))
    end
  end

  # No program may take a name the runtime holds.
  def test_a_program_named_as_the_runtimes_files_is_refused
    unix!
    Dir.mktmpdir do |dir|
      root = Programs.write(dir)
      File.write(File.join(root, "fledge.kdl"), File.read(File.join(root, "fledge.kdl")).sub('name="game-cli"', "name=Lib"))

      error = assert_raises(Fledge::Error) { assemble(dir, root) }
      assert_equal "an app named Lib would collide with the runtime's lib. Give it another name.", error.message
      assert_empty left_in(dir)
    end
  end

  # A windowed app on Linux keeps the folder, with a desktop entry beside
  # the program and its icons in the hicolor theme's folders.
  def test_a_windowed_linux_app_has_a_desktop_entry_and_icons
    unix!
    Dir.mktmpdir do |dir|
      assemble(dir, WindowedApp.write(dir))

      folder = File.join(dir, "dist", "Hello Window-x86_64-linux")
      assert_equal ["Hello Window", "app", "com.example.HelloWindow.desktop", "fledge.cfg", "lib", "notices", "share"], Dir.children(folder).sort
      assert_includes File.read(File.join(folder, "com.example.HelloWindow.desktop")), "Exec=\"Hello Window\"\n"
      assert_path_exists File.join(folder, "share/icons/hicolor/512x512/apps/com.example.HelloWindow.png")
      assert_equal FakeRuntime::LAUNCHER, File.read(File.join(folder, "Hello Window"))
    end
  end

  # A windowed Linux app takes the icon sizes its project has, at least
  # one, and the build names the rest on its log; with all six it says
  # nothing, and with none it fails as a missing icon does.
  def test_a_windowed_linux_app_takes_the_icon_sizes_there_are
    unix!
    Dir.mktmpdir do |dir|
      root = WindowedApp.write(dir)
      log = StringIO.new
      Fledge::Assembly.new(app: Fledge::App.at(root), platform: LINUX, runtime: FakeRuntime.write(dir, LINUX), out: File.join(dir, "dist"), log:).call
      assert_equal "", log.string

      [16, 64, 512].each { |size| File.delete(File.join(root, "art-#{size}.png")) }
      Fledge::Assembly.new(app: Fledge::App.at(root), platform: LINUX, runtime: FakeRuntime.write(dir, LINUX), out: File.join(dir, "dist"), log:).call
      assert_equal "fledge build: warning: the icon has no art-16.png, art-64.png, art-512.png, so Linux desktops scale the nearest size there is\n",
        log.string
      icons = File.join(dir, "dist", "Hello Window-x86_64-linux", "share/icons/hicolor")
      assert_equal %w[128x128 256x256 32x32], Dir.children(icons).sort

      Dir.glob(File.join(root, "art-*.png")).each { |png| File.delete(png) }
      error = assert_raises(Fledge::Error) { assemble(dir, root) }
      assert_includes error.message, "the icon art-16.png does not exist."
    end
  end

  # A windowed app gets its platform's installer by default,
  # written beside its archive from its folder and the runtime's tools
  # folder, which neither the folder nor the archive holds.
  def test_a_windowed_linux_app_gets_an_appimage_from_the_runtimes_tools_folder
    appimage!
    Dir.mktmpdir do |dir|
      runtime = FakeRuntime.write(dir, LINUX, extra: [APPIMAGE_RUNTIME])
      app = Fledge::App.at(WindowedApp.write(dir, installers: nil, opt_in: true))
      assembly = Fledge::Assembly.new(app:, platform: LINUX, runtime:, out: File.join(dir, "dist"))
      archive = assembly.call

      image = File.join(dir, "dist", "Hello Window-x86_64-linux.AppImage")
      assert_equal [image], assembly.beside_archive
      assert_equal APPIMAGE_RUNTIME.content, File.binread(image, APPIMAGE_RUNTIME.content.bytesize)
      refute_path_exists File.join(dir, "dist", "Hello Window-x86_64-linux", "tools")
      assert(tree(unpacked(dir, archive)).none? { |path| path.include?("tools") })
    end
  end

  def test_a_build_without_the_runtimes_tools_fails_and_leaves_nothing
    unix!
    Dir.mktmpdir do |dir|
      error = assert_raises(Fledge::Error) { assemble(dir, WindowedApp.write(dir, installers: nil, opt_in: true)) }

      assert_includes error.message, "the runtime has no tools/appimage-runtime"
      assert_empty left_in(dir)
    end
  end

  # A Mac app's links are what the build says they are, with
  # codesign recorded rather than run, so that every computer whose disk
  # takes a link checks the archive they go into.
  def test_a_windowed_macos_apps_archive_has_the_bundles_links_and_each_programs
    unix!
    Dir.mktmpdir do |dir|
      root = Programs.write(dir)
      run = Fledge::Command.method(:run)
      archive = nil # : String?

      recording_commands(answer: -> (*command) { (command.first == "codesign") ? "" : run.call(*command, install: nil) }) do
        archive = assemble(dir, root, platform: MACOS)
      end

      # Read block by block: Archive::Headers refuses a link that goes up a
      # folder, as these into Resources do, in an archive it is given.
      found = Zlib::GzipReader.open(archive) do |gzip|
        Gem::Package::TarReader.new(gzip).to_h do |entry|
          header = entry.header
          [entry.full_name.delete_prefix("Game-arm64-darwin/").delete_suffix("/"), [header.typeflag, header.mode, header.linkname]]
        end
      end
      bundle = "Play Game.app/Contents"
      %w[app fledge.cfg lib].each { |name| assert_equal ["2", "../Resources/#{name}"], found.fetch("#{bundle}/MacOS/#{name}").values_at(0, 2) }
      %w[game-cli tui].each do |name|
        assert_equal ["2", "#{bundle.delete_suffix('/Contents')}/Contents/MacOS/#{name}"], found.fetch(name).values_at(0, 2)
        assert_equal ["0", 0o755], found.fetch("#{bundle}/MacOS/#{name}").values_at(0, 1)
      end
      assert_equal ["0", 0o755], found.fetch("#{bundle}/MacOS/Play Game").values_at(0, 1)
    end
  end

  # A .zip for Windows holds no link, so an app with one is refused as soon
  # as the link is to go in, before anything of the app is signed.
  def test_a_link_in_an_app_for_windows_is_refused_before_the_app_is_signed
    Dir.mktmpdir do |dir|
      signing = Object.new
      def signing.sign_folder(_folder) = raise("signed an app that holds a link")
      assembly = Fledge::Assembly.new(app: Fledge::App.at(FakeApp.write(dir)), platform: WINDOWS, runtime: FakeRuntime.write(dir, WINDOWS),
        out: File.join(dir, "dist"), files: [Fledge::Entry.symlink("app/link.rb", "main.rb")], signing:)

      error = assert_raises(Fledge::Error) { assembly.call }

      assert_match(%r{\AHello-x64-mingw-ucrt/app/link\.rb is a symbolic link, }, error.message)
    end
  end

  # A console app on macOS stays a folder with the launcher as it came.
  def test_a_console_macos_app_is_a_folder
    unix!
    Dir.mktmpdir do |dir|
      assemble(dir, FakeApp.write(dir), platform: MACOS)

      assert_equal FakeRuntime::LAUNCHER, File.read(File.join(dir, "dist", "Hello-arm64-darwin", "Hello"))
    end
  end

  # A .zip for Windows holds no symbolic links, and Windows makes them
  # only with privileges, so an app with one is refused.
  def test_a_symlink_in_an_app_for_windows_is_refused_and_nothing_is_left
    unix!
    Dir.mktmpdir do |dir|
      app = FakeApp.write(dir)
      File.symlink("main.rb", File.join(app, "link.rb"))

      error = assert_raises(Fledge::Error) { assemble(dir, app, platform: WINDOWS) }

      assert_equal "Hello-x64-mingw-ucrt/app/link.rb is a symbolic link, which a .zip for Windows cannot hold. " \
        "Replace it with what it points to.", error.message
      assert_empty left_in(dir)
    end
  end

  def test_a_build_replaces_the_previous_one
    unix!
    Dir.mktmpdir do |dir|
      app = FakeApp.write(dir)
      assemble(dir, app)
      stale = File.join(dir, "dist/Hello-x86_64-linux/stale.txt")
      File.write(stale, "old")

      assemble(dir, app)

      refute_path_exists stale
    end
  end

  def test_build_output_inside_the_app_is_not_copied_into_the_app
    unix!
    Dir.mktmpdir do |dir|
      app = FakeApp.write(dir)
      runtime = FakeRuntime.write(dir, LINUX)
      out = File.join(app, "dist")
      2.times { Fledge::Assembly.new(app: Fledge::App.at(app), platform: LINUX, runtime:, out:).call }

      assert_equal ["main.rb"], Dir.children(File.join(out, "Hello-x86_64-linux/app"))
    end
  end

  # The names of what +archive+ holds, as the system's tar lists them.
  def archived(archive)
    out, status = Open3.capture2e(Fledge::Archive.tar, "-tzf", archive)
    assert_predicate status, :success?, out
    out.lines.map { |line| line.chomp.delete_suffix("/") }
  end

  # A build into dist, and then one into out, a folder of its own, ships
  # the project, not the first build.
  def test_a_build_into_another_folder_leaves_out_the_earlier_builds
    unix!
    Dir.mktmpdir do |dir|
      app = FakeApp.write(dir)
      runtime = FakeRuntime.write(dir, LINUX)
      first = Fledge::Assembly.new(app: Fledge::App.at(app), platform: LINUX, runtime:, out: File.join(app, "dist")).call

      second = Fledge::Assembly.new(app: Fledge::App.at(app), platform: LINUX, runtime:, out: File.join(app, "out")).call

      assert_equal ["main.rb"], Dir.children(File.join(app, "out/Hello-x86_64-linux/app"))
      assert_equal %w[Hello-x86_64-linux/app Hello-x86_64-linux/app/main.rb], archived(second).grep(%r{\AHello-x86_64-linux/app(/|\z)})
      assert_equal archived(first).sort, archived(second).sort
      assert_in_delta File.size(first), File.size(second), File.size(first) * 0.05
    end
  end

  def test_builds_into_two_new_folders_ship_neither_in_the_other
    unix!
    Dir.mktmpdir do |dir|
      app = FakeApp.write(dir)
      runtime = FakeRuntime.write(dir, LINUX)
      %w[dist-deb dist-appimage dist-deb].each do |out|
        Fledge::Assembly.new(app: Fledge::App.at(app), platform: LINUX, runtime:, out: File.join(app, out)).call
      end

      %w[dist-deb dist-appimage].each do |out|
        assert_equal ["main.rb"], Dir.children(File.join(app, out, "Hello-x86_64-linux/app")), out
        assert_equal %w[CACHEDIR.TAG Hello-x86_64-linux Hello-x86_64-linux.tar.gz], Dir.children(File.join(app, out)).sort, out
      end
    end
  end

  # A dist folder of the project's own, which no build went to, ships as
  # any other folder does when the build goes elsewhere.
  def test_a_folder_named_dist_that_holds_no_build_ships
    unix!
    Dir.mktmpdir do |dir|
      app = FakeApp.write(dir)
      FileUtils.mkdir_p(File.join(app, "dist"))
      File.write(File.join(app, "dist/index.html"), "the app's own")
      runtime = FakeRuntime.write(dir, LINUX)

      Fledge::Assembly.new(app: Fledge::App.at(app), platform: LINUX, runtime:, out: File.join(dir, "builds")).call

      assert_equal "the app's own", File.read(File.join(dir, "builds/Hello-x86_64-linux/app/dist/index.html"))
      refute_path_exists File.join(app, "dist/CACHEDIR.TAG")
    end
  end

  def test_an_app_named_like_a_runtime_folder_is_refused_and_nothing_is_left
    unix!
    Dir.mktmpdir do |dir|
      app = FakeApp.write(dir, "lib")
      File.write(File.join(app, "fledge.kdl"), "name \"LIB\"\n")

      error = assert_raises(Fledge::Error) { assemble(dir, app) }

      assert_equal "an app named LIB would collide with the runtime's lib. Give it another name.", error.message
      assert_empty left_in(dir)
    end
  end

  def test_an_app_named_app_or_fledge_cfg_is_refused
    Dir.mktmpdir do |dir|
      { "App" => "its own app folder", "fledge.cfg" => "the file that says what it runs" }.each do |name, what|
        app = FakeApp.write(dir, "x#{name.size}")
        File.write(File.join(app, "fledge.kdl"), "name #{name.inspect}\n")

        error = assert_raises(Fledge::Error, name) { assemble(dir, app, runtime: "unused.tar.gz") }
        assert_equal "an app named #{name} would collide with #{what}. Give it another name.", error.message
      end
    end
  end

  def test_an_entry_point_fledge_cfg_cannot_hold_is_refused
    unix!
    Dir.mktmpdir do |dir|
      app = FakeApp.write(dir)
      File.write(File.join(app, " spaced.rb"), "")

      error = assert_raises(Fledge::Error) { assemble(dir, File.join(app, " spaced.rb")) }
      assert_equal "\" spaced.rb\" can't be an app's program or Gemfile: its name begins or ends with a space, or holds a line break",
        error.message
    end
  end

  def test_a_runtime_without_a_launcher_is_refused
    unix!
    Dir.mktmpdir do |dir|
      runtime = FakeRuntime.pack(File.join(dir, "empty.tar.gz"), "top", [Fledge::Entry.file("README", ""), FakeRuntime.sbom({})])

      error = assert_raises(Fledge::Error) { assemble(dir, FakeApp.write(dir), runtime:) }
      assert_equal "#{runtime} is not a Fledge runtime: it has no launcher", error.message
    end
  end

  def test_a_runtime_with_two_top_folders_is_refused
    unix!
    Dir.mktmpdir do |dir|
      stage = File.join(dir, "stage")
      Fledge::Entry.file("a/launcher", "", mode: 0o755).write_into(stage)
      Fledge::Entry.file("b/x", "").write_into(stage)
      runtime = File.join(dir, "two.tar.gz")
      out, status = Open3.capture2e("tar", "-czf", runtime, "-C", stage, "a", "b")
      assert_predicate status, :success?, out

      Thread.current[ChildrenListedBackwards::KEY] = true
      error = assert_raises(Fledge::Error) { assemble(dir, FakeApp.write(dir), runtime:) }
      assert_equal "#{runtime} is not a Fledge runtime: it holds both a/ and b", error.message
    ensure
      Thread.current[ChildrenListedBackwards::KEY] = nil
    end
  end

  def test_a_runtime_holding_an_app_or_a_fledge_cfg_is_refused
    unix!
    Dir.mktmpdir do |dir|
      { "app/main.rb" => "an app folder", "fledge.cfg" => "a fledge.cfg" }.each do |path, what|
        runtime = FakeRuntime.write(dir, LINUX, extra: [Fledge::Entry.file(path, "")])

        error = assert_raises(Fledge::Error, path) { assemble(dir, FakeApp.write(dir), runtime:) }
        assert_equal "#{runtime} is not a Fledge runtime: it holds #{what}", error.message
      end
    end
  end

  def test_the_base_name_is_name_dash_platform
    Dir.mktmpdir do |dir|
      assembly = Fledge::Assembly.new(app: Fledge::App.at(FakeApp.write(dir)), platform: LINUX, runtime: "r", out: "/o")

      assert_equal "Hello-x86_64-linux", assembly.base_name
    end
  end

  # Every program of a project shares its gems, so the line is the whole
  # app's, before the programs' sections.
  def test_every_program_of_an_app_needs_the_same_macos
    Dir.mktmpdir do |dir|
      config = Fledge::Assembly.launch_config(Fledge::App.at(Programs.write(dir)), macos_minimum: "27.0")

      assert_equal ["macos_minimum = 27.0\n"], config.lines.grep(/^macos_minimum/)
      assert_operator config.index("macos_minimum"), :<, config.index("[")
    end
  end

  # The launcher compares this with the Mac it starts on.
  def test_fledge_cfg_says_the_macos_an_app_needs_when_it_is_newer_than_the_runtimes
    unix!
    Dir.mktmpdir do |dir|
      platform = Fledge::Platform.find("arm64-darwin")
      app = FakeApp.write(dir)

      configs = [platform, platform.needing_macos("27.0")].map do |needing|
        assemble(dir, app, platform: needing)
        File.read(File.join(dir, "dist/Hello-arm64-darwin/fledge.cfg"))
      end

      assert_equal ["", "macos_minimum = 27.0\n"], configs.map { |config| config[/^macos_minimum.*\n/].to_s }
    end
  end

  # The build gives the bundle the keys it read from the project's list. A
  # disk that keeps no links, and a seal and installers of none, so that
  # every computer assembles the same bundle.
  def test_a_windowed_mac_apps_info_plist_has_the_projects_keys
    Dir.mktmpdir do |dir|
      app = WindowedApp.write(dir)
      seal = -> (_bundle, unwritten:) {}

      assemble(dir, app, platform: MACOS, seal:, disk: Fledge::Disk::FromGit.new, project_keys: { "LSUIElement" => true })

      plist = File.join(dir, "dist/Hello Window-arm64-darwin/Hello Window.app/Contents/Info.plist")
      assert Fledge::PropertyList.read(File.binread(plist)).fetch("LSUIElement")
    end
  end
end
