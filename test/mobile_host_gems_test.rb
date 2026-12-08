# frozen_string_literal: true

require_relative "test_helper"
require "tmpdir"

# The gems a Rakefile's build requires, compiled for this computer
# (Fledge::MobileExtensions::HostGems), with a build that compiles
# nothing and records what it was asked for, so no gem is fetched and no
# compiler runs (test/integration/mobile_extensions_build_test.rb runs
# a real Rakefile whose gem needs another compiled here).
class MobileHostGemsTest < Minitest::Test
  # A Fledge::NativeBuild that compiles nothing, and keeps the names of
  # the gems and the options of each call.
  class Build
    attr_reader :calls

    def initialize = @calls = []

    def call(packages, build_args:)
      @calls << [packages.keys.map(&:name), build_args]
      packages
    end
  end

  HostGems = Fledge::MobileExtensions::HostGems
  Locked = Data.define(:name)
  Package = Data.define(:spec, :contents)

  def setup
    @work = Dir.mktmpdir
    @build = Build.new
  end

  def teardown
    FileUtils.rm_rf(@work)
  end

  # The ffi gem compiles for this computer with the libffi it bundles,
  # whatever libffi the computer offers, as ffi's own precompiled gems do
  # (HostGems::BUILD_ARGS says why), and its require paths go on the load
  # path, written out with what the build left.
  def test_ffi_compiles_with_the_libffi_it_bundles_and_goes_on_the_load_path
    gems = host_gems({ "thing" => ["ffi"], "ffi" => [] })

    assert_equal [File.join(@work, "ffi-1.17.4", "lib")], gems.load_path
    assert_equal [[["ffi"], { "ffi" => ["--disable-system-libffi"] }]], @build.calls
    assert_path_exists File.join(@work, "ffi-1.17.4", "lib", "ffi.rb")
  end

  # Only the gems the Rakefiles' gems depend on, at any depth, compile,
  # and each once, however many paths lead to it.
  def test_only_the_dependencies_of_the_rakefiles_gems_compile_each_once
    gems = host_gems({ "thing" => %w[ffi-compiler ffi], "ffi-compiler" => %w[ffi rake], "ffi" => [], "rake" => [], "other" => [] })

    gems.load_path
    gems.load_path

    assert_equal [[%w[ffi-compiler ffi rake], HostGems::BUILD_ARGS]], @build.calls
  end

  # A HostGems for a Rakefile's gem, +thing+, whose gems and each gem's
  # dependencies are +graph+'s, every one at 1.17.4.
  private def host_gems(graph)
    specs = graph.to_h { |name, needs| [name, spec(name, needs)] }
    dependencies = specs.except("thing").to_h { |name, spec| [Locked.new(name:), Package.new(spec:, contents: { "lib/#{name}.rb" => "" })] }
    HostGems.new(specs: [specs.fetch("thing")], dependencies:, build: @build, work: @work)
  end

  private def spec(name, needs)
    Gem::Specification.new do |spec|
      spec.name = name
      spec.version = "1.17.4"
      needs.each { |need| spec.add_dependency(need) }
    end
  end
end
