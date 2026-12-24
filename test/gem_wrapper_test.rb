# frozen_string_literal: true

require_relative "test_helper"
require "rubygems/installer"

# Fledge::GemWrapper writes RubyGems' wrapper for a gem's command without
# running a Ruby. Each test holds it to what the RubyGems of the Ruby
# running the tests writes, which mise.toml pins to the Ruby the
# runtimes carry, for a wrapper as a runtime's RubyGems writes it: with
# Gem.ruby as /usr/bin/env ruby, no custom_shebang, and a Ruby built
# with --enable-load-relative.
class GemWrapperTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The text RubyGems' own Gem::Installer writes for +program+ of the gem
  # +gem+ whose script holds +script+.
  def rubygems(gem, program, script)
    spec = Gem::Specification.new do |s|
      s.name = gem
      s.version = "1.0.0"
      s.bindir = "exe"
      s.executables = [program]
    end
    installer = LoadRelative.for_spec(spec, install_dir: @dir, env_shebang: false, wrappers: true)
    path = File.join(installer.gem_dir, "exe", program)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, script)
    as_runtimes_write { installer.app_script_text(program) }
  end

  # RubyGems' installer for a Ruby built with --enable-load-relative,
  # which the Ruby running the tests need not be, and named as a Windows
  # runtime's is.
  class LoadRelative < Gem::Installer
    def rb_config = RbConfig::CONFIG.merge("LIBRUBY_RELATIVE" => "yes", "RUBY_INSTALL_NAME" => "ruby", "EXEEXT" => ".exe")

    # What it writes into a .bat file in +bindir+ for +program+.
    def batch(bindir, program) = windows_stub_script(bindir, program)
  end

  # Runs the block with Gem.ruby as an app's is, /usr/bin/env ruby,
  # and no custom_shebang from a .gemrc of this computer's.
  def as_runtimes_write
    ruby = Gem.instance_variable_get(:@ruby)
    configuration = Gem.configuration
    shebang = configuration[:custom_shebang]
    Gem.instance_variable_set(:@ruby, Fledge::GemWrapper::RUBY)
    configuration[:custom_shebang] = nil
    yield
  ensure
    Gem.instance_variable_set(:@ruby, ruby)
    configuration[:custom_shebang] = shebang if configuration
  end

  def assert_written_as_rubygems_writes(gem, program, script)
    expected = rubygems(gem, program, script)

    assert_equal expected, Fledge::GemWrapper.new(gem:, program:, script:).text
  end

  def test_a_command_whose_script_runs_ruby_plainly
    assert_written_as_rubygems_writes("rake", "rake", "#!/usr/bin/env ruby\nrequire 'rake'\n")
  end

  def test_the_options_on_the_scripts_line_are_kept
    assert_written_as_rubygems_writes("tool", "tool", "#!/usr/local/bin/ruby3.4 -w --disable-did_you_mean\r\nputs 1\n")
  end

  def test_a_script_without_a_shebang_line
    assert_written_as_rubygems_writes("tool", "tool-cli", "puts 'no line for the kernel'\n")
  end

  def test_an_empty_script
    assert_written_as_rubygems_writes("tool", "tool", "")
  end

  def test_a_name_with_a_quote_or_a_backslash_is_escaped
    assert_written_as_rubygems_writes("tool", "it's\\here", "#!/usr/bin/env ruby\n")
  end

  # Bundler's own wrapper loads no gemdeps, and passes a version given
  # as _VERSION_ on to Bundler.
  def test_bundlers_wrapper_is_bundlers
    assert_written_as_rubygems_writes("bundler", "bundle", "#!/usr/bin/env ruby\n")
  end

  # RubyGems writes a .bat on Windows, in text mode, so each of its lines
  # ends with a carriage return.
  def test_the_batch_file_is_the_one_rubygems_writes_on_windows
    FileUtils.touch(File.join(@dir, "ruby.exe"))
    installer = LoadRelative.for_spec(Gem::Specification.new("tool", "1.0.0"), install_dir: @dir)

    expected = installer.batch(@dir, "tool").gsub("\n", "\r\n")

    assert_equal expected, Fledge::GemWrapper.new(gem: "tool", program: "tool", script: "").batch_file
  end

  def test_a_gems_name_that_rubygems_refuses_is_refused
    error = assert_raises(Fledge::Error) { Fledge::GemWrapper.new(gem: "o'neil", program: "run", script: "") }

    assert_equal "a gem named \"o'neil\" can't have executables: RubyGems takes letters, numbers, dots, hyphens, and underscores", error.message
  end

  def test_a_commands_name_that_is_not_a_files_is_refused
    ["", ".", "..", "a/b", "a\nb"].each do |program|
      error = assert_raises(Fledge::Error) { Fledge::GemWrapper.new(gem: "tool", program:, script: "") }

      assert_equal "gem tool's executable #{program.inspect} is not a file's name", error.message
    end
  end
end
