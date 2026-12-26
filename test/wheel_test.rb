# frozen_string_literal: true

require "digest"
require "open3"
require "zip"
require_relative "test_helper"
require_relative "support/assembly"

# The wheel fledge.kdl's packages node asks a build for with pypi, written
# from fake runtimes. test/integration/built_app_test.rb installs one with
# pip and uv and runs the app through it.
class WheelTest < Minitest::Test
  include AssemblyHelpers

  MUSL = Fledge::Platform.find("x86_64-linux-musl")

  KDL = <<~KDL
    version "2.0.0-beta.1"
    description "Checks alibis"
    publisher "Example, Inc."
    homepage "https://example.com"
    license "MIT OR Apache-2.0"
    links {
        source "https://github.com/example/alibi"
        changelog "https://example.com/changes"
        issues "https://example.com/issues"
    }
    packages {
        pypi "Alibi.Checker"
    }
  KDL

  WHEEL = "alibi_checker-2.0.0b1-py3-none-manylinux_2_28_x86_64.whl"

  def project(dir, kdl = KDL)
    root = FakeApp.write(dir, "alibi")
    File.write(File.join(root, "fledge.kdl"), kdl)
    root
  end

  def built(dir, root, platform: LINUX, runtime: FakeRuntime.write(dir, platform))
    assembly = Fledge::Assembly.new(app: Fledge::App.at(root), platform:, runtime:, out: File.join(dir, "dist"))
    assembly.call
    assembly.beside_archive.fetch(0)
  end

  # The wheel of an app folder made by hand, which every system can write.
  def written(dir, root, platform: LINUX)
    folder = File.join(dir, "dist", "Alibi-#{platform}")
    FileUtils.mkdir_p(File.join(folder, "app"))
    File.write(File.join(folder, platform.executable("Alibi")), "launcher")
    File.write(File.join(folder, "app", "main.rb"), "")
    Fledge::Packages.for(Fledge::App.at(root), platform).write(folder, work: dir, glibc: "2.28").fetch(0)
  end

  # The entries of the wheel at +path+, by name.
  def entries(path)
    Zip::File.open(path) { |zip| zip.entries.to_h { |entry| [entry.name, [entry, entry.get_input_stream.read]] } }
  end

  def text(entries, name)
    entries.fetch(name).last.dup.force_encoding(Encoding::UTF_8)
  end

  def test_a_project_that_asks_for_pypi_gets_a_wheel_of_the_platform_beside_the_archive
    unix!
    Dir.mktmpdir do |dir|
      wheel = built(dir, project(dir))

      assert_equal File.join(dir, "dist", WHEEL), wheel
      held = entries(wheel)
      app = "alibi_checker-2.0.0b1.data/data/lib/fledge_app_alibi_checker"
      assert_includes held.keys, "#{app}/Alibi"
      assert_includes held.keys, "#{app}/fledge.cfg"
      assert_includes held.keys, "#{app}/app/main.rb"
      assert_equal "alibi_checker-2.0.0b1.dist-info/RECORD", held.keys.last
      assert_equal "Wheel-Version: 1.0\nGenerator: fledge (#{Fledge::VERSION})\nRoot-Is-Purelib: false\nTag: py3-none-manylinux_2_28_x86_64\n",
        text(held, "alibi_checker-2.0.0b1.dist-info/WHEEL")
      assert_equal ["Alibi-x86_64-linux", "Alibi-x86_64-linux.tar.gz", WHEEL], left_in(dir).sort
    end
  end

  def test_the_wheels_metadata_says_what_fledge_kdl_says_and_holds_the_readme
    Dir.mktmpdir do |dir|
      root = project(dir)
      File.write(File.join(root, "README.md"), "# Alibi\n\nChecks alibis, é.\n")

      metadata = text(entries(written(dir, root)), "alibi_checker-2.0.0b1.dist-info/METADATA")

      assert_equal <<~METADATA, metadata
        Metadata-Version: 2.4
        Name: Alibi.Checker
        Version: 2.0.0b1
        Summary: Checks alibis
        Author: Example, Inc.
        License-Expression: MIT OR Apache-2.0
        Project-URL: Homepage, https://example.com
        Project-URL: Source, https://github.com/example/alibi
        Project-URL: Changelog, https://example.com/changes
        Project-URL: Issues, https://example.com/issues
        Description-Content-Type: text/markdown

        # Alibi

        Checks alibis, é.
      METADATA
    end
  end

  def test_a_wheel_needs_nothing_but_a_name_and_a_line_break_cannot_add_a_field
    Dir.mktmpdir do |dir|
      root = project(dir, "publisher \" Exam\\n\\n  Requires-Dist: evil \"\npackages { pypi \"alibi\" }\n")

      metadata = text(entries(written(dir, root)), "alibi-0.0.0.dist-info/METADATA")

      assert_equal "Metadata-Version: 2.4\nName: alibi\nVersion: 0.0.0\nAuthor: Exam Requires-Dist: evil\n", metadata
    end
  end

  def test_record_lists_each_file_with_its_digest_and_size
    Dir.mktmpdir do |dir|
      root = project(dir)
      held = entries(written(dir, root))
      record = "alibi_checker-2.0.0b1.dist-info/RECORD"

      rows = text(held, record).lines(chomp: true)

      assert_equal "#{record},,", rows.pop
      assert_equal held.keys - [record], rows.map { |row| row.split(",").first }
      rows.each do |row|
        name, digest, size = row.split(",")
        data = held.fetch(name).last
        assert_equal "sha256=#{[Digest::SHA256.digest(data)].pack('m0').tr('+/', '-_').delete('=')}", digest, name
        assert_equal data.bytesize, Integer(size), name
      end
    end
  end

  def test_a_file_keeps_its_mode_and_a_name_beyond_ascii_is_marked_as_utf8
    unix!
    Dir.mktmpdir do |dir|
      root = project(dir)
      File.write(File.join(root, "ünï.txt"), "x")

      held = entries(built(dir, root))

      app = "alibi_checker-2.0.0b1.data/data/lib/fledge_app_alibi_checker"
      assert_equal 0o100755, held.fetch("#{app}/Alibi").first.external_file_attributes >> 16
      assert_equal 0o100644, held.fetch("#{app}/app/main.rb").first.external_file_attributes >> 16
      name = "#{app}/app/ünï.txt"
      entry = held.find { |key, _| key.dup.force_encoding(Encoding::UTF_8) == name }.last.first
      assert_equal Zip::Entry::EFS, entry.gp_flags & Zip::Entry::EFS
      # PyPI refuses an entry with a data descriptor.
      assert_equal 0, entry.gp_flags & 8
    end
  end

  def test_the_command_of_a_wheel_runs_the_apps_program_through_its_links
    unix!
    Dir.mktmpdir do |dir|
      held = entries(built(dir, project(dir)))
      command = "alibi_checker-2.0.0b1.data/scripts/Alibi.Checker"
      assert_equal 0o100755, held.fetch(command).first.external_file_attributes >> 16
      # An environment as pip installs the wheel, and a folder on PATH that
      # links to its command, as pipx and uv make.
      environment = File.join(dir, "environment")
      app = File.join(environment, "lib", "fledge_app_alibi_checker")
      FileUtils.mkdir_p([app, File.join(environment, "bin"), File.join(dir, "path")])
      File.write(File.join(app, "Alibi"), "#!/bin/sh\nfor word in \"$@\"; do echo \"$word\"; done\nexit 3\n", perm: 0o755)
      File.write(File.join(environment, "bin", "Alibi.Checker"), held.fetch(command).last, perm: 0o755)
      File.symlink(File.join(environment, "bin", "Alibi.Checker"), File.join(dir, "path", "first"))
      File.symlink("first", File.join(dir, "path", "second"))

      [File.join(environment, "bin", "Alibi.Checker"), File.join(dir, "path", "second")].each do |path|
        out, status = Open3.capture2(path, "it's", "a b", "*", "")

        assert_equal ["it's\na b\n*\n\n", 3], [out, status.exitstatus], path
      end
    end
  end

  def test_each_program_of_several_gets_a_command_of_its_name
    unix!
    Dir.mktmpdir do |dir|
      root = project(dir, %(#{KDL}program "main.rb" name="alibi"\nprogram "bin/check"\n))
      FileUtils.mkdir_p(File.join(root, "bin"))
      File.write(File.join(root, "bin/check"), "")

      scripts = entries(built(dir, root)).keys.grep(%r{\.data/scripts/})

      assert_equal %w[alibi check], scripts.map { |name| File.basename(name) }.sort
    end
  end

  def test_each_platforms_wheel_is_tagged_for_it
    Dir.mktmpdir do |dir|
      app = Fledge::App.at(project(dir))
      names = [LINUX, MUSL, MACOS, WINDOWS, Fledge::Platform.find("aarch64-mingw-ucrt")].flat_map { |platform| Fledge::Packages.for(app, platform).file_patterns }

      assert_equal %w[manylinux_*_x86_64 musllinux_1_2_x86_64 macosx_26_0_arm64 win_amd64 win_arm64].map { |tag| "alibi_checker-2.0.0b1-py3-none-#{tag}.whl" }, names
    end
  end

  def test_a_build_removes_the_wheel_an_earlier_build_left_when_it_fails
    unix!
    Dir.mktmpdir do |dir|
      root = project(dir)
      wheel = built(dir, root)
      runtime = FakeRuntime.write(dir, LINUX, extra: [Fledge::Entry.file("app/main.rb", "x")])

      assert_raises(Fledge::Error) { built(dir, root, runtime:) }

      refute_path_exists wheel
    end
  end

  def refusal(root)
    assert_raises(Fledge::Error) { Fledge::Packages.for(Fledge::App.at(root), LINUX).check }.message
  end

  def test_a_version_pypi_cannot_take_is_refused_with_what_to_write
    Dir.mktmpdir do |dir|
      root = project(dir, "version \"1.0.0-nightly\"\npackages { pypi \"alibi\" }\n")

      assert_match(/fledge\.kdl: packages: pypi can't take version "1\.0\.0-nightly".*version "2\.0\.0-beta\.1"/, refusal(root))
      assert_empty Fledge::Packages.for(Fledge::App.at(root), LINUX).file_patterns
    end
  end

  def test_a_readme_that_is_not_utf8_is_refused
    Dir.mktmpdir do |dir|
      root = project(dir)
      File.binwrite(File.join(root, "README.md"), "\xFF")

      assert_match(/fledge\.kdl: packages: README\.md .*UTF-8/, refusal(root))
    end
  end

  def test_a_command_that_is_not_one_word_is_refused_for_pypi_too
    Dir.mktmpdir do |dir|
      root = project(dir, "name \"Kitchen Timer\"\npackages { pypi \"alibi\" }\n")

      assert_match(/Kitchen Timer.*one word/, refusal(root))
    end
  end

  # A Windows app is built on Windows, so this writes its wheel from a
  # folder made by hand.
  def test_a_wheel_for_windows_holds_the_app_in_a_package_whose_functions_are_its_commands
    Dir.mktmpdir do |dir|
      held = entries(written(dir, project(dir), platform: WINDOWS))

      assert_includes held.keys, "fledge_app_alibi_checker/libexec/Alibi.exe"
      assert_includes held.keys, "fledge_app_alibi_checker/libexec/app/main.rb"
      module_text = text(held, "fledge_app_alibi_checker/__init__.py")
      assert_includes module_text, "def _run(name):\n"
      assert_includes module_text, "def run_0():\n    _run(\"Alibi.exe\")\n"
      assert_equal "[console_scripts]\nAlibi.Checker = fledge_app_alibi_checker:run_0\n", text(held, "alibi_checker-2.0.0b1.dist-info/entry_points.txt")
      assert_empty held.keys.grep(/\.data/)
    end
  end

  def test_a_path_with_a_comma_or_quote_is_quoted_in_record
    Dir.mktmpdir do |dir|
      root = project(dir)
      folder = File.join(dir, "dist", "Alibi-x86_64-linux")
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, "a,b"), "")

      held = entries(Fledge::Packages.for(Fledge::App.at(root), LINUX).write(folder, work: dir, glibc: "2.28").fetch(0))

      assert_match(%r{^"[^"\n]*/a,b",sha256=}, text(held, "alibi_checker-2.0.0b1.dist-info/RECORD"))
    end
  end

  # The file a wheel's command becomes can have any name an app folder holds.
  def test_a_commands_script_quotes_a_name_with_each_of_its_quotes
    source = Fledge::Packages::ShellStarter.new("app", "a'b'c").source

    assert_includes source, "program=${self%/*}/../lib/app/'a'\\''b'\\''c'\n"
  end

  def test_each_quote_of_a_path_is_doubled_in_record
    Dir.mktmpdir do |dir|
      path = File.join(dir, "quotes.whl")

      Fledge::Packages::Wheel::Archive.new(path, info: "x.dist-info").write([Fledge::Packages::PackedFile.of("a\"b\"c", "")])

      assert text(entries(path), "x.dist-info/RECORD").start_with?("\"a\"\"b\"\"c\",sha256=")
    end
  end

  def test_each_run_of_separators_in_a_name_is_one_underscore_in_the_wheels_name
    Dir.mktmpdir do |dir|
      root = project(dir, "packages { pypi \"Alibi..Checker-_x\" }\n")

      assert_equal ["alibi_checker_x-0.0.0-py3-none-manylinux_*_x86_64.whl"], Fledge::Packages.for(Fledge::App.at(root), LINUX).file_patterns
    end
  end

  # From macOS 11 on, a tag has a minor number of 0, so an app that
  # needs 27.2 has the tag of 27.0, and its launcher refuses a 27.1.
  def test_a_mac_apps_wheel_is_for_the_macos_the_app_needs
    Dir.mktmpdir do |dir|
      platform = Fledge::Platform.find("arm64-darwin").needing_macos("27.2")

      name = File.basename(written(dir, project(dir), platform:))

      assert_equal "alibi_checker-2.0.0b1-py3-none-macosx_27_0_arm64.whl", name
    end
  end
end
