# frozen_string_literal: true

require "stringio"
require_relative "gems"
require_relative "git_repos"
require_relative "loopback_server"
require_relative "xcode_project"
require_relative "xcodegen"

# What a test of fledge ios project or fledge android project builds
# with: fake phones' runtimes, projects of a script or of a gem, whose
# locked gems a server on this computer serves, and the command itself.
module MobileBuild
  include XcodeGenRequired
  include XcodeProjectFile

  def setup
    @dir = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@dir, ".git"))
    @runtimes = File.join(@dir, "runtimes")
    FileUtils.mkdir_p(@runtimes)
    Fledge::MobilePlatform.names.each { |name| FakeRuntime.write_mobile(@runtimes, Fledge::MobilePlatform.find(name)) }
    @gems = File.join(@dir, "gems")
    FileUtils.mkdir_p(@gems)
    @routes = {}
    @server = LoopbackServer.new(@routes)
  end

  def teardown
    @server.stop
    FileUtils.rm_rf(@dir)
  end

  # Runs fledge PHONE project with +argv+, and returns its standard
  # output, standard error, and exit status.
  # The absolute path of +path+, as a build run in @dir prints it.
  def absolute(path)
    Dir.chdir(@dir) { File.expand_path(path) }
  end

  def build(phone, *argv, host: "x86_64-linux", ruby: RUBY_VERSION)
    out = StringIO.new
    err = StringIO.new
    env = { "FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache") }
    command = Fledge::CLI::Build.new(out:, err:, env:, host: Gem::Platform.new(host), ruby:, sums: FakeRuntime.sums(@runtimes),
      gemspec_loads: NO_GEMSPEC_LOADS, phone: Fledge::MobilePlatform.new(name: phone))
    status = Dir.chdir(@dir) { command.call(argv) }
    [out.string, err.string, status]
  end

  # A lone script with the fledge.kdl +config+ and, when +icons+ names
  # sizes, an icon's PNG of each, as icons/app-SIZE.png.
  def script_app(config, icons: [])
    root = FakeApp.write(@dir)
    File.write(File.join(root, "fledge.kdl"), config)
    FileUtils.mkdir_p(File.join(root, "icons"))
    icons.each { |size| File.write(File.join(root, "icons", "app-#{size}.png"), "PNG #{size}") }
    root
  end

  def gem_project(dependencies:, locked:, **)
    locked.each { |gem| @routes["/gems/#{gem.file_name}"] = [200, {}, File.binread(gem.path)] }
    root = FakeProject.write(@dir, dependencies:, locked:, remote: @server.url("/"), **)
    File.write(File.join(root, "fledge.kdl"), "identifier \"com.example.MyApp\"\n")
    root
  end

  def read(*path)
    File.read(File.join(@dir, *path))
  end

  # The settings of the app's target, +name+, in the iOS project that
  # fledge ios project wrote into the folder +project+, by configuration.
  def app_settings(project, name)
    xcode_settings(File.read(File.join(project, "#{name}.xcodeproj", "project.pbxproj")), name)
  end

  # Writes +files+, by path, into the project's folder +host+.
  def host_files(root, host, files)
    files.each do |path, text|
      file = File.join(root, host, path)
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, text)
    end
  end
end
