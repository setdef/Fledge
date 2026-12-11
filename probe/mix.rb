require_relative "common"
OWN = ENV.fetch("RI_DEVKIT").tr("\\", "/")
all = ENV.to_h
head "the smallest mix"
mk = "#{TEMP}/mix"; FileUtils.mkdir_p(mk)
File.write("#{mk}/Makefile", <<~M)
  echo:
  \t@echo ran echo from PATH
  rm:
  \trm -f nosuch
  native:
  \tclang --version
  shell:
  \techo one; echo two
  own:
  \t/usr/bin/echo ran make's own echo
M
win = ->(*dirs) { dirs.map { |d| d.tr("/", "\\") }.join(";") }
sys = "C:\\Windows\\System32;C:\\Windows"
base = all.reject { |k, _| k.casecmp?("path") }
orders = { "bare first (fledge's order)" => win["#{BARE}/usr/bin", "#{OWN}/clangarm64/bin", "#{OWN}/usr/bin"], "setup-ruby's only" => win["#{OWN}/clangarm64/bin", "#{OWN}/usr/bin"] }
# The same runtime in another folder, and the bare one's programs on setup-ruby's runtime.
copy = ->(to, programs, runtime) do
  FileUtils.mkdir_p("#{to}/usr/bin")
  %w[echo.exe rm.exe].each { |f| FileUtils.cp("#{programs}/usr/bin/#{f}", "#{to}/usr/bin/#{f}") }
  Dir["#{programs}/usr/bin/msys-{intl,iconv}*.dll"].each { |f| FileUtils.cp(f, "#{to}/usr/bin") }
  FileUtils.cp("#{runtime}/usr/bin/msys-2.0.dll", "#{to}/usr/bin/msys-2.0.dll")
  win["#{to}/usr/bin", "#{OWN}/clangarm64/bin", "#{OWN}/usr/bin"]
end
orders["a copy of setup-ruby's echo and runtime, elsewhere, first"] = copy["C:/mix1", OWN, OWN]
orders["the bare echo on setup-ruby's runtime, elsewhere, first"] = copy["C:/mix2", BARE, OWN]
orders["setup-ruby's echo on the bare runtime, elsewhere, first"] = copy["C:/mix3", OWN, BARE]
orders.each do |name, path|
  head "make, #{name}"
  %w[echo rm native shell own].each { |t| run(base.merge("PATH" => "#{path};#{sys}"), "#{OWN}/usr/bin/make.exe", t, dir: mk, tail: 4, limit: 15) }
end
head "each echo, from each shell and from no MSYS2"
env = base.merge("PATH" => sys)
[BARE, OWN].each do |echo|
  run(env, "#{echo}/usr/bin/echo.exe", "started by Ruby", limit: 15)
  [BARE, OWN].each { |sh| run(env, "#{sh}/usr/bin/bash.exe", "--noprofile", "--norc", "-c", "'#{echo}/usr/bin/echo.exe' started; echo status $?", limit: 15) }
end
head "strace of make starting the bare echo"
log = "#{mk}/strace.txt"
run(base.merge("PATH" => "#{orders.values.first};#{sys}"), "#{OWN}/usr/bin/strace.exe", "-o", log, "#{OWN}/usr/bin/make.exe", "echo", dir: mk, tail: 4, limit: 15)
puts File.read(log, mode: "rb").scrub.lines.grep(/^---/).map { |l| l[0, 220] }.last(60) if File.exist?(log)
head "Windows' own record of crashes"
run(all, "pwsh", "-NoProfile", "-Command", "Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='Application Error'} -MaxEvents 4 -ErrorAction SilentlyContinue | Format-List TimeCreated, Message", tail: 60)
