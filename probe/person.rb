require_relative "common"
require "open-uri"
AWAY = "C:/msys64-away"
# What a person's terminal has: Windows, Git, and the Ruby its installer put on PATH.
def person(ruby)
  keep = ENV.to_h.reject { |k, _| k.match?(/\A(path|maker?|lang|prompt|tmpdir|home|manpath|aclocal_path|pkg_config_path|ri_devkit|(msys|mingw|ruby|gem|bundle).*)\z/i) }
  path = ["#{ruby}/bin", "C:/Windows/System32", "C:/Windows", "C:/Windows/System32/WindowsPowerShell/v1.0", "C:/Program Files/Git/cmd"]
  keep.merge("PATH" => path.join(";").tr("/", "\\"))
end
def fetch(name)
  to = "#{TEMP}/#{name}"
  URI.open("https://github.com/oneclick/rubyinstaller2/releases/download/rubyinstaller-head/#{name}", read_timeout: 120) { |io| IO.copy_stream(io, to) }
  to
end
def timed(what) = Process.clock_gettime(Process::CLOCK_MONOTONIC).then { |t| yield.tap { puts "  (#{what}: #{(Process.clock_gettime(Process::CLOCK_MONOTONIC) - t).round}s)" } }
def try(name, root, alone)
  ruby = "#{root}/bin/ruby.exe"
  env = person(root)
  hello = project(name)
  run(env, ruby, "-S", "gem", "install", "bundler", "-v", "4.1.1", tail: 4)
  run(env, ruby, "-S", "bundle", "_4.1.1_", "install", dir: hello, tail: 8, limit: 150)
  found(env, ruby, hello)
  head "#{name}: fledge build, #{alone}"
  build(env, ruby, hello)
  FileUtils.mv(AWAY, BARE)
  head "#{name}: the same, with another, bare MSYS2 in C:\\msys64"
  found(env, ruby, hello)
  build(env, ruby, hello)
  head "#{name}: the same, after ridk enable"
  run(env.merge("XDG_CACHE_HOME" => CACHE), "cmd.exe", "/d", "/c", "#{root.tr("/", "\\")}\\bin\\ridk.cmd enable && bundle exec fledge build", dir: hello, limit: 150)
ensure
  FileUtils.mv(BARE, AWAY) if File.directory?(BARE)
end
FileUtils.mv(BARE, AWAY) if File.directory?(BARE)
begin
  head "RubyInstaller's head build with its devkit"
  exe = timed("download") { fetch("rubyinstaller-devkit-head-arm.exe") }
  timed("install") { run(ENV.to_h, exe, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/CURRENTUSER", "/DIR=C:\\RubyDevkit", "/TASKS=nomodpath,noridkinstall", "/COMPONENTS=ruby,msys2", limit: 240) }
  puts "msys64 in the Ruby's folder: #{File.directory?("C:/RubyDevkit/msys64")}"
  try("devkit", "C:/RubyDevkit", "no other MSYS2")

  head "RubyInstaller's head build, then ridk install"
  exe = timed("download") { fetch("rubyinstaller-head-arm.exe") }
  timed("install") { run(ENV.to_h, exe, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/CURRENTUSER", "/DIR=C:\\RubyRidk", "/TASKS=nomodpath,noridkinstall", limit: 120) }
  timed("ridk install") { run(person("C:/RubyRidk"), "cmd.exe", "/d", "/c", "C:\\RubyRidk\\bin\\ridk.cmd install 1 3", limit: 300) }
  puts "msys64 in the Ruby's folder: #{File.directory?("C:/RubyRidk/msys64")}"
  run(ENV.to_h, "reg", "query", "HKCU\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall", "/s", "/f", "MSYS2", "/d")
  try("ridk", "C:/RubyRidk", "no other MSYS2")
ensure
  FileUtils.mv(AWAY, BARE) if File.directory?(AWAY)
end
