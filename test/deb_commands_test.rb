# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/deb_reading"

# The .deb of a console app, which puts each of the app's commands in
# /usr/bin, written from the folder a build leaves and read back as
# deb(5) describes it (test/support/deb_reading.rb).
# test/deb_test.rb covers what such a package shares with a windowed
# app's, and .github/scripts/deliver-console-deb.sh has apt install one.
class DebCommandsTest < Minitest::Test
  include DebReading

  LINUX = Fledge::Platform.find("x86_64-linux")

  # What a .deb of a console app needs, as a gem does, for apt show to tell.
  ABOUT = { "description" => "Says hello", "publisher" => "Example, Inc." }.freeze

  # The nodes of ABOUT that +kdl+ and its project's gemspec, if it has one,
  # don't say.
  def about(kdl, files)
    return "" if files.keys.any? { |path| path.end_with?(".gemspec") }

    ABOUT.filter_map { |name, value| "#{name} \"#{value}\"\n" unless kdl.match?(/^#{name} /) }.join
  end

  # The app of the project in +dir+ whose fledge.kdl holds +kdl+, an
  # installers node asking for a .deb, and what of ABOUT it lacks, with
  # +files+, by their paths.
  def app(dir, kdl = "", files: {}, folder: "greet", complete: true)
    root = File.join(dir, folder)
    { "main.rb" => "", "fledge.kdl" => "installers deb\n#{about(kdl, files) if complete}#{kdl}", **files }.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), content)
    end
    Fledge::App.at(root)
  end

  # The .deb Fledge::Installers writes of +app+, whose built folder holds
  # its programs, its Ruby, and the runtime's ruby, gem, and bundle.
  def deb(dir, app)
    folder = File.join(dir, "dist", "#{app.name}-#{LINUX}")
    entries = app.programs.map { |program| Fledge::Entry.file(program.name, "launcher", mode: 0o755) }
    entries += %w[ruby gem bundle].map { |name| Fledge::Entry.file("bin/#{name}", name, mode: 0o755) }
    entries << Fledge::Entry.file("fledge.cfg", "entry = main.rb\n")
    entries.each { |entry| entry.write_into(folder) }
    Fledge::Installers.write("deb", app:, folder:, platform: LINUX, tools: nil, glibc: "2.28", timestamped: false,
      known: entries.to_h { |entry| [entry.path, entry] })
  end

  # What the .deb at +deb+ puts in /usr/bin, each with where it leads.
  def commands(deb)
    entries(deb).filter_map { |entry| [File.basename(entry.name), entry.link] if entry.name.match?(%r{\A\./usr/bin/.}) }.to_h
  end

  def test_the_package_and_its_command_have_the_name_the_app_gives
    Dir.mktmpdir do |dir|
      package = deb(dir, app(dir, "name \"greet\"\nidentifier \"com.example.Greet\"\n"))

      assert_equal "greet", field(package, "Package")
      assert_equal({ "greet" => "../lib/greet/greet" }, commands(package))
      assert_equal "2", installed(package, "./usr/bin/greet").type
      assert_equal 0o755, installed(package, "./usr/lib/greet/greet").mode
    end
  end

  # The app keeps its runtime's ruby, gem, and bundle in its folder, so a
  # person's stay the ones their shell found.
  def test_nothing_but_the_commands_goes_where_a_shell_looks
    Dir.mktmpdir do |dir|
      package = deb(dir, app(dir, "name \"greet\"\n"))

      outside = names(package).reject { |name| name.start_with?("./usr/lib/greet/") || name.end_with?("/") }
      assert_equal ["./usr/bin/greet"], outside
      assert_includes names(package), "./usr/lib/greet/bin/ruby"
      assert_equal %w[./ ./usr/ ./usr/bin/], names(package).first(3)
    end
  end

  # The command is the gemspec's executable when that is the program, as a
  # gem's or a wheel's is, though the program's file has the app's name.
  def test_a_gemspecs_executable_is_the_command_and_the_package
    Dir.mktmpdir do |dir|
      gemspec = "Gem::Specification.new { |s| s.name = 'my_tool'; s.version = '1.4.0'; s.summary = 'x'; s.authors = ['x']; s.license = 'MIT'; s.homepage = 'https://example.com/my-tool'; s.bindir = 'exe'; s.executables = ['my_tool'] }\n"
      package = deb(dir, app(dir, files: { "my_tool.gemspec" => gemspec, "Gemfile" => "source 'https://rubygems.org'\ngemspec\n", "exe/my_tool" => "" }, folder: "my_tool"))

      assert_equal ["my-tool", "1.4.0"], [field(package, "Package"), field(package, "Version")]
      assert_equal({ "my_tool" => "../lib/my-tool/MyTool" }, commands(package))
    end
  end

  # With no name of its own, the command is the one the app's other
  # packages install: the package's name, npm's less its scope.
  def test_with_no_name_of_its_own_the_command_is_the_one_the_apps_packages_give
    ["rubygems \"greet-cli\"", "pypi \"greet-cli\"", "npm \"@example/greet-cli\" {\n platforms x86_64-linux\n }\n rubygems \"greet-cli\""].each do |packages|
      Dir.mktmpdir do |dir|
        package = deb(dir, app(dir, "packages {\n #{packages}\n }\n"))

        assert_equal "greet-cli", field(package, "Package"), packages
        assert_equal({ "greet-cli" => "../lib/greet-cli/Greet" }, commands(package), packages)
      end
    end
  end

  # With no packages either, what people install from the app's archive is
  # the program's file, and the package is named for it, in lower case.
  def test_with_neither_the_command_is_the_programs_file
    Dir.mktmpdir do |dir|
      package = deb(dir, app(dir))

      assert_equal "greet", field(package, "Package")
      assert_equal({ "Greet" => "../lib/greet/Greet" }, commands(package))
    end
  end

  # Each program is a command, and the package is named for the app, so
  # that the order, the number, and the names of the commands can change.
  def test_an_app_of_several_programs_has_a_command_for_each_and_the_apps_name_names_the_package
    Dir.mktmpdir do |dir|
      several = app(dir, "name \"Alibi_Big Tools\"\nprogram \"bin/server\" name=\"alibi-server\"\nprogram \"bin/alibi\"\n", files: { "bin/alibi" => "", "bin/server" => "" })
      package = deb(dir, several)

      assert_equal "alibi-big-tools", field(package, "Package")
      assert_equal({ "alibi" => "../lib/alibi-big-tools/alibi", "alibi-server" => "../lib/alibi-big-tools/alibi-server" }, commands(package))
    end
  end

  def test_an_app_of_several_programs_whose_name_cant_name_a_package_is_refused
    Dir.mktmpdir do |dir|
      several = app(dir, "name \"Alibi (Big)\"\nprogram \"bin/a1\"\nprogram \"bin/a2\"\n", files: { "bin/a1" => "", "bin/a2" => "" })

      assert_match(/: installers: "Alibi \(Big\)" can't name a package,/,
        assert_raises(Fledge::Error) { Fledge::Installers.check(several, LINUX) }.message)
    end
  end

  # The script of a later package of the name compares these with its own,
  # so that a change of publisher doesn't make it another app.
  def test_the_package_records_the_identifiers_of_the_apps_programs_in_lower_case
    Dir.mktmpdir do |dir|
      several = app(dir, "name \"Alibi Tools\"\nprogram \"bin/alibi\" identifier=\"com.example.Alibi\"\nprogram \"bin/server\"\n",
        files: { "bin/alibi" => "", "bin/server" => "" })
      package = deb(dir, several)

      assert_equal "com.example.alibi\n", installed(package, "./usr/share/alibi-tools/identifiers").content
    end
  end

  def test_a_package_of_an_app_with_no_identifier_records_none
    Dir.mktmpdir do |dir|
      refute_includes names(deb(dir, app(dir, "name \"greet\"\n"))), "./usr/share/greet/identifiers"
    end
  end

  # apt show prints every field of the control file.
  def test_the_package_tells_what_apt_show_prints
    Dir.mktmpdir do |dir|
      package = deb(dir, app(dir, "name \"greet\"\nlicense \"MIT\"\nhomepage \"https://example.com/greet\"\n"))

      assert_equal ["Example, Inc.", "Says hello", "MIT", "https://example.com/greet"],
        %w[Maintainer Description License Homepage].map { |name| field(package, name) }
    end
  end

  # A project with no license or homepage still gets its .deb, which
  # tells neither.
  def test_a_license_and_homepage_are_told_only_when_the_project_gives_them
    Dir.mktmpdir do |dir|
      package = deb(dir, app(dir, "name \"greet\"\n"))

      assert_equal ["", ""], [field(package, "License"), field(package, "Homepage")]
    end
  end

  def test_what_apt_show_would_lack_is_refused_before_anything_is_built
    Dir.mktmpdir do |dir|
      refused = app(dir, "name \"greet\"\n", complete: false)

      assert_equal "#{File.join(refused.root, 'fledge.kdl')}: installers: a package says what the app is and who publishes it, " \
        "and the project doesn't. Write description \"Keeps your notes\" and publisher \"Example, Inc.\".",
        assert_raises(Fledge::Error) { Fledge::Installers.check(refused, LINUX) }.message
      assert_nil Fledge::Installers.check(refused, Fledge::Platform.find("arm64-darwin")), "no .deb, so nothing to need"
    end
    ABOUT.each_key do |name|
      Dir.mktmpdir do |dir|
        kdl = ABOUT.except(name).map { |node, value| "#{node} \"#{value}\"\n" }.join

        message = assert_raises(Fledge::Error, name) { Fledge::Installers.check(app(dir, kdl, complete: false), LINUX) }.message
        assert_match(/ Write #{name} "[^"]+"\.\z/, message)
      end
    end
  end

  # dpkg runs preinst before it unpacks, so it can refuse
  # (test/integration/deb_dpkg_test.rb has it do so).
  def test_the_package_has_a_preinst_that_dpkg_can_run
    Dir.mktmpdir do |dir|
      script = entries(deb(dir, app(dir, "name \"greet\"\n")), "control.tar.gz").find { |entry| entry.name == "./preinst" }

      assert_equal 0o755, script.mode
      assert script.content.start_with?("#!/bin/sh\n"), script.content
    end
  end

  def test_a_command_that_cant_be_typed_or_name_a_package_is_refused_before_anything_is_built
    {
      "name \"Kitchen Timer\"\n" => /: installers: "Kitchen Timer" can't be a command, since a person can't type it as one word on every system\. Give the app a name without spaces, such as name "kitchen-timer"\.\z/,
      "name \"x\"\n" => /: installers: "x" can't name a package, which takes two or more ASCII letters, digits, spaces, underscores, plus signs, hyphens, and periods, a letter or digit first\. Give the app such a name, such as name "greet"\.\z/,
      "name \"café\"\n" => /: installers: "café" can't name a package/,
      "name \"_greet\"\n" => /: installers: "_greet" can't name a package/,
      "name \"ruby\"\n" => /: installers: a package can't install a command named ruby, which would stand in for the ruby that a person's shell finds\. Give the app another name\.\z/,
      "name \"gem\"\n" => /: installers: a package can't install a command named gem,/,
      "name \"Bundle\"\n" => /: installers: a package can't install a command named Bundle,/,
      "packages {\n rubygems \"greet-cli\"\n pypi \"greeter\"\n }\n" =>
        /: installers: the app's packages give it different names, greet-cli and greeter, so a package can't take one\. Give the app a name, such as name "greet-cli"\.\z/,
    }.each do |kdl, message|
      Dir.mktmpdir do |dir|
        refused = app(dir, kdl)

        assert_match message, assert_raises(Fledge::Error, kdl) { Fledge::Installers.check(refused, LINUX) }.message, kdl
        assert_nil Fledge::Installers.check(refused, Fledge::Platform.find("arm64-darwin")), "no .deb, so nothing to refuse"
      end
    end
  end
end
