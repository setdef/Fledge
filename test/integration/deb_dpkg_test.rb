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
      theirs = File.join(dir, "theirs")
      FileUtils.mkdir_p([File.join(theirs, "DEBIAN"), File.join(theirs, "usr/share")])
      File.write(File.join(theirs, "DEBIAN/control"), "Package: greet\nVersion: 0.1\nArchitecture: all\nMaintainer: x\nDescription: x\n")
      File.write(File.join(theirs, "usr/share/greet"), "theirs")
      out, status = Open3.capture2e("dpkg-deb", "--root-owner-group", "--build", theirs, "#{theirs}.deb")
      assert_predicate status, :success?, out
      dpkg(dir, root, "--install", "#{theirs}.deb")

      out = refused(dir, root, console_deb(dir, "1.0.0"))

      assert_includes out, "greet: not installing: another package named greet is installed"
      assert_equal "theirs", File.read(File.join(root, "usr/share/greet"))
    end
  end

  # The .deb of version +version+ of the console app greet, in +dir+.
  private def console_deb(dir, version)
    project = File.join(dir, version, "greet")
    FileUtils.mkdir_p(project)
    File.write(File.join(project, "main.rb"), "")
    File.write(File.join(project, "fledge.kdl"), "name \"greet\"\nversion \"#{version}\"\ninstallers deb\n" \
      "description \"x\"\npublisher \"x\"\nlicense \"MIT\"\nhomepage \"https://example.com\"\n")
    folder = File.join(dir, version, "greet-#{HOST}")
    entries = [Fledge::Entry.file("greet", "launcher", mode: 0o755), Fledge::Entry.file("fledge.cfg", "entry = main.rb\n")]
    entries.each { |entry| entry.write_into(folder) }
    Fledge::Installers.write("deb", app: Fledge::App.at(project), folder:, platform: HOST, tools: nil, glibc: "2.28", timestamped: false,
      known: entries.to_h { |entry| [entry.path, entry] })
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
