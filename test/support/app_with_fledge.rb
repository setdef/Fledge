# frozen_string_literal: true

require "fledge/assembly/fledge_tool"
require_relative "gem_app_build"
require_relative "git_repos"
require_relative "vendored"

# An app with Fledge in it (build-tools) and with a compiled gem, and the
# projects that its Fledge builds, on fake runtimes, which compile nothing: a
# project's vendor/fledge has the gem that the app is built with (Vendored).
# test/integration/fledge_app_test.rb does it with a compiler.
module AppWithFledge
  include GemAppBuild

  MACHO = Binaries.macho(needed: ["/usr/lib/libSystem.B.dylib"])
  MAC = "arm64-darwin-25"
  ENGINE = "Engine-arm64-darwin"
  GEM_DIR = "lib/ruby/gems/4.1.0+5"

  # The Fledge of a build whose app gets no copy of it.
  class Tool < Fledge::Assembly::FledgeTool::Absent
    def check = nil
  end

  # The gem +name+, whose extension no build here compiles.
  def source(name, version = "1.0.0", files: {}, **)
    FakeGem.build(@gems, name, version, extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => "raise 'compiled'\n", "lib/#{name}.rb" => "# #{name}\n" }.merge(files), **)
  end

  # The console app +name+, which locks +gems+ and whose fledge.kdl has
  # +config+ too.
  def app(name, *gems, config: "", **)
    root = project(name:, dependencies: gems.to_h { |gem| [gem.name, ">= 0"] }, locked: gems, platforms: ["ruby", *Fledge::Platform.names], **)
    File.write(File.join(root, "fledge.kdl"), "name \"#{name.capitalize}\"\nkind \"console\"\n#{config}")
    root
  end

  # Builds the project at +root+ for a Mac, with the Fledge in +around+, and
  # keeps in @said what it says, for a build that raises.
  def build_with(around, root, *argv, host: MAC, env: {}, **)
    out = StringIO.new
    err = @said = StringIO.new
    env = { "FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache") }.merge(env)
    command = Fledge::CLI::Build.new(out:, err:, env:, host: Gem::Platform.new(host), sums: FakeRuntime.sums(@runtimes), gemspec_loads: NO_GEMSPEC_LOADS, fledge: Tool.new, **around, **)
    status = Dir.chdir(@dir) { command.call([*argv, root]) }
    [status, err.string]
  end

  # The folder of the app Engine, which has Fledge and +gems+ compiled, each to
  # +content+.
  def engine(*gems, content: MACHO, config: "", **)
    root = app("engine", *gems, config: "build-tools #true\n#{config}")
    Vendored.keep_for_mac(root, @runtimes, gems, content:, **)
    status, err = build_with({}, root)
    assert_equal 0, status, err
    File.join(@dir, "dist", ENGINE)
  end
end
