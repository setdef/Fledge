# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/deb"
require "open3"
require "rbconfig"

# dpkg, the program that installs a .deb on Debian and Ubuntu, installing
# and removing one that Fledge::Deb wrote, in an empty root of its own.
# Without dpkg the test skips, unless FLEDGE_REQUIRE_DPKG_DEB is set, as CI
# sets it on Linux.
class DebDpkgTest < Minitest::Test
  include DebHelpers

  # A package of this computer's architecture, which dpkg installs.
  HOST = (RbConfig::CONFIG["host_cpu"] == "aarch64") ? ARM : X86

  # Names a ustar header can't hold, or that are not ASCII, links, one of
  # them to a long target, and an empty folder: what a pax header, which
  # dpkg refuses, would carry. dpkg lists them all, and removing the
  # package leaves nothing.
  def test_dpkg_installs_and_removes_a_package_with_long_names_links_and_an_empty_folder
    need_dpkg
    long = "#{'d' * 120}/é #{'f' * 120}"
    target = "t" * 150
    Dir.mktmpdir do |dir|
      shipped = [Fledge::Entry.file(long, "x"), Fledge::Entry.symlink("long", target), Fledge::Entry.directory("empty")]
      deb = build(dir, platform: HOST, shipped:)
      root = empty_root(dir)

      dpkg(dir, root, "--install", deb)

      app = File.join(root, "usr/lib/com.example.myapp")
      assert_equal "x", File.read(File.join(app, long))
      assert_equal target, File.readlink(File.join(app, "long"))
      assert File.directory?(File.join(app, "empty"))
      assert File.executable?(File.join(app, "My App"))
      assert_includes dpkg(dir, root, "--listfiles", "com.example.myapp"), "/usr/lib/com.example.myapp/#{long}\n".b

      dpkg(dir, root, "--remove", "com.example.myapp")

      refute_path_exists app
    end
  end

  # A console app's command is a link in /usr/bin that leads to the
  # program in its folder, a newer version upgrades it, and removing the
  # package takes it away.
  def test_dpkg_installs_upgrades_and_removes_a_console_apps_command
    need_dpkg
    Dir.mktmpdir do |dir|
      root = empty_root(dir)
      command = File.join(root, "usr/bin/greet")

      dpkg(dir, root, "--install", console_deb(dir, "1.0.0"))

      assert_equal "../lib/greet/greet", File.readlink(command)
      assert_equal "launcher", File.read(command)

      dpkg(dir, root, "--install", console_deb(dir, "1.1.0"))

      assert_equal "launcher", File.read(command)

      dpkg(dir, root, "--remove", "greet")

      refute File.symlink?(command)
      refute_path_exists File.join(root, "usr/lib/greet")
    end
  end

  # dpkg would replace a file that no package owns, such as an
  # alternative's link, without a word, and one in /bin where /usr is
  # merged, so the package refuses, and says what is there.
  def test_the_console_apps_package_refuses_to_take_the_place_of_a_command
    need_dpkg
    %w[usr/bin usr/sbin usr/games bin sbin].each do |folder|
      Dir.mktmpdir do |dir|
        root = empty_root(dir)
        other = File.join(root, folder, "greet")
        FileUtils.mkdir_p(File.dirname(other))
        File.write(other, "theirs")

        out = refused(dir, root, console_deb(dir, "1.0.0"))

        assert_includes out, "greet: not installing: /#{folder}/greet is there already, and is not this app's.", folder
        assert_equal "theirs", File.read(other), folder
        refute_path_exists File.join(root, "usr/lib/greet/greet"), folder
      end
    end
  end

  # To apt, a distribution's package and the app's of one name are one, so
  # the app's would replace theirs as an upgrade.
  def test_the_console_apps_package_refuses_to_replace_another_package_of_its_name
    need_dpkg
    Dir.mktmpdir do |dir|
      root = empty_root(dir)
      install_theirs(dir, root, maintainer: "Them")

      out = refused(dir, root, console_deb(dir, "1.0.0"))

      assert_includes out, "greet: not installing: another package named greet is installed, published by Them, " \
        "which this app would replace. To install the app, first run: apt remove greet"
      assert_equal "theirs", File.read(File.join(root, "usr/share/greet-theirs"))
    end
  end

  # Another publisher's app of the same name is not this app either.
  def test_the_console_apps_package_refuses_to_replace_another_publishers_app_of_its_name
    need_dpkg
    Dir.mktmpdir do |dir|
      root = empty_root(dir)
      dpkg(dir, root, "--install", console_deb(dir, "1.0.0", publisher: "Alice", identifier: "com.example.alice"))

      [console_deb(dir, "2.0.0", publisher: "Bob"), console_deb(dir, "2.0.0", publisher: "Bob", identifier: "com.example.bob")].each do |deb|
        out = refused(dir, root, deb)

        assert_includes out, "greet: not installing: another package named greet is installed, published by Alice,"
      end
      assert_includes dpkg(dir, root, "--status", "greet"), "Version: 1.0.0\n"
    end
  end

  def test_a_new_version_upgrades_the_app_though_its_commands_changed
    need_dpkg
    Dir.mktmpdir do |dir|
      root = empty_root(dir)
      dpkg(dir, root, "--install", console_deb(dir, "1.0.0", commands: %w[alibi server]))

      dpkg(dir, root, "--install", console_deb(dir, "1.1.0", commands: %w[watch alibi]))

      assert_equal "../lib/greet/watch", File.readlink(File.join(root, "usr/bin/watch"))
      refute File.symlink?(File.join(root, "usr/bin/server"))
    end
  end

  # An identifier of any of its programs spares people who have the app when
  # its developer changes the publisher.
  def test_a_new_publisher_upgrades_the_app_whose_identifier_it_has
    need_dpkg
    Dir.mktmpdir do |dir|
      root = empty_root(dir)
      dpkg(dir, root, "--install", console_deb(dir, "1.0.0", publisher: "Alice", identifier: "com.example.Greet"))

      dpkg(dir, root, "--install", console_deb(dir, "1.1.0", publisher: "Alice, Inc.", identifier: "com.example.greet"))

      assert_includes dpkg(dir, root, "--status", "greet"), "Version: 1.1.0\n"
    end
  end

  # The script runs as root and holds the publisher's text, so no shell may
  # read any of it as more than text.
  def test_a_publisher_of_shell_syntax_is_only_text
    need_dpkg
    Dir.mktmpdir do |dir|
      root = empty_root(dir)
      publisher = "O'Brien $(exit 3) `exit 3` \"A\\nd\" 100% Café;"
      dpkg(dir, root, "--install", console_deb(dir, "1.0.0", publisher:))

      dpkg(dir, root, "--install", console_deb(dir, "1.1.0", publisher:))
      out = refused(dir, root, console_deb(dir, "1.2.0", publisher: "Bob"))

      assert_includes out.force_encoding(Encoding::UTF_8), "published by #{publisher}, which"
    end
  end

  # The other package's publisher is somebody else's text, and reaches the
  # terminal of whoever installs, so nothing in it that acts on a terminal
  # may.
  def test_the_refusal_prints_no_control_character_of_the_other_publisher
    need_dpkg
    Dir.mktmpdir do |dir|
      root = empty_root(dir)
      install_theirs(dir, root, maintainer: "Ev\e[31m\u009b2Ji\u202el \\033 Ren\u00e9")

      out = refused(dir, root, console_deb(dir, "1.0.0")).dup.force_encoding(Encoding::UTF_8)

      assert_includes out, "published by Ev[31m2Jil \\033 René,"
    end
  end

  # The .deb of version +version+ of the console app greet, in +dir+, by
  # +publisher+, with the commands +commands+, the first of which has
  # +identifier+.
  private def console_deb(dir, version, publisher: "x", identifier: nil, commands: ["greet"])
    build = File.join(dir, "#{version}-#{@builds = @builds.to_i + 1}")
    project = File.join(build, "greet")
    FileUtils.mkdir_p(project)
    commands.each { |command| File.write(File.join(project, "#{command}.rb"), "") }
    File.write(File.join(project, "fledge.kdl"), console_kdl(version, publisher:, identifier:, commands:))
    folder = File.join(build, "greet-#{HOST}")
    entries = [*commands.map { |command| Fledge::Entry.file(command, "launcher", mode: 0o755) }, Fledge::Entry.file("fledge.cfg", "entry = main.rb\n")]
    entries.each { |entry| entry.write_into(folder) }
    Fledge::Installers.write("deb", app: Fledge::App.at(project), folder:, platform: HOST, tools: nil, glibc: "2.28", timestamped: false,
      known: entries.to_h { |entry| [entry.path, entry] })
  end

  private def console_kdl(version, publisher:, identifier:, commands:)
    programs = commands.map { |command| "program \"#{command}.rb\" name=\"#{command}\"" }
    programs[0] += " identifier=\"#{identifier}\"" if identifier
    "name \"greet\"\nversion \"#{version}\"\ninstallers deb\ndescription \"x\"\npublisher #{kdl_string(publisher)}\n#{programs.join("\n")}\n"
  end

  # +text+ as a KDL string, with its quotes, backslashes, and control
  # characters escaped.
  private def kdl_string(text)
    escaped = text.gsub(/["\\]/) { |found| "\\#{found}" }.gsub(/[[:cntrl:]]/) { |found| format("\\u{%x}", found.ord) }
    "\"#{escaped}\""
  end

  # A package named greet that Fledge didn't write, installed into +root+,
  # by +maintainer+.
  private def install_theirs(dir, root, maintainer:)
    theirs = File.join(dir, "theirs")
    FileUtils.mkdir_p([File.join(theirs, "DEBIAN"), File.join(theirs, "usr/share")])
    File.write(File.join(theirs, "DEBIAN/control"), "Package: greet\nVersion: 0.1\nArchitecture: all\nMaintainer: #{maintainer}\nDescription: x\n")
    File.write(File.join(theirs, "usr/share/greet-theirs"), "theirs")
    out, status = Open3.capture2e("dpkg-deb", "--root-owner-group", "--build", theirs, "#{theirs}.deb")
    assert_predicate status, :success?, out
    dpkg(dir, root, "--install", "#{theirs}.deb")
  end

  # What dpkg says when it refuses to install +deb+ into +root+.
  private def refused(dir, root, deb)
    out, status = run_dpkg(dir, root, "--install", deb)
    refute_predicate status, :success?, out
    out
  end

  # An empty root for dpkg to install into, in +dir+.
  private def empty_root(dir)
    root = File.join(dir, "root")
    %w[info updates].each { |folder| FileUtils.mkdir_p(File.join(root, "var/lib/dpkg", folder)) }
    File.write(File.join(root, "var/lib/dpkg/status"), "")
    root
  end

  private def need_dpkg
    return if system("dpkg", "--version", out: File::NULL, err: File::NULL)

    message = "dpkg, of Debian, installs a .deb"
    ENV["FLEDGE_REQUIRE_DPKG_DEB"] ? flunk(message) : skip(message)
  end

  # Runs dpkg on the empty root +root+, which holds nothing the package
  # depends on, and needs no root account for it.
  private def dpkg(dir, root, *)
    out, status = run_dpkg(dir, root, *)
    assert_predicate status, :success?, out
    out
  end

  private def run_dpkg(dir, root, *)
    Open3.capture2e("dpkg", "--root=#{root}", "--log=#{File.join(dir, 'dpkg.log')}", "--force-not-root", "--force-depends",
      "--force-script-chrootless", *, binmode: true)
  end
end
