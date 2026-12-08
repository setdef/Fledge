# frozen_string_literal: true

require "digest"
require "fileutils"
require "open3"
require "rubygems/package"
require_relative "../../tasks/fixture_gems"

# test/fixtures/weave, made ready to build on this computer: weave's two
# libraries compiled for it with its C compiler, as weave's author would
# compile them before publishing the gem, its .gem file built from them
# into the project's vendor/cache, and the file's SHA-256 written into
# its Gemfile.lock. Compiled files differ from one computer and compiler
# to the next, so no checkout keeps them, nor a lockfile that checks them.
module WovenProject
  FIXTURE = File.expand_path("../fixtures/weave", __dir__)
  # The names each library gives itself, by which the other needs it.
  NAMES = { "so" => "libweft.so.1", "dylib" => "@rpath/libweft.1.dylib" }.freeze

  # Writes the project into +dir+ and returns its folder. +compiler+ is
  # the C compiler to run.
  def self.write(dir, compiler: ENV.fetch("CC", "cc"))
    project = File.join(dir, "weave")
    FileUtils.cp_r(FIXTURE, project)
    source = File.join(project, "weave")
    compile(source, compiler)
    spec = Gem::Specification.load(File.join(source, "weave.gemspec"))
    built = Dir.chdir(source) { Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { File.expand_path(Gem::Package.build(spec)) } }
    path = File.join(project, "vendor", "cache", File.basename(built))
    FileUtils.mkdir_p(File.dirname(path))
    FileUtils.mv(built, path)
    FileUtils.rm_rf(source)
    FixtureGems.relock(File.join(project, "Gemfile.lock"), spec, Digest::SHA256.file(path).hexdigest)
    project
  end

  # Compiles libweft, which names itself as NAMES says, and libwarp, which
  # links it and so needs it by that name, into +source+'s lib/, named for
  # this computer's processor, as weave's Ruby opens them.
  def self.compile(source, compiler)
    darwin = RUBY_PLATFORM.include?("darwin")
    suffix = darwin ? "dylib" : "so"
    weft, warp = %w[weft warp].map { |name| File.join(source, "lib", "lib#{name}.#{RUBY_PLATFORM.split('-').first}.#{suffix}") }
    flags = darwin ? ["-dynamiclib", "-mmacosx-version-min=#{Fledge::Platform::MACOS_MINIMUM}"] : ["-shared", "-fPIC"]
    names = darwin ? [["-install_name", NAMES.fetch("dylib")], ["-install_name", "@rpath/libwarp.1.dylib"]] : [["-Wl,-soname,#{NAMES.fetch('so')}"], []]
    run(compiler, *flags, *names.first, "-o", weft, File.join(source, "src", "weft.c"))
    run(compiler, *flags, *names.last, "-o", warp, File.join(source, "src", "warp.c"), weft)
  end

  def self.run(*command)
    output, status = Open3.capture2e(*command)
    raise "#{command.join(' ')} failed:\n#{output}" unless status.success?
  end
end
