require "fileutils"
require "open3"
$stdout.sync = true
TEMP = ENV.fetch("RUNNER_TEMP").tr("\\", "/")
CACHE = "#{TEMP}/cache"
BARE = "C:/msys64"
def head(text) = puts("\n######## #{text}")
def run(env, *cmd, dir: Dir.pwd, tail: 25)
  out, status = Open3.capture2e(env, *cmd, chdir: dir, unsetenv_others: true)
  out = out.scrub.gsub("\r", "")
  puts out.lines.last(tail).map { |l| "    #{l[0, 400]}" }.join, "  => #{status.exitstatus.inspect} #{status.success? ? "PASS" : "FAIL"} #{cmd.join(" ")[0, 160]}"
  [out, status.success?]
rescue SystemCallError => e
  puts "  => could not start: #{e.message}"
  ["", false]
end
def project(name)
  dir = "#{TEMP}/#{name}"
  FileUtils.mkdir_p(dir)
  File.write("#{dir}/main.rb", "puts 'hi'\n")
  File.write("#{dir}/fledge.kdl", "name \"hello\"\n")
  File.write("#{dir}/Gemfile", "source \"https://rubygems.org\"\ngem \"fledge\", github: \"setdef/Fledge\", tag: \"#{ENV.fetch("TAG")}\"\n")
  dir
end
# The MSYS2 fledge's lookup finds from +env+, its Ruby's folder being the
# runtime's, in the build's work folder, which holds none.
def found(env, ruby, dir)
  code = 'require "fledge"; require "fledge/native_build"; m = Fledge::NativeBuild::Msys2; puts "fledge finds: #{m.find(ENV.to_h, topdir: "C:/no/such/ruby").inspect}"'
  run(env, ruby, "-S", "bundle", "exec", ruby, "-e", code, dir:)
end
def build(env, ruby, dir)
  FileUtils.rm_rf("#{dir}/dist")
  run(env.merge("XDG_CACHE_HOME" => CACHE), ruby, "-S", "bundle", "exec", "fledge", "build", dir:).last
end
