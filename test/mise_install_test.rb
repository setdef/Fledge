# frozen_string_literal: true

require_relative "test_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# .github/scripts/mise-install.sh, run by bash in a folder whose mise.toml
# is a fixture, with the mise the tests run under reading it, offline,
# and a stand-in for mise install that logs what it would install. mise
# installs only the tools on its command line, and refuses one whose
# depends are not installed, so the script names each tool's depends
# that mise lists among this system's tools.
class MiseInstallTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SCRIPT = File.join(ROOT, ".github", "scripts", "mise-install.sh")

  # This system as mise writes it in a tool's os option, and a system
  # that is not this one.
  HERE = case RbConfig::CONFIG["host_os"]
  when /darwin/ then "macos"
  when /mswin|mingw/ then "windows"
  else "linux"
  end
  ELSEWHERE = (HERE == "linux") ? "macos" : "linux"

  def test_it_installs_a_tool_with_what_it_depends_on_here_and_what_that_depends_on
    installed, output, status = install(<<~TOML, "ruby", "usage")
      [tools]
      ruby = { version = "3.4.1", depends = ["conda:here", "conda:elsewhere"] }
      "conda:here" = { version = "1.0", os = ["#{HERE}"], depends = "conda:deeper" }
      "conda:elsewhere" = { version = "1.0", os = ["#{ELSEWHERE}"] }
      "conda:deeper" = { version = "2.0" }
      usage = "7.4.1"
    TOML

    assert_predicate status, :success?, output
    assert_equal %w[ruby usage conda:here conda:deeper], installed
  end

  def test_it_names_each_tool_once
    installed, output, status = install(<<~TOML, "ruby", "conda:here", "ruby")
      [tools]
      ruby = { version = "3.4.1", depends = ["conda:here"] }
      "conda:here" = "1.0"
    TOML

    assert_predicate status, :success?, output
    assert_equal %w[ruby conda:here], installed
  end

  # An old tag's mise.toml pins Ruby by a bare version, with no depends.
  def test_it_installs_a_tool_without_depends_alone
    installed, output, status = install(%([tools]\nruby = "3.4.1"\n), "ruby")

    assert_predicate status, :success?, output
    assert_equal %w[ruby], installed
  end

  # ruby names whichever tool holds this system's Ruby, so a workflow
  # names it the same way whatever mise.toml it reads.
  def test_ruby_names_the_tool_that_holds_this_systems_ruby
    installed, output, status = install(<<~TOML, "ruby", "usage")
      [tools]
      usage = "7.4.1"
      [tools."http:outfit-ruby"]
      version = "0.3.2"
      os = ["#{HERE}"]
      [tools."http:rubyinstaller-head"]
      version = "head"
      os = ["#{ELSEWHERE}"]
    TOML

    assert_predicate status, :success?, output
    assert_equal %w[http:outfit-ruby usage], installed
  end

  def test_ruby_names_rubyinstallers_head_build_where_it_is_this_systems_ruby
    installed, output, status = install(<<~TOML, "ruby")
      [tools."http:outfit-ruby"]
      version = "0.3.2"
      os = ["#{ELSEWHERE}"]
      [tools."http:rubyinstaller-head"]
      version = "head"
      os = ["#{HERE}"]
    TOML

    assert_predicate status, :success?, output
    assert_equal %w[http:rubyinstaller-head], installed
  end

  def test_it_stops_when_mise_toml_gives_this_system_no_ruby
    installed, output, status = install(<<~TOML, "ruby")
      [tools."http:outfit-ruby"]
      version = "0.3.2"
      os = ["#{ELSEWHERE}"]
    TOML

    refute_predicate status, :success?
    assert_nil installed
    assert_includes output, "mise.toml gives this system no Ruby"
  end

  # A search that stops at its first match can end before the writer of
  # the list has, which fails the writer under pipefail. That happens by
  # chance to a short list, and every time to one longer than a pipe holds.
  def test_it_finds_a_tool_at_the_head_of_a_list_longer_than_a_pipe_holds
    toml = <<~TOML
      [tools."http:outfit-ruby"]
      version = "0.3.2"
      os = ["#{HERE}"]
    TOML
    installed, output, status = install(toml, "ruby", also_listed: 20_000)

    assert_predicate status, :success?, output
    assert_equal %w[http:outfit-ruby], installed
  end

  def test_with_no_tool_named_it_installs_every_tool
    installed, output, status = install(%([tools]\nruby = "3.4.1"\n))

    assert_predicate status, :success?, output
    assert_empty installed
  end

  def test_it_stops_when_mise_cannot_read_mise_toml
    installed, output, status = install(nil, "ruby")

    refute_predicate status, :success?
    assert_nil installed
    assert_includes output, "mise.toml"
  end

  # Runs the script in a new folder whose mise.toml is +toml+ (none when
  # nil), with mise's data, cache, state, and config folders inside it,
  # and no other config, and answers the tools mise install was given
  # (nil when it was not run), the output, and the status. mise ls lists
  # +also_listed+ more tools after those of +toml+.
  private def install(toml, *tools, also_listed: 0)
    Dir.mktmpdir do |dir|
      work = File.join(dir, "work")
      bin = File.join(dir, "bin")
      FileUtils.mkdir_p([work, bin])
      File.write(File.join(work, "mise.toml"), toml) if toml
      log = File.join(dir, "log")
      stand_in(bin, log, also_listed)
      output, status = Open3.capture2e(environment(dir, work, bin), "bash", SCRIPT, *tools, chdir: work)
      [File.exist?(log) ? File.read(log).split : nil, output, status]
    end
  end

  # A mise that logs the tools of mise install, adds +also_listed+ tools
  # to the list of mise ls, and runs the real mise for everything else.
  private def stand_in(bin, log, also_listed)
    more = File.join(bin, "more")
    File.binwrite(more, Array.new(also_listed) { |i| "conda:more-#{i}  1.0\n" }.join)
    path = File.join(bin, "mise")
    File.write(path, <<~SH)
      #!/usr/bin/env bash
      if [ "$1" = install ]; then shift; echo "$*" > '#{log}'; exit 0; fi
      if [ "$1" = ls ]; then '#{mise}' "$@" && cat '#{more}'; exit; fi
      exec '#{mise}' "$@"
    SH
    File.chmod(0o755, path)
  end

  private def mise
    @mise ||= ENV.fetch("PATH").split(File::PATH_SEPARATOR).filter_map do |folder|
      %w[mise mise.exe].map { |name| File.join(folder, name) }.find { |path| File.file?(path) && File.executable?(path) }
    end.first || flunk("no mise on PATH")
  end

  private def environment(dir, work, bin)
    cleared = ENV.keys.grep(/\A_*MISE_/).to_h { |name| [name, nil] }
    cleared.merge(
      "PATH" => [bin, ENV.fetch("PATH")].join(File::PATH_SEPARATOR),
      "MISE_DATA_DIR" => File.join(dir, "data"),
      "MISE_CACHE_DIR" => File.join(dir, "cache"),
      "MISE_STATE_DIR" => File.join(dir, "state"),
      "MISE_CONFIG_DIR" => File.join(dir, "config"),
      "MISE_GLOBAL_CONFIG_FILE" => File.join(dir, "config", "none.toml"),
      # mise also reads .config/mise/config.toml in each folder above the
      # one it runs in, and a temporary folder can be inside a home folder
      # that has one.
      "MISE_CEILING_PATHS" => dir,
      "MISE_TRUSTED_CONFIG_PATHS" => work,
      "MISE_OFFLINE" => "1",
    )
  end
end
