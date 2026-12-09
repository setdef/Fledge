# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "../test_helper"

# Fledge's RubyGems defaults (runtime/rubygems/operating_system.rb), as
# a Ruby loads them when RubyGems starts, in a Ruby of their own.
class RubygemsDefaultsTest < Minitest::Test
  DEFAULTS = File.expand_path("../../runtime/rubygems/operating_system.rb", __dir__)

  # A stand-in for RubyInstaller's library in site_ruby, shaped as
  # ruby_installer/runtime.rb and its autoloads are at RubyInstaller
  # 92a692c, whose methods raise when called, as nothing of Fledge's may
  # call them at boot but DllDirectory.new, which records its folder. Ridk is an autoload RubyInstaller's start-up never
  # loads, so it must stay unloaded.
  FAKE_RUBY_INSTALLER = {
    "ruby_installer/runtime.rb" => <<~RUBY,
      module RubyInstaller
        module Runtime
          autoload :Colors, "ruby_installer/runtime/colors"
          autoload :DllDirectory, "ruby_installer/runtime/dll_directory"
          autoload :Msys2Installation, "ruby_installer/runtime/msys2_installation"
          autoload :Ridk, "ruby_installer/runtime/ridk"
          def self.method_missing(name, *) = raise("RubyInstaller::Runtime.\#{name} was called")
          def self.respond_to_missing?(*) = true
        end
      end
    RUBY
    "ruby_installer/runtime/colors.rb" => "module RubyInstaller::Runtime::Colors; end\n",
    "ruby_installer/runtime/dll_directory.rb" => <<~RUBY,
      require "win32/dll_directory"
      class RubyInstaller::Runtime::DllDirectory
        def self.method_missing(name, *) = raise("DllDirectory.\#{name} was called")
        def self.respond_to_missing?(*) = true

        # As RubyInstaller's: hands the expanded path to AddDllDirectory,
        # which converts it to UTF-16LE. Here it is only recorded.
        def initialize(path)
          path = File.expand_path(path)
          path.encode(Encoding::UTF_16LE)
          ($dll_directories ||= []) << path
        end
      end
    RUBY
    "ruby_installer/runtime/msys2_installation.rb" => <<~RUBY,
      class RubyInstaller::Runtime::Msys2Installation
        include RubyInstaller::Runtime::Colors
        def self.method_missing(name, *) = raise("Msys2Installation.\#{name} was called")
        def self.respond_to_missing?(*) = true
      end
    RUBY
    "ruby_installer/runtime/ridk.rb" => "raise 'ridk was loaded'\n",
    "win32/dll_directory.rb" => <<~RUBY,
      module Win32
        module DllDirectory
          def self.method_missing(name, *) = raise("Win32::DllDirectory.\#{name} was called")
          def self.respond_to_missing?(*) = true
        end
      end
    RUBY
  }.freeze

  # What a Ruby has loaded of the stand-in once it has loaded the
  # defaults, as Windows (+windows+ true) or another system: the files,
  # relative to site_ruby, then defined?(RubyInstaller),
  # defined?(Win32), and how many of Ruby's UTF-16LE encoding files it
  # has loaded, and the folders it added to the DLL search, each on a
  # line. That Ruby starts without
  # RubyGems and without the RUBYOPT bundle exec sets, so that a Ruby
  # from RubyInstaller, which loads RubyInstaller's own
  # operating_system.rb with RubyGems, defines nothing before the
  # defaults do; Gem is a stand-in that answers win_platform? as
  # +windows+ says. The stand-in is the only RubyInstaller library it
  # can load: a RubyInstaller Ruby's own site_ruby, which holds the real
  # one, leaves its load path.
  private def ruby_installer_after_boot(windows:, library: FAKE_RUBY_INSTALLER)
    Dir.mktmpdir do |dir|
      site_ruby = File.realpath(dir)
      library.each do |path, source|
        FileUtils.mkdir_p(File.dirname(File.join(site_ruby, path)))
        File.write(File.join(site_ruby, path), source)
      end
      code = "module Gem; def self.win_platform? = #{windows}; end; $LOAD_PATH.reject! { _1.include?('site_ruby') }; " \
        "$LOAD_PATH.unshift(ARGV[0]); load ARGV[1]; " \
        "p $LOADED_FEATURES.filter_map { _1.dup.delete_prefix!(ARGV[0] + '/') }.sort, " \
        "defined?(RubyInstaller), defined?(Win32), $LOADED_FEATURES.grep(%r{/enc/utf_16le\\.[^/]+\\z}).size, " \
        "$dll_directories.to_a"
      out, err, status = Open3.capture3({ "RUBYOPT" => nil, "RUBYLIB" => nil }, RbConfig.ruby, "--disable-gems", "-e", code,
        site_ruby, DEFAULTS)
      assert status.success?, err

      out.lines(chomp: true)
    end
  end

  # A Ruby Fledge builds has no RubyInstaller library and keeps no DLL in
  # its archdir, so even where a RubyInstaller library is on the load path
  # the defaults load none of it and add no folder to the DLL search, as
  # stock Ruby adds none.
  def test_on_windows_the_defaults_load_no_rubyinstaller_library_and_search_no_more_folders
    assert_equal ["[]", "nil", "nil", "0", "[]"], ruby_installer_after_boot(windows: true)
  end

  def test_elsewhere_the_defaults_load_no_rubyinstaller_library_either
    assert_equal ["[]", "nil", "nil", "0", "[]"], ruby_installer_after_boot(windows: false)
  end
end
