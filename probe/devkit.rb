require_relative "common"
root = "C:/RubyDevkit"; away = "C:/msys64-away"
exe = download("https://github.com/oneclick/rubyinstaller2/releases/download/rubyinstaller-head/rubyinstaller-devkit-head-#{ENV.fetch("DEVKIT")}.exe", "#{TEMP}/devkit.exe")
run(ENV.to_h, exe, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/CURRENTUSER", "/DIR=C:\\RubyDevkit", "/TASKS=nomodpath,noridkinstall", "/COMPONENTS=ruby,msys2", limit: 240)
# A person's terminal: Windows, Git, and their Ruby.
env = ENV.to_h.reject { |k, _| k.match?(/\A(path|make|lang|prompt|tmpdir|home|manpath|aclocal_path|pkg_config_path|ri_devkit|(msys|mingw|ruby|gem|bundle).*)\z/i) }
env["PATH"] = ["#{root}/bin", "C:/Windows/System32", "C:/Windows", "C:/Windows/System32/WindowsPowerShell/v1.0", "C:/Program Files/Git/cmd"].join(";").tr("/", "\\")
ruby = "#{root}/bin/ruby.exe"
run(env, ruby, "-v"); run(env, ruby, "-S", "gem", "install", "--no-document", "bundler", "-v", "4.1.1", tail: 2)
build("devkit, another MSYS2 in C:/msys64, the fix", FIX, env, ruby, "#{root}/msys64")
begin
  FileUtils.mv(BARE, away) if File.directory?(BARE)
  build("devkit alone, the fix", FIX, env, ruby, "#{root}/msys64")
  build("devkit alone, v0.19.2 as control", OLD, env, ruby, "#{root}/msys64")
ensure
  FileUtils.mv(away, BARE) if File.directory?(away)
end
