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
  # program in its folder, and removing the package takes it away.
  def test_dpkg_installs_and_removes_a_console_apps_command
    need_dpkg
    Dir.mktmpdir do |dir|
      project = File.join(dir, "greet")
      FileUtils.mkdir_p(project)
      File.write(File.join(project, "main.rb"), "")
      File.write(File.join(project, "fledge.kdl"), "name \"greet\"\ninstallers deb\n")
      folder = File.join(dir, "greet-#{HOST}")
      entry = Fledge::Entry.file("greet", "launcher", mode: 0o755)
      entry.write_into(folder)
      deb = Fledge::Installers.write("deb", app: Fledge::App.at(project), folder:, platform: HOST, tools: nil, glibc: "2.28", timestamped: false,
        known: { "greet" => entry })
      root = empty_root(dir)

      dpkg(dir, root, "--install", deb)

      command = File.join(root, "usr/bin/greet")
      assert_equal "../lib/greet/greet", File.readlink(command)
      assert_equal "launcher", File.read(command)

      dpkg(dir, root, "--remove", "greet")

      refute File.symlink?(command)
      refute_path_exists File.join(root, "usr/lib/greet")
    end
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
    out, status = Open3.capture2e("dpkg", "--root=#{root}", "--log=#{File.join(dir, 'dpkg.log')}", "--force-not-root", "--force-depends",
      "--force-script-chrootless", *, binmode: true)
    assert_predicate status, :success?, out
    out
  end
end
