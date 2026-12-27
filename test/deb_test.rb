# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/deb"
require_relative "support/binaries"

# Fledge::Deb, which writes a .deb of the built app's folder on every
# system, read back as deb(5) describes it (test/support/deb.rb).
# test/integration/deb_dpkg_test.rb has dpkg install one, and
# test/integration/deb_dependencies_test.rb covers what a gem's compiled
# extension makes it depend on.
class DebTest < Minitest::Test
  include DebHelpers

  # Policy 5.6: a package name is lower case letters, digits, plus, minus,
  # and full stops; the identifier's letters are lower-cased.
  def test_the_control_file_comes_from_what_fledge_yml_says
    Dir.mktmpdir do |dir|
      deb = build(dir)

      assert_equal "com.example.myapp", field(deb, "Package")
      assert_equal "1.2.3", field(deb, "Version")
      assert_equal "amd64", field(deb, "Architecture")
      assert_equal "Example, Inc.", field(deb, "Maintainer")
      assert_equal "My App", field(deb, "Description")
      assert_equal "libc6 (>= 2.28)", field(deb, "Depends")
      assert_equal "optional", field(deb, "Priority")
      assert_operator field(deb, "Installed-Size").to_i, :>, 0
    end
  end

  # A windowed app's package has no script and no license field: it is the
  # package it was before a console app could have one.
  def test_a_windowed_apps_package_has_a_control_file_alone
    Dir.mktmpdir do |dir|
      deb = build(dir, identity: identity(license: "MIT"))

      assert_equal %w[./ ./control], entries(deb, "control.tar.gz").map(&:name)
      assert_equal "", field(deb, "License")
    end
  end

  # A gem's compiled file needs the glibc it was compiled with, which may
  # be newer than the runtime's floor: the package depends on the glibc
  # the build read from the app's files and recorded
  # (NativeBuild::Floors.glibc), so apt refuses an older system, saying
  # why, rather than the app failing to load the file there. The package
  # reads no file for it, so a .deb made with no objdump at hand says
  # the same.
  def test_glibc_is_the_one_the_build_read_from_the_apps_files
    Dir.mktmpdir do |dir|
      deb = build(dir, glibc: "2.41", files: { "plain.so" => Binaries.elf(needed: %w[libc.so.6]) })

      assert_equal "libc6 (>= 2.41)", field(deb, "Depends")
    end
  end

  # A typelib fledge.kdl lists is a dependency on the package named for
  # it as Debian's GObject introspection packages are, gir1.2- and the
  # namespace and version in lower case, which the package that holds
  # it is or provides: Gdk-4.0's is gir1.2-gtk-4.0, which provides
  # gir1.2-gdk-4.0.
  def test_a_typelib_listed_as_the_distributions_is_a_dependency_on_its_package
    Dir.mktmpdir do |dir|
      deb = build(dir, system_typelibs: %w[Gtk-4.0 Gdk-4.0 GdkPixbuf-2.0])

      assert_equal "libc6 (>= 2.28), gir1.2-gtk-4.0, gir1.2-gdk-4.0, gir1.2-gdkpixbuf-2.0", field(deb, "Depends")
    end
  end

  # Debian's GObject introspection mini-policy, section 2: an underscore
  # in the namespace becomes a hyphen, as a package name has none, and a
  # typelib listed twice is one dependency.
  def test_a_typelib_package_name_replaces_underscores_and_is_named_once
    assert_equal %w[gir1.2-gtk-4.0 gir1.2-foo-bar-1.0], Fledge::Deb.typelib_packages(%w[Gtk-4.0 Foo_Bar-1.0 Gtk-4.0])
  end

  # A relationship fledge.kdl lists in linux's deb-depends goes into
  # Depends as written, after what the build found, for a library that
  # only the app's Ruby opens, which no compiled file names. One the
  # build found already, or listed twice, is named once.
  def test_a_listed_dependency_is_written_into_depends_after_the_others
    Dir.mktmpdir do |dir|
      deb = build(dir, system_typelibs: %w[Gtk-4.0], deb_depends: ["libgtk-4-1 (>= 4.6)", "libadwaita-1-0 | libadwaita-1-0t64", "gir1.2-gtk-4.0", "libgtk-4-1 (>= 4.6)"])

      assert_equal "libc6 (>= 2.28), gir1.2-gtk-4.0, libgtk-4-1 (>= 4.6), libadwaita-1-0 | libadwaita-1-0t64", field(deb, "Depends")
    end
  end

  # Policy 5.6.13 and 5.6.23: the description is the synopsis, the long
  # description its extended lines, and the homepage a field of its own.
  def test_the_description_and_homepage_are_the_packages
    Dir.mktmpdir do |dir|
      about = { description: "Says hello", long_description: "A window.\n\nIt says\thello.\n", homepage: "https://example.com/my-app" }
      deb = build(dir, identity: identity(**about))
      assert_equal "Says hello\n A window.\n .\n It says hello.", field(deb, "Description")
      assert_equal "https://example.com/my-app", field(deb, "Homepage")
    end
    Dir.mktmpdir { |dir| assert_equal "", field(build(dir), "Homepage") }
  end

  # Policy 12.5 and 12.7: the license text, uncompressed, as the
  # package's copyright file, and the changelog as changelog.gz, by
  # gzip -9 -n, with no name or time in it; neither without the keys.
  def test_the_license_and_changelog_are_the_packages_documents
    Dir.mktmpdir do |dir|
      changelog = File.join(dir, "CHANGES.txt")
      File.write(changelog, "My App 1.2.3\n\n  * Says hello.\n")
      app, known = folder(dir, identity)
      deb = Fledge::Deb.write(identity:, folder: app, known:, platform: X86, to: File.join(dir, "My App.deb"), glibc: "2.28",
        license: "Copyright © 2026 Me\n", changelog:)
      doc = "./usr/share/doc/com.example.myapp"
      copyright = installed(deb, "#{doc}/copyright")
      assert_equal [0o644, "root/root", "Copyright © 2026 Me\n".b], [copyright.mode, copyright.owner, copyright.content]
      assert_equal [0o644, "root/root"], [installed(deb, "#{doc}/changelog.gz").mode, installed(deb, "#{doc}/changelog.gz").owner]
      refute_includes names(deb), "#{doc}/changelog"
      gz = installed(deb, "#{doc}/changelog.gz").content
      assert_equal [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 2], gz.bytes.first(9), "gzip -n -9: no name, no time, the best compression"
      assert_equal File.binread(changelog), Zlib.gunzip(gz)
    end
    Dir.mktmpdir { |dir| assert_empty names(build(dir)).grep(%r{usr/share/doc}) }
  end

  def test_an_extended_description_is_written_as_policy_asks
    assert_equal " One.\n .\n Two,\n   indented.\n", Fledge::Deb.extended("\nOne.\n\nTwo,\n  indented.  \n")
    assert_equal "", Fledge::Deb.extended(nil)
  end

  def test_an_arm_platform_is_arm64_and_a_pre_release_sorts_before_its_release
    Dir.mktmpdir do |dir|
      deb = build(dir, identity: identity(version: "1.2.3.pre.4"), platform: ARM)

      assert_equal "arm64", field(deb, "Architecture")
      assert_equal "1.2.3~pre.4", field(deb, "Version")
    end
  end

  def test_a_prerelease_keeps_its_spelling_after_a_tilde_so_it_sorts_before_its_release
    assert_equal "2.10.3~beta.1", Fledge::Deb.version("2.10.3-beta.1")
    assert_equal "1.2.3~rc1", Fledge::Deb.version("1.2.3-rc1")
    assert_equal "1.2.3~pre.4", Fledge::Deb.version("1.2.3-pre.4")
    assert_equal "1.2.3~beta.2", Fledge::Deb.version("1.2.3.beta.2")
    assert_equal "1.2.3", Fledge::Deb.version("1.2.3")
  end

  # RubyGems reads a hyphen before a digit as the start of a prerelease too,
  # so 1.2.3-1 sorts before 1.2.3, not after it as 1.2.3.1 would.
  def test_a_numeric_prerelease_after_a_hyphen_still_sorts_before_its_release
    assert_equal "1.2.3~pre.1", Fledge::Deb.version("1.2.3-1")
    assert_equal "1.2.3~alpha.1", Fledge::Deb.version("1.2.3-alpha-1")
  end

  def test_with_no_publisher_the_maintainer_is_the_apps_name
    Dir.mktmpdir do |dir|
      assert_equal "My App", field(build(dir, identity: identity(publisher: nil)), "Maintainer")
    end
  end

  # The app goes under /usr/lib/PACKAGE (policy 9.1.1 allows a mixture of
  # files there); its desktop entry and icons go where desktops look.
  def test_the_app_the_desktop_entry_and_the_icons_are_installed_where_a_desktop_finds_them
    Dir.mktmpdir do |dir|
      FakeRuntime.icons(dir)
      deb = build(dir, identity: identity(icon: Fledge::Icon.new(base: File.join(dir, "icon"), name: "icon")))

      app = "./usr/lib/com.example.myapp"
      assert_equal ["0", 0o755], [installed(deb, "#{app}/My App").type, installed(deb, "#{app}/My App").mode]
      assert_equal ["2", "bin/ruby"], [installed(deb, "#{app}/ruby/ruby").type, installed(deb, "#{app}/ruby/ruby").link]
      [
        "#{app}/notices/NOTICES.txt",
        "./usr/share/applications/com.example.MyApp.desktop",
        "./usr/share/icons/hicolor/256x256/apps/com.example.MyApp.png",
      ].each { |name| assert_includes names(deb), name }
      assert_empty names(deb).grep(%r{\A#{Regexp.escape(app)}/(com\.example\.MyApp\.desktop|share)})
      assert_equal ["root/root"], entries(deb).map(&:owner).uniq
      assert_equal %w[debian-binary control.tar.gz data.tar.gz], ar(deb).keys
      assert_equal "2.0\n", ar(deb).fetch("debian-binary")
    end
  end

  # dpkg takes each folder before what it holds, with GNU's records for a
  # name or a link's target that a ustar header can't hold, and no pax
  # header, which it refuses (dpkg 1.23.7).
  def test_long_and_non_ascii_names_are_written_as_dpkg_reads_them
    name = "#{'d' * 120}/é#{'f' * 120}"
    target = "t" * 150
    Dir.mktmpdir do |dir|
      shipped = [Fledge::Entry.file(name, "x"), Fledge::Entry.symlink("long", target)]
      deb = build(dir, shipped:)

      assert_equal "x", installed(deb, "./usr/lib/com.example.myapp/#{name}").content
      assert_equal target, installed(deb, "./usr/lib/com.example.myapp/long").link
      assert_empty entries(deb).map(&:type) - %w[0 2 5]
      listed = names(deb)
      assert_equal "./", listed.first
      listed.drop(1).each_with_index do |each, at|
        assert_includes listed.take(at + 1), "#{File.dirname(each.delete_suffix('/'))}/", "#{each} comes after its folder"
      end
    end
  end

  # One writer makes the package on every system, so that the same app's
  # package has the same bytes wherever and whenever it is built.
  def test_the_same_app_makes_the_same_bytes_whenever_and_under_whatever_umask_it_is_built
    Dir.mktmpdir do |dir|
      first, second = %w[first second].map { |each| File.join(dir, each).tap { |path| FileUtils.mkdir_p(path) } }
      one = build(first)
      mask = File.umask(0o002)
      begin
        app, known = folder(second, identity)
        Dir.glob("**/*", base: app).each { |path| File.utime(Time.at(0), Time.at(0), File.join(app, path)) }
        two = Fledge::Deb.write(identity:, folder: app, known:, platform: X86, to: File.join(second, "two.deb"), glibc: "2.28")
      ensure
        File.umask(mask)
      end

      assert_equal File.binread(one), File.binread(two)
    end
  end

  # A package says one time in every place deb(5) has one: the one
  # SOURCE_DATE_EPOCH gives a build.
  def test_the_time_a_build_is_given_dates_every_entry_and_header
    Dir.mktmpdir do |dir|
      deb = build(dir, time: 1_700_000_000)
      bytes = File.binread(deb)
      members = ar(deb)

      assert_equal ["1700000000"] * 3, bytes.scan(/(?:debian-binary|control\.tar\.gz|data\.tar\.gz) +(\d+)/n).flatten
      %w[control.tar.gz data.tar.gz].each do |member|
        assert_equal 1_700_000_000, members.fetch(member).byteslice(4, 4).unpack1("V"), "#{member}'s gzip header"
        assert_equal [1_700_000_000], entries(deb, member).map(&:time).uniq, member
      end
    end
  end

  def test_the_desktop_entry_runs_the_program_by_its_installed_path
    Dir.mktmpdir do |dir|
      FakeRuntime.icons(dir)
      deb = build(dir, identity: identity(icon: Fledge::Icon.new(base: File.join(dir, "icon"), name: "icon")))
      entry = installed(deb, "./usr/share/applications/com.example.MyApp.desktop").content

      assert_includes entry, "Exec=\"/usr/lib/com.example.myapp/My App\"\n"
      assert_includes entry, "Icon=com.example.MyApp\n"
    end
  end

  # A computer of any system writes the package, and one with no
  # dpkg-shlibdeps says which libraries it couldn't find the packages of.
  def test_a_computer_without_dpkg_shlibdeps_says_which_packages_depends_lacks
    Dir.mktmpdir do |dir|
      needs = Binaries.elf(needed: %w[libc.so.6 libcrypt.so.2 libxml2.so.2 libown.so])
      shipped = [Fledge::Entry.file("lib/libown.so", Binaries.elf(needed: %w[libc.so.6]))]
      log = StringIO.new
      deb = with_path(dir) do
        build(dir, files: { "wrapper.so" => needs }, shipped:, system_libraries: ["libxml2.so.2"], deb_depends: ["libxml2"], log:)
      end

      assert_equal "libc6 (>= 2.28), libxml2", field(deb, "Depends")
      assert_equal "fledge build: warning: the .deb's Depends lacks the packages of libcrypt.so.2, libxml2.so.2, since this computer has no " \
        "dpkg-shlibdeps to work them out. Name each one's package in deb-depends, in fledge.kdl's linux node, such as " \
        "linux { deb-depends \"libgtk-3-0\" }, or build on Debian or Ubuntu with dpkg-dev installed.\n", log.string
    end
  end

  # On a computer of the app's platform, dpkg-shlibdeps's answer is the
  # package's, and its failure the build's. A computer of another platform
  # may lack the app's libraries, so there the build goes on, and says so.
  def test_a_dpkg_shlibdeps_that_fails_fails_a_build_and_is_reported_by_one_for_another_platform
    Dir.mktmpdir do |dir|
      build_with = lambda do |exit_status, cross:, log: nil|
        bin = shlibdeps(dir, exit_status)
        with_path(bin) do
          shipped = [Fledge::Entry.file("lib/libraylib.so.600", Binaries.elf(needed: %w[libc.so.6], soname: "libraylib.so.600"))]
          build(File.join(dir, "#{exit_status}-#{cross}-#{!log.nil?}"), files: { "wrapper.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]) },
            shipped:, system_libraries: ["libxml2.so.2"], cross:, log:)
        end
      end

      assert_equal "libc6 (>= 2.28), libxml2 (>= 2.9)", field(build_with.call(0, cross: false), "Depends")
      error = assert_raises(Fledge::Error) { build_with.call(3, cross: false) }
      assert_includes error.message, "dpkg-shlibdeps failed"

      assert_equal "libc6 (>= 2.28)", field(build_with.call(3, cross: true), "Depends")
      log = StringIO.new
      assert_equal "libc6 (>= 2.28)", field(build_with.call(3, cross: true, log:), "Depends")
      assert_includes log.string, "lacks the packages of libxml2.so.2, since dpkg-shlibdeps couldn't work them out on this computer: dpkg-shlibdeps failed"
    end
  end

  # With no gem that needs a listed library, there is nothing to work out.
  def test_a_listed_library_that_no_file_of_the_apps_processor_needs_asks_nothing
    Dir.mktmpdir do |dir|
      log = StringIO.new
      deb = with_path(dir) { build(dir, files: { "wrapper.so" => Binaries.elf(cpu: "aarch64", needed: %w[libz.so.1 libc.so.6]) }, system_libraries: ["libz.so.1"], log:) }

      assert_equal ["libc6 (>= 2.28)", ""], [field(deb, "Depends"), log.string]
    end
  end

  # A folder that holds a stand-in for dpkg-shlibdeps, which finds one
  # package and exits with +exit_status+.
  private def shlibdeps(dir, exit_status)
    bin = File.join(dir, "bin-#{exit_status}")
    FileUtils.mkdir_p(bin)
    name, text = if Gem.win_platform?
      ["dpkg-shlibdeps.cmd", "@echo shlibs:Depends=libxml2 (^>= 2.9)\r\n@exit /b #{exit_status}\r\n"]
    else
      ["dpkg-shlibdeps", "#!/bin/sh\necho 'shlibs:Depends=libxml2 (>= 2.9)'\nexit #{exit_status}\n"]
    end
    File.binwrite(File.join(bin, name), text)
    File.chmod(0o755, File.join(bin, name))
    bin
  end

  private def with_path(path)
    before = ENV.fetch("PATH")
    ENV["PATH"] = path
    yield
  ensure
    ENV["PATH"] = before
  end
end
