require "fileutils"
require "open3"
$stdout.sync = true
TEMP = ENV.fetch("RUNNER_TEMP").tr("\\", "/")
CACHE = "#{TEMP}/cache"
BARE = "C:/msys64"
def head(text) = puts("\n######## #{text}")
# Runs +cmd+ for at most +limit+ seconds. Its output goes to a file, so a
# process it leaves behind holds no pipe this waits on.
def run(env, *cmd, dir: Dir.pwd, tail: 25, limit: 60)
  log = "#{TEMP}/out-#{$count = $count.to_i + 1}.txt"
  pid = Process.spawn(env, *cmd, chdir: dir, unsetenv_others: true, in: File::NULL, %i[out err] => [log, "w"])
  waiter = Process.detach(pid)
  unless waiter.join(limit)
    system("C:/Windows/System32/taskkill.exe", "/T", "/F", "/PID", pid.to_s, %i[out err] => File::NULL)
    waiter.join(10)
  end
  status = waiter.alive? ? nil : waiter.value
  out = File.binread(log).force_encoding("UTF-8").scrub.gsub("\r", "")
  puts out.lines.last(tail).map { |l| "    #{l[0, 400].chomp}" }
  puts "  => #{status ? status.exitstatus.inspect : "HUNG past #{limit}s"} #{status&.success? ? "PASS" : "FAIL"} #{cmd.join(" ")[0, 160]}"
  [out, status&.success?]
rescue SystemCallError => e
  puts "  => could not start: #{e.message}"
  ["", false]
end
def project(name)
  dir = "#{TEMP}/#{name}"
  FileUtils.mkdir_p(dir)
  File.write("#{dir}/main.rb", "puts 'hi'\n")
  File.write("#{dir}/fledge.kdl", "name \"hello\"\n")
  File.write("#{dir}/Gemfile", "source \"https://rubygems.org\"\ngem \"fledge\", github: \"setdef/Fledge\", ref: \"#{ENV.fetch("GITHUB_SHA")}\"\n")
  dir
end
# The MSYS2 fledge's lookup finds from +env+, its Ruby's folder being the
# runtime's, in the build's work folder, which holds none.
def found(env, ruby, dir)
  code = 'require "fledge"; require "fledge/native_build"; m = Fledge::NativeBuild::Msys2; puts "fledge finds: #{m.find(ENV.to_h, topdir: "C:/no/such/ruby").inspect}"'
  run(env, ruby, "-S", "bundle", "exec", ruby, "-e", code, dir:)
end
RESULTS = []
# One build under each candidate, in its own words; +enable+ is ridk.cmd, run first.
def builds(name, env, ruby, dir, only: %w[none B E], enable: nil)
  only.each do |fix|
    head "#{name}, fix #{fix}"
    FileUtils.rm_rf("#{dir}/dist")
    env = env.merge("XDG_CACHE_HOME" => CACHE, "PROBE_FIX" => fix)
    command = enable ? ["cmd.exe", "/d", "/c", "#{enable.tr("/", "\\")} enable >NUL && bundle exec fledge build"] : [ruby, "-S", "bundle", "exec", "fledge", "build"]
    out, ok = run(env, *command, dir:, limit: 150, tail: 5)
    said = out[/PROBE MSYS2: .*/] || out[/MSYS2 could not be found/]
    exe = Dir["#{dir}/dist/**/hello.exe"].first
    ran = exe ? IO.popen([exe], &:read).strip : nil
    RESULTS << [name, fix, ok ? "PASS" : "FAIL", said, out[/Segmentation fault/], "app says #{ran.inspect}"]
  end
end
at_exit { puts "\n######## RESULTS", RESULTS.map { |r| r.compact.join(" | ") } }
