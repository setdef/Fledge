# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/deb"
require_relative "support/binaries"
require_relative "support/rpm_reading"

# Fledge::Rpm, which writes an .rpm of a windowed app's folder on every
# system, read back as rpm describes the format (test/support/rpm_reading.rb).
# test/rpm_commands_test.rb covers a console app's, and
# .github/scripts/deliver-rpm.sh has dnf install one.
class RpmTest < Minitest::Test
  include DebHelpers
  include RpmReading

  APP = "/usr/lib/com.example.myapp"

  # The .rpm of the app that DebHelpers#folder writes, with each of +files+,
  # by its name, in a gem's lib folder, and each Fledge::Entry of +shipped+
  # elsewhere in the app.
  def rpm(dir, identity: self.identity, platform: X86, glibc: "2.28", files: {}, shipped: [], **)
    added = files.map { |name, content| Fledge::Entry.file("lib/ruby/gems/4.1.0/gems/wrapper-1.0.0/lib/#{name}", content) }
    folder, known = folder(dir, identity, [*shipped, *added])
    Fledge::Rpm.write(identity:, folder:, known:, platform:, to: File.join(dir, "My App.rpm"), glibc:, **)
  end

  # What the package requires but the features of rpm that read it.
  def needs(rpm)
    requires(rpm).reject { |each| each.start_with?("rpmlib(") }
  end

  def paths(rpm)
    installed_files(rpm).map(&:path)
  end

  def test_the_header_says_what_fledge_kdl_says
    Dir.mktmpdir do |dir|
      about = { description: "Says  hello", long_description: "A window.\n\nIt says héllo.\n", homepage: "https://example.com/my-app", license: "MIT" }
      rpm = rpm(dir, identity: identity(**about))

      assert_equal ["com.example.myapp", "1.2.3", "1", "x86_64", "linux"], %i[NAME VERSION RELEASE ARCH OS].map { |name| tag(rpm, name) }
      assert_equal ["Says hello", "A window.\n\nIt says héllo.", "Example, Inc.", "MIT", "https://example.com/my-app"],
        %i[SUMMARY DESCRIPTION VENDOR LICENSE URL].map { |name| tag(rpm, name) }
      assert_equal [["com.example.myapp", "com.example.myapp(x86-64)"], ["1.2.3-1"] * 2], [tag(rpm, :PROVIDENAME), tag(rpm, :PROVIDEVERSION)]
      assert_equal "com.example.myapp-1.2.3-1.src.rpm", tag(rpm, :SOURCERPM)
    end
  end

  def test_with_little_said_the_package_says_the_apps_name
    Dir.mktmpdir do |dir|
      rpm = rpm(dir, identity: identity(publisher: nil), platform: ARM)

      assert_equal ["My App", "My App", nil, nil, nil, "aarch64"], %i[SUMMARY DESCRIPTION VENDOR LICENSE URL ARCH].map { |name| tag(rpm, name) }
      assert_equal ["com.example.myapp", "com.example.myapp(aarch64)"], tag(rpm, :PROVIDENAME)
    end
  end

  # rpm checks each of these before it installs a package.
  def test_the_digests_and_sizes_are_those_of_the_header_and_the_payload
    Dir.mktmpdir do |dir|
      parts = parts(rpm(dir))
      whole = parts.header_bytes + parts.payload

      assert_equal [0xEDABEEDB, 3, 0, 0, "com.example.myapp-1.2.3-1", 5], parts.lead.unpack("NCCnx2Z66x2n")
      assert_equal [Digest::SHA1.hexdigest(parts.header_bytes), Digest::SHA256.hexdigest(parts.header_bytes), Digest::MD5.digest(whole)],
        parts.signature.values_at(269, 273, 1004)
      assert_equal [[whole.bytesize], [Zlib.gunzip(parts.payload).bytesize]], parts.signature.values_at(1000, 1007)
      assert_equal [Digest::SHA256.hexdigest(parts.payload)], parts.header[TAGS.fetch(:PAYLOADSHA256)]
    end
  end

  def test_a_long_name_fits_the_lead
    Dir.mktmpdir do |dir|
      rpm = rpm(dir, identity: identity(identifier: "com.example.#{'a' * 100}"))

      assert_equal ["com.example.#{'a' * 53}", 5], parts(rpm).lead.unpack("x10Z66x2n")
      assert_equal "com.example.#{'a' * 100}", tag(rpm, :NAME)
    end
  end

  def test_the_app_the_desktop_entry_and_the_icons_are_installed_where_a_desktop_finds_them
    Dir.mktmpdir do |dir|
      FakeRuntime.icons(dir)
      rpm = rpm(dir, identity: identity(icon: Fledge::Icon.new(base: File.join(dir, "icon"), name: "icon")))

      assert_equal 0o100755, installed_file(rpm, "#{APP}/My App").mode
      assert_equal [0o120777, "bin/ruby"], [installed_file(rpm, "#{APP}/ruby/ruby").mode, installed_file(rpm, "#{APP}/ruby/ruby").link]
      assert_includes installed_file(rpm, "/usr/share/applications/com.example.MyApp.desktop").content, "Exec=\"#{APP}/My App\"\n"
      assert_includes paths(rpm), "/usr/share/icons/hicolor/256x256/apps/com.example.MyApp.png"
      assert_equal [["root"], ["root"]], [tag(rpm, :FILEUSERNAME).uniq, tag(rpm, :FILEGROUPNAME).uniq]
      assert_nil tag(rpm, :PREIN), "only a console app's package has a script"
    end
  end

  # Removing the package removes each folder that it has, so it has every
  # one but those of the distribution's filesystem package.
  def test_the_package_has_its_folders_and_leaves_the_systems_alone
    Dir.mktmpdir do |dir|
      FakeRuntime.icons(dir)
      rpm = rpm(dir, identity: identity(icon: Fledge::Icon.new(base: File.join(dir, "icon"), name: "icon")), license: "Text\n")
      folders = installed_files(rpm).select { |file| file.mode >> 12 == 4 }

      assert_equal [0o040755], folders.map(&:mode).uniq
      [APP, "#{APP}/ruby/bin", "/usr/share/icons/hicolor", "/usr/share/icons/hicolor/256x256/apps", "/usr/share/licenses/com.example.myapp"].each do |folder|
        assert_includes folders.map(&:path), folder
      end
      assert_empty folders.map(&:path) & %w[/ /usr /usr/bin /usr/lib /usr/share /usr/share/applications /usr/share/icons /usr/share/licenses]
      assert_equal paths(rpm).sort_by(&:b), paths(rpm)
      assert_equal paths(rpm).size, tag(rpm, :FILEINODES).uniq.size
    end
  end

  def test_the_license_is_the_packages_license_file
    Dir.mktmpdir do |dir|
      rpm = rpm(dir, license: "Copyright © 2026 Me\n")
      license = installed_file(rpm, "/usr/share/licenses/com.example.myapp/LICENSE")

      assert_equal ["Copyright © 2026 Me\n".b, 0o100644], [license.content, license.mode]
      assert_equal ["/usr/share/licenses/com.example.myapp/LICENSE"], installed_files(rpm).select(&:license).map(&:path)
    end
    Dir.mktmpdir { |dir| assert_empty paths(rpm(dir)).grep(%r{/licenses/}) }
  end

  def test_long_names_names_outside_ascii_long_links_and_empty_folders_are_kept
    name = "#{'d' * 120}/é [x] {a,b} $HOME * #{'f' * 120}"
    Dir.mktmpdir do |dir|
      rpm = rpm(dir, shipped: [Fledge::Entry.file(name, "x"), Fledge::Entry.symlink("long", "t" * 150), Fledge::Entry.directory("empty")])

      assert_equal "x", installed_file(rpm, "#{APP}/#{name}").content
      assert_equal "t" * 150, installed_file(rpm, "#{APP}/long").link
      assert_equal 0o040755, installed_file(rpm, "#{APP}/empty").mode
    end
  end

  # rpm sorts what follows a tilde before the release, and has to be new
  # enough to know it.
  def test_a_prerelease_sorts_before_its_release
    Dir.mktmpdir do |dir|
      rpm = rpm(dir, identity: identity(version: "1.2.3-beta.1"))

      assert_equal "1.2.3~beta.1", tag(rpm, :VERSION)
      assert_includes requires(rpm), "rpmlib(TildeInVersions) <= 4.10.0-1"
    end
    Dir.mktmpdir do |dir|
      assert_equal ["rpmlib(CompressedFileNames) <= 3.0.4-1", "rpmlib(FileDigests) <= 4.6.0-1", "rpmlib(PayloadFilesHavePrefix) <= 4.0-1", "glibc >= 2.28"],
        requires(rpm(dir))
    end
  end

  # dnf refuses the package where nothing provides what it needs. The
  # library is by the name that rpmbuild gives what a package provides.
  def test_what_fledge_kdl_lists_is_asked_of_dnf
    Dir.mktmpdir do |dir|
      log = StringIO.new
      rpm = rpm(dir, glibc: "2.41", system_libraries: ["libgtk-3.so.0"], system_typelibs: %w[Gtk-4.0 Gdk-4.0 GLib-2.0],
        rpm_depends: ["libadwaita >= 1.4", "(libsoup3 or libsoup)", "gtk4"], log:)

      assert_equal ["glibc >= 2.41", "libgtk-3.so.0()(64bit)", "gtk4", "gobject-introspection", "libadwaita >= 1.4", "(libsoup3 or libsoup)"], needs(rpm)
      assert_includes requires(rpm), "rpmlib(RichDependencies) <= 4.12.0-1"
      assert_empty log.string
    end
  end

  def test_a_typelib_of_a_package_that_fledge_doesnt_know_is_named_with_what_to_write
    Dir.mktmpdir do |dir|
      log = StringIO.new

      assert_equal ["glibc >= 2.28", "gtk3"], needs(rpm(dir, system_typelibs: %w[Gtk-3.0 Foo-1.0 Bar_Baz-2.1], log:))
      assert_equal "fledge build: warning: the .rpm doesn't ask dnf for Foo-1.0, Bar_Baz-2.1, since fledge doesn't know which package of Fedora's has it. " \
        "Name each one's package in rpm-depends, in fledge.kdl's linux node, such as linux { rpm-depends \"gtk4\" }, unless it is there. " \
        "On Fedora, dnf provides '*/Foo-1.0.typelib' says which it is.\n", log.string
      assert_equal ["glibc >= 2.28"], needs(rpm(dir, system_typelibs: %w[Foo-1.0]))
    end
  end

  # The newest libstdc++ that a file for the app's processor needs, where a
  # distribution with a new enough glibc can have an older one.
  def test_the_libstdcxx_that_the_compiled_files_need_is_asked_for
    one = Binaries.elf(needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.21 GLIBCXX_3.4.29 CXXABI_1.3.9 GLIBC_2.2.5])
    other = Binaries.elf(needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.9 CXXABI_1.3.13 GLIBC_2.2.5])
    arm = Binaries.elf(cpu: "aarch64", needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.29 GLIBC_2.17])
    Dir.mktmpdir do |dir|
      assert_equal ["glibc >= 2.28", "libstdc++.so.6(GLIBCXX_3.4.29)(64bit)", "libstdc++.so.6(CXXABI_1.3.13)(64bit)"],
        needs(rpm(dir, files: { "one.so" => one, "other.so" => other }))
    end
    Dir.mktmpdir { |dir| assert_equal ["glibc >= 2.28"], needs(rpm(dir, files: { "arm.so" => arm, "one.dll" => Binaries.pe(needed: %w[KERNEL32.dll]) })) }
  end

  def test_the_same_app_makes_the_same_bytes_whenever_it_is_built_and_every_time_is_the_builds
    Dir.mktmpdir do |dir|
      first, second = %w[first second].map { |each| File.join(dir, each).tap { |path| FileUtils.mkdir_p(path) } }
      one = rpm(first)
      app, known = folder(second, identity)
      Dir.glob("**/*", base: app).each { |path| File.utime(Time.at(0), Time.at(0), File.join(app, path)) }
      two = Fledge::Rpm.write(identity:, folder: app, known:, platform: X86, to: File.join(second, "two.rpm"), glibc: "2.28")

      assert_equal File.binread(one), File.binread(two)
      dated = rpm(first, time: 1_700_000_000)
      assert_equal [1_700_000_000], [*tag(dated, :BUILDTIME), *tag(dated, :FILEMTIMES)].uniq
      assert_equal [1_700_000_000, 3], parts(dated).payload.unpack("x4VxC"), "gzip's header has the time, and Unix for every system"
    end
  end

  # The format counts an archive's bytes in 32 bits.
  def test_an_app_too_large_for_the_format_is_refused
    Dir.mktmpdir do |dir|
      file = Fledge::Archive::Members::Member.new(name: "./big", type: :file, mode: 0o644, link: "", source: File.join(dir, "big"), size: 2 ** 32, time: 0)

      error = assert_raises(Fledge::Error) { Fledge::Rpm::Payload.write(File.join(dir, "payload"), [file], time: 0) }
      assert_equal "the app is too large for an .rpm, whose files are under 4 GiB together", error.message
    end
  end

  def test_a_file_that_changes_while_it_is_packed_is_refused
    Dir.mktmpdir do |dir|
      path = File.join(dir, "file")
      File.write(path, "longer")
      file = Fledge::Archive::Members::Member.new(name: "./file", type: :file, mode: 0o644, link: "", source: path, size: 3, time: 0)

      error = assert_raises(Fledge::Error) { Fledge::Rpm::Payload.write(File.join(dir, "payload"), [file], time: 0) }
      assert_equal "#{path} changed while the .rpm was written", error.message
    end
  end
end
