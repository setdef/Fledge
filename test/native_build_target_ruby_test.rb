# frozen_string_literal: true

require_relative "test_helper"
require "json"
require "open3"
require "fledge/native_build"
require "fledge/native_build/target_ruby"

# What a Ruby of a build for another platform answers once it has loaded
# Fledge::NativeBuild::TargetRuby, run with this process's Ruby and an
# rbconfig.rb of a target written for the test.
class NativeBuildTargetRubyTest < Minitest::Test
  # This Ruby's rbconfig.rb is as good as any for a target, with a few
  # values a target's would have.
  TARGET = { "arch" => "x64-mingw-ucrt", "host_os" => "mingw32", "EXEEXT" => ".exe", "DLEXT" => "so", "bindir" => "C:/target/bin" }.freeze

  def setup
    @dir = Dir.mktmpdir
    File.write(File.join(@dir, "fledge_target_ruby.rb"), Fledge::NativeBuild::TargetRuby::SOURCE)
    config = RbConfig::CONFIG.merge(TARGET)
    File.write(File.join(@dir, "target.rb"), <<~RUBY)
      module RbConfig
        CONFIG = #{config.inspect}
        MAKEFILE_CONFIG = CONFIG.transform_values(&:dup)
        def self.ruby = File.join(CONFIG["bindir"], CONFIG["ruby_install_name"] + CONFIG["EXEEXT"])
        def self.expand(value, _config = CONFIG) = value
      end
      CROSS_COMPILING = nil unless defined? CROSS_COMPILING
    RUBY
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # What +source+ prints as JSON, run by a Ruby that a build starts.
  def answer(source, options: "", env: {}, arguments: [])
    scrubbed = ENV.keys.grep(Fledge::NativeBuild::SCRUBBED).to_h { |name| [name, nil] }
    env = scrubbed.merge("RUBYLIB" => @dir, "RUBYOPT" => "--disable-gems #{options}-rfledge_target_ruby", "FLEDGE_RBCONFIG" => File.join(@dir, "target.rb"),
      "FLEDGE_SOUGHT" => File.join(@dir, "sought"), "LD" => "target-ld", "AS" => "target-as", "FLEDGE_TRIPLE" => "target-triple", **env)
    out, err, status = Open3.capture3(env, RbConfig.ruby, "-rjson", "-e", source, *arguments)
    assert_predicate status, :success?, err
    JSON.parse(out)
  end

  def test_rbconfig_and_rubygems_answer_for_the_target
    found = answer("puts JSON.generate([RbConfig::CONFIG.values_at('arch', 'DLEXT', 'LD', 'AS'), Gem::Platform.local.to_s, Gem.win_platform?, Gem.platforms.last.to_s])")

    assert_equal [%w[x64-mingw-ucrt so target-ld target-as], "x64-mingw-ucrt", true, "x64-mingw-ucrt"], found
  end

  # Linux's rbconfig.rb has an empty host_alias, which ffi's extconf.rb gives
  # its libffi's configure. Windows' has a name, which stays.
  def test_a_configure_script_is_told_that_it_compiles_for_another_system
    names = ["", "of-its-own"].map do |name|
      path = File.join(@dir, "target.rb")
      File.write(path, "#{File.read(path)}\nRbConfig::CONFIG['host_alias'] = RbConfig::MAKEFILE_CONFIG['host_alias'] = #{name.dump}\n")
      answer("puts JSON.generate([RbConfig::CONFIG['host_alias'], RbConfig::MAKEFILE_CONFIG['host_alias']])")
    end

    assert_equal [%w[target-triple target-triple], %w[of-its-own of-its-own]], names
  end

  # A gem chooses its sources and flags by these, as it does when it is
  # compiled on the target, where CROSS_COMPILING is nil, and
  # CROSS_COMPILING || RUBY_PLATFORM is the computer's in every build.
  def test_the_platform_constants_are_the_targets_and_cross_compiling_is_the_computers
    source = "puts JSON.generate([RUBY_PLATFORM, Ruby::PLATFORM, CROSS_COMPILING, CROSS_COMPILING || RUBY_PLATFORM, RUBY_DESCRIPTION, File::ALT_SEPARATOR])"

    assert_equal ["x64-mingw-ucrt", "x64-mingw-ucrt", RUBY_PLATFORM, RUBY_PLATFORM, RUBY_DESCRIPTION, File::ALT_SEPARATOR], answer(source)
  end

  # A gem's build starts Ruby again, by these, and its Rakefile or
  # extconf.rb may ask what computer it is on.
  def test_the_ruby_that_runs_is_this_computers
    found = answer("puts JSON.generate([RbConfig.ruby, Gem.ruby, RbConfig::CONFIG['bindir'], RbConfig::CONFIG['EXECUTABLE_EXTS']])")

    assert_equal [RbConfig.ruby, RbConfig.ruby, RbConfig::CONFIG["bindir"], RbConfig::CONFIG["EXECUTABLE_EXTS"].to_s], found
  end

  # The build of a build: a Ruby started by one that loaded it.
  def test_a_ruby_it_starts_answers_for_the_target_too
    found = answer("system(RbConfig.ruby, '-rjson', '-e', 'puts JSON.generate([RbConfig::CONFIG[%q(arch)], RUBY_PLATFORM, CROSS_COMPILING])')")

    assert_equal ["x64-mingw-ucrt", "x64-mingw-ucrt", RUBY_PLATFORM], found
  end

  # sqlite3's mini_portile2 puts sh before configure only for a RUBY_PLATFORM
  # of Windows, and Windows starts no script by its path.
  def test_a_windows_computer_starts_a_script_by_its_path
    windows = File.join(@dir, "windows.rb")
    File.write(windows, "Object.send(:remove_const, :RUBY_PLATFORM)\nRUBY_PLATFORM = 'x64-mingw-ucrt'\n")
    File.binwrite(File.join(@dir, "configure"), "#!/bin/sh\nexit 3\n")

    status = answer("Process.wait(spawn(#{File.join(@dir, 'configure').dump}))\nputs JSON.generate($?.exitstatus)", options: "-r#{windows} ")

    assert_equal 3, status
  end

  # rugged's extconf.rb starts CMake with new_pgroup when Gem.win_platform?
  # says so, which no other system's Ruby takes.
  def test_a_program_starts_with_the_process_group_of_either_system
    source = "ok = %i[pgroup new_pgroup].map { |group| Process.wait2(Process.spawn(RbConfig.ruby, '-e', 'exit 3', group => true)).last.exitstatus }\n" \
      "puts JSON.generate(ok)"

    assert_equal [3, 3], answer(source)
  end

  # rb_sys changes what it built with the tool when it finds one, and every
  # Mac has it.
  def test_apples_tool_is_not_found_and_others_are
    found = answer(<<~RUBY)
      module MakeMakefile
        def find_executable(name, path = nil) = "/usr/bin/\#{name}"
      end
      include MakeMakefile
      puts JSON.generate([find_executable("install_name_tool"), find_executable("cmake")])
    RUBY

    assert_equal [nil, "/usr/bin/cmake"], found
  end

  # Windows has no executable bit, and a program for Linux no .exe.
  def test_a_program_for_linux_is_executable_whatever_the_disk_says
    { "program" => "\x7FELF\x02\x01", "text" => "ELF", "short" => "" }.each { |name, bytes| File.binwrite(File.join(@dir, name), bytes) }

    found = answer("puts JSON.generate(%w[program text short absent].map { |name| File.executable?(File.join(#{@dir.dump}, name)) })")

    assert_equal [true, false, false, false], found
  end

  # A gem reads $mingw to learn whether it is compiled for Windows, as puma
  # does, and mkmf sets it from RUBY_PLATFORM.
  def test_mkmf_reads_the_targets_platform
    assert_equal true, answer("require 'mkmf'\nputs JSON.generate(!!$mingw)")
  end

  # NativeBuild's script puts MSYS2's tools on PATH for a Windows computer,
  # whatever the gems are compiled for.
  def test_the_build_script_on_a_windows_computer_finds_msys2_for_another_platform
    File.open(File.join(@dir, "target.rb"), "a") { |file| file.puts "RbConfig::CONFIG['arch'] = 'x86_64-linux'" }
    windows = File.join(@dir, "windows.rb")
    File.write(windows, "Object.send(:remove_const, :RUBY_PLATFORM)\nRUBY_PLATFORM = 'x64-mingw-ucrt'\n")
    msys2 = File.join(@dir, "msys64")
    Fledge::Entry.file("usr/bin/msys-2.0.dll", "").write_into(msys2)
    plan = File.join(@dir, "plan.json")
    File.write(plan, JSON.generate("home" => @dir, "cross" => true, "jobs" => [], "developers_ruby" => @dir, "result" => File.join(@dir, "result.json")))

    script = File.join(@dir, "script.rb")
    File.write(script, Fledge::NativeBuild::SCRIPT)

    found = answer("load #{script.dump}\nputs JSON.generate(ENV['RI_DEVKIT'])", options: "-r#{windows} ", env: { "MSYS2_PATH" => msys2 },
      arguments: [plan])

    assert_equal msys2.tr("/", "\\"), found
  end

  # mkmf defines these after this is loaded, in a module it reopens.
  def test_each_library_header_and_package_a_build_looks_for_is_noted
    answer(<<~RUBY)
      module MakeMakefile
        def have_library(library, function = nil, headers = nil, option = "") = library == "z"
        def find_library(library, function, *paths) = false
        def have_header(header, preheaders = nil, option = "") = header == "zlib.h"
        def find_header(header, *paths) = false
        def pkg_config(package, *options) = nil
      end
      include MakeMakefile
      have_library("z", "deflate")
      have_library(nil, "main")
      find_library("pq", "PQconnectdb", "/a", "/b")
      have_header("zlib.h")
      find_header("libpq-fe.h", "/a")
      pkg_config("vips")
      puts JSON.generate(true)
    RUBY

    assert_equal ["found library z", "missed library pq", "found header zlib.h", "missed header libpq-fe.h", "missed package vips"], File.readlines(File.join(@dir, "sought"), chomp: true)
  end
end
