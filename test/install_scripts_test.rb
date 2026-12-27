# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/assembly"

# The scripts that fledge.kdl's install-scripts node asks a build for, as files.
# test/integration/install_sh_test.rb and install_ps1_test.rb run them.
class InstallScriptsTest < Minitest::Test
  include AssemblyHelpers

  KDL = <<~KDL
    name "alibi"
    links {
        source "https://github.com/example/alibi"
    }
    install-scripts {
        platforms x64-mingw-ucrt x86_64-linux arm64-darwin
    }
  KDL

  def app(dir, kdl = KDL, files: {}, name: "alibi")
    root = FakeApp.write(dir, name)
    { "fledge.kdl" => kdl, **files }.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), content)
    end
    Fledge::App.at(root)
  end

  def scripts(app, platform: LINUX) = Fledge::InstallScripts.for(app, platform)

  def text(kdl = KDL, name: "install.sh", **)
    Dir.mktmpdir { |dir| scripts(app(dir, kdl, **)).text(name) }
  end

  def refusal(kdl, platform: LINUX, **)
    Dir.mktmpdir { |dir| assert_raises(Fledge::Error) { scripts(app(dir, kdl, **), platform:).check }.message }
  end

  def test_a_build_writes_both_scripts_after_the_archive_with_the_same_bytes_from_each_platform
    unix!
    Dir.mktmpdir do |dir|
      root = app(dir).root
      written = [LINUX, MACOS].map do |platform|
        out = File.join(dir, platform.to_s)
        assembly = Fledge::Assembly.new(app: Fledge::App.at(root), platform:, runtime: FakeRuntime.write(dir, platform), out:)
        assembly.call
        assert_equal %w[install.sh install.ps1].map { |name| File.join(out, name) }, assembly.beside_archive
        assembly.beside_archive.map { |path| File.binread(path) }
      end

      assert_equal written.first, written.last
      written.flatten.each do |script|
        assert_predicate script, :ascii_only?
        refute_includes script, "\r"
        refute_match(/@\w+@/, script, "a value is left to fill in")
      end
    end
  end

  def test_a_failed_build_leaves_no_script_of_an_earlier_one
    unix!
    Dir.mktmpdir do |dir|
      root = app(dir).root
      assemble(dir, root)
      taken = Fledge::Entry.file("app/main.rb", "")

      assert_raises(Fledge::Error) { assemble(dir, root, files: [taken]) }
      assert_empty left_in(dir).grep(/install/)
    end
  end

  def test_a_project_that_asks_for_none_gets_none
    Dir.mktmpdir do |dir|
      none = scripts(app(dir, "name \"alibi\"\n"))

      assert_nil none.check
      assert_equal [[], []], [none.file_names, none.write(dir)]
    end
  end

  # What a script holds of the app, by the variables at its start.
  def values(script) = script.scan(/^\$?(\w+) ?= ?'?([^'\n]*)/).to_h

  def test_the_scripts_have_the_apps_releases_platforms_commands_and_oldest_systems
    assert_equal({
      "name" => "alibi",
      "releases" => "https://github.com/example/alibi/releases",
      "archives" => "alibi",
      "platforms" => "arm64-darwin x86_64-linux x64-mingw-ucrt",
      "programs" => "alibi=alibi",
      "oldest_macos" => "26.0",
      "oldest_musl" => "1.2.5",
      "oldest_glibc_x86_64" => "2.28",
      "oldest_glibc_aarch64" => "2.39",
    }, values(text).first(9).to_h)
    windows = values(text(name: "install.ps1"))
    assert_equal ["alibi", "https://github.com/example/alibi/releases", "22000", "Environment"], windows.values_at("name", "releases", "oldestWindows", "environment")
  end

  def test_the_oldest_systems_follow_what_the_project_asks_for
    asked = values(text("#{KDL}macos { minimum-version \"27.1\" }\naccept-additional-license-obligations { opt-in-components }\n"))

    assert_equal ["27.1", "2.28", "2.28"], asked.values_at("oldest_macos", "oldest_glibc_x86_64", "oldest_glibc_aarch64")
  end

  def test_each_program_of_several_is_a_command
    several = "#{KDL}program \"bin/alibi\"\nprogram \"bin/server\" name=\"alibi-server\"\n"

    assert_equal %w[alibi alibi=alibi\ alibi-server=alibi-server], values(text(several, files: { "bin/alibi" => "", "bin/server" => "" })).values_at("name", "programs")
  end

  # The scripts are the project's, and would take the place of the ones that
  # its own build wrote.
  def test_a_build_of_one_program_of_several_writes_no_scripts
    several = "#{KDL}program \"main.rb\"\nprogram \"bin/server\" name=\"alibi-server\"\n"
    Dir.mktmpdir do |dir|
      root = app(dir, several, files: { "bin/server" => "" }).root
      one = scripts(Fledge::App.at(File.join(root, "bin/server")))

      assert_nil one.check
      assert_equal [[], []], [one.file_names, one.write(dir)]
    end
  end

  def test_a_build_of_the_one_program_that_a_project_lists_writes_them
    Dir.mktmpdir do |dir|
      root = app(dir, "#{KDL}program \"main.rb\"\n").root

      assert_equal %w[install.sh install.ps1], scripts(Fledge::App.at(File.join(root, "main.rb"))).file_names
    end
  end

  # The command is the gemspec's executable when that is the program, as the
  # app's packages have it, though its file has the app's name.
  def test_a_gemspecs_executable_is_the_command_and_its_source_has_the_releases
    gemspec = "Gem::Specification.new { |s| s.name = 'my_tool'; s.version = '1.4.0'; s.summary = 'x'; s.authors = ['x']; s.bindir = 'exe'; " \
      "s.executables = ['my_tool']; s.metadata['source_code_uri'] = 'https://github.com/example/my_tool/tree/v1.4.0' }\n"
    script = text("install-scripts { platforms x86_64-linux }\n",
      files: { "my_tool.gemspec" => gemspec, "Gemfile" => "source 'https://rubygems.org'\ngemspec\n", "exe/my_tool" => "" }, name: "install.sh")

    assert_equal ["my_tool", "https://github.com/example/my_tool/releases", "MyTool", "my_tool=MyTool"], values(script).values_at("name", "releases", "archives", "programs")
  end

  def test_a_repository_is_read_from_any_address_in_it
    {
      "https://github.com/example/alibi" => %w[example alibi],
      "https://github.com/example/alibi/" => %w[example alibi],
      "http://www.github.com/example/alibi.git" => %w[example alibi],
      "https://github.com/a-b/c.d_e/tree/main/gems/x" => %w[a-b c.d_e],
      "https://github.com/example/alibi?tab=readme" => %w[example alibi],
      "https://github.com/example" => nil,
      "https://gitlab.com/example/alibi" => nil,
      "https://github.com.example.com/example/alibi" => nil,
      "https://example.com/github.com/example/alibi" => nil,
      nil => nil,
    }.each do |address, (owner, name)|
      expected = Fledge::InstallScripts::Repository.new(owner:, name:) if owner
      found = Fledge::InstallScripts::Repository.at(address)

      expected ? assert_equal(expected, found, address) : assert_nil(found, address)
    end
  end

  def test_it_refuses_what_a_script_can_not_install_and_says_what_to_write
    {
      KDL.sub("https://github.com/example/alibi", "https://gitlab.com/example/alibi") =>
        %r{: install-scripts: the scripts install from the releases of a repository on GitHub, and https://gitlab\.com/example/alibi isn't one\. Write links \{ source "https://github\.com/example/alibi" \}\.\z},
      KDL.sub(/links \{.*?\}\n/m, "") => /on GitHub, and the project doesn't say where one is\. Write links \{ source/,
      KDL.sub(" x86_64-linux", "") => /: install-scripts: platforms lacks x86_64-linux, the platform of this build\. List every platform you publish: platforms arm64-darwin x64-mingw-ucrt x86_64-linux\z/,
      "#{KDL}kind windowed\nidentifier \"com.example.Alibi\"\n" => /: install-scripts: alibi is windowed, and an install script installs a command for a terminal\. Ship a windowed app with installers/,
      KDL.sub('"alibi"', '"Kitchen Timer"') => /: install-scripts: "Kitchen Timer" can't be a command/,
      KDL.sub('"alibi"', '"alibí"') => /: install-scripts: "alibí" isn't a name that a release's files and a script can have: ASCII/,
      KDL.sub('"alibi"', '"ruby"') => /: install-scripts: an install script can't install a command named ruby/,
    }.each { |kdl, message| assert_match(message, refusal(kdl)) }
  end

  # An app of several programs has a name of its own, which its archives have.
  def test_it_refuses_an_archives_name_that_github_changes
    assert_match(/"Alibi Tools" isn't a name that a release's files/, refusal("#{KDL.sub('"alibi"', '"Alibi Tools"')}program \"main.rb\" name=alibi\nprogram \"b.rb\" name=b\n", files: { "b.rb" => "" }))
  end
end
