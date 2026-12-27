# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/rpm_reading"

# The .rpm of a console app, which puts each of the app's commands in
# /usr/bin under the names a .deb has them by (test/deb_commands_test.rb
# covers those), read back as rpm describes the format.
class RpmCommandsTest < Minitest::Test
  include RpmReading

  LINUX = Fledge::Platform.find("x86_64-linux")

  # The .rpm that Fledge::Installers writes of the console app that +kdl+
  # describes, whose built folder holds its programs and the runtime's ruby.
  def rpm(dir, kdl, files: ["main.rb"])
    root = File.join(dir, "greet")
    files.each { |path| Fledge::Entry.file(path, "").write_into(root) }
    File.write(File.join(root, "fledge.kdl"), "installers deb rpm\ndescription \"Says hello\"\npublisher \"Example, Inc.\"\n#{kdl}")
    app = Fledge::App.at(root)
    assert_nil Fledge::Installers.check(app, LINUX)
    folder = File.join(dir, "dist", "#{app.name}-#{LINUX}")
    entries = [*app.programs.map { |program| Fledge::Entry.file(program.name, "launcher", mode: 0o755) }, Fledge::Entry.file("bin/ruby", "ruby", mode: 0o755)]
    entries.each { |entry| entry.write_into(folder) }
    Fledge::Installers.write("rpm", app:, folder:, platform: LINUX, tools: nil, glibc: "2.28", timestamped: false, known: entries.to_h { |entry| [entry.path, entry] })
  end

  def test_the_package_has_the_commands_name_and_links_the_command_alone
    Dir.mktmpdir do |dir|
      rpm = rpm(dir, "name \"my_tool\"\nidentifier \"com.example.Greet\"\nlicense \"MIT\"\n")

      assert_equal ["my-tool", "Says hello", "Example, Inc.", "MIT"], %i[NAME SUMMARY VENDOR LICENSE].map { |name| tag(rpm, name) }
      assert_equal [0o120777, "../lib/my-tool/my_tool"], [installed_file(rpm, "/usr/bin/my_tool").mode, installed_file(rpm, "/usr/bin/my_tool").link]
      assert_equal 0o100755, installed_file(rpm, "/usr/lib/my-tool/my_tool").mode
      assert_equal ["/usr/bin/my_tool", "/usr/share/my-tool", "/usr/share/my-tool/identifiers"],
        installed_files(rpm).map(&:path).reject { |path| path.start_with?("/usr/lib/my-tool") }
    end
  end

  def test_an_app_of_several_commands_is_one_package
    Dir.mktmpdir do |dir|
      rpm = rpm(dir, "name \"Alibi Tools\"\nprogram \"bin/alibi\"\nprogram \"bin/server\" name=\"alibi-server\"\n", files: %w[bin/alibi bin/server])

      assert_equal "alibi-tools", tag(rpm, :NAME)
      assert_equal({ "/usr/bin/alibi" => "../lib/alibi-tools/alibi", "/usr/bin/alibi-server" => "../lib/alibi-tools/alibi-server" },
        installed_files(rpm).select { |file| file.path.start_with?("/usr/bin/") }.to_h { |file| [file.path, file.link] })
    end
  end

  # rpm runs the script before it unpacks the package, with the number of
  # packages of the name that there will be, and needs a shell for it.
  def test_the_package_has_a_script_that_refuses_to_take_anothers_place
    Dir.mktmpdir do |dir|
      rpm = rpm(dir, "name \"greet\"\n")
      script = tag(rpm, :PREIN)

      assert_equal "/bin/sh", tag(rpm, :PREINPROG)
      assert_includes requires(rpm), "/bin/sh"
      assert_equal 0x300, tag(rpm, :REQUIREFLAGS).fetch(tag(rpm, :REQUIRENAME).index("/bin/sh"))
      assert_includes script, "if [ \"$1\" -gt 1 ]; then\n  publisher=$(rpm -q --qf '%|VENDOR?{%{VENDOR}}:{}|' greet 2>/dev/null) || publisher=\n"
      assert_includes script, "if [ \"$publisher\" != 'Example, Inc.' ]; then\n"
      assert_includes script, "first run: dnf remove greet\"\n"
      refute_includes script, "DPKG_ROOT"
    end
  end

  def test_the_package_records_its_identifiers_and_its_script_reads_them
    Dir.mktmpdir do |dir|
      rpm = rpm(dir, "name \"greet\"\nidentifier \"com.example.Greet\"\n")

      assert_equal "com.example.greet\n", installed_file(rpm, "/usr/share/greet/identifiers").content
      assert_includes tag(rpm, :PREIN), "! grep -qsxF -e 'com.example.greet' \"/usr/share/greet/identifiers\""
    end
  end
end
