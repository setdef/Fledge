require "digest"
require "fileutils"
require "open-uri"
$stdout.sync = true
TEMP = ENV.fetch("RUNNER_TEMP").tr("\\", "/")
BARE = "C:/msys64"
PLATFORM = ENV.fetch("PLATFORM")
FIX = %(ref: "#{ENV.fetch("FIX")}")
OLD = %(tag: "v0.19.2")
def head(text) = puts("\n######## #{text}")
def run(env, *cmd, dir: Dir.pwd, tail: 25, limit: 60)
  log = "#{TEMP}/out-#{Process.pid}-#{$count = $count.to_i + 1}.txt"
  pid = Process.spawn(env, *cmd, chdir: dir, unsetenv_others: true, in: File::NULL, %i[out err] => [log, "w"])
  waiter = Process.detach(pid)
  unless waiter.join(limit)
    system("C:/Windows/System32/taskkill.exe", "/T", "/F", "/PID", pid.to_s, %i[out err] => File::NULL)
    waiter.join(10)
  end
  status = waiter.alive? ? nil : waiter.value
  out = File.binread(log).force_encoding("UTF-8").scrub.gsub("\r", "")
  puts out.lines.last(tail).map { |l| "    #{l[0, 300].chomp}" }
  puts "  => #{status ? status.exitstatus.inspect : "HUNG past #{limit}s"} #{status&.success? ? "PASS" : "FAIL"} #{cmd.join(" ")[0, 140]}"
  [out, status&.success?]
rescue SystemCallError => e
  puts "  => could not start: #{e.message}"
  ["", false]
end
def download(url, to)
  URI.open(url, read_timeout: 120) { |io| IO.copy_stream(io, to) }
  to
end
# v0.19.2's runtime, by its SHA-256, under the name each version looks for:
# the fix's version has no release.
RUNTIMES = "#{TEMP}/runtimes"
unless File.directory?(RUNTIMES)
  FileUtils.mkdir_p(RUNTIMES)
  file = download("https://github.com/setdef/Fledge/releases/download/v0.19.2/fledge-runtime-0.19.2-#{PLATFORM}.tar.gz", "#{RUNTIMES}/fledge-runtime-0.19.2-#{PLATFORM}.tar.gz")
  Digest::SHA256.file(file).hexdigest == ENV.fetch("RUNTIME_SHA256") or abort "the runtime's SHA-256 differs"
  FileUtils.cp(file, "#{RUNTIMES}/fledge-runtime-0.19.3-#{PLATFORM}.tar.gz")
end
# An app whose gem's C extension holds the MSYS2 that compiled it.
def project(name, fledge)
  dir = "#{TEMP}/#{name}"
  FileUtils.mkdir_p("#{dir}/witness/ext/witness")
  File.write("#{dir}/Gemfile", %(source "https://rubygems.org"\ngem "fledge", github: "setdef/Fledge", #{fledge}\ngem "witness", path: "witness"\n))
  File.write("#{dir}/fledge.kdl", "name \"hello\"\n")
  File.write("#{dir}/main.rb", %(require "bigdecimal"\nrequire "witness/witness"\nputs "ran: \#{BigDecimal("1.5").to_s("F")}, compiled with \#{WITNESS}"\n))
  File.write("#{dir}/witness/witness.gemspec", %(Gem::Specification.new("witness", "1.0.0") { |s| s.summary = "w"; s.authors = ["w"]; s.files = Dir["ext/**/*"]; s.extensions = ["ext/witness/extconf.rb"] }\n))
  File.write("#{dir}/witness/ext/witness/extconf.rb", %(require "mkmf"\nFile.write("where.h", "#define WHERE \#{ENV["RI_DEVKIT"].tr("\\\\", "/").dump}\\n")\ncreate_makefile("witness/witness")\n))
  File.write("#{dir}/witness/ext/witness/witness.c", %(#include <ruby.h>\n#include "where.h"\nvoid Init_witness(void) { rb_define_global_const("WITNESS", rb_str_new_cstr(WHERE)); }\n))
  dir
end
RESULTS = []
def build(name, fledge, env, ruby, expected)
  head name
  dir = project(name.tr("^a-z0-9", "-"), fledge)
  run(env, ruby, "-S", "bundle", "_4.1.1_", "install", dir:, limit: 150, tail: 3)
  out, ok = run(env.merge("FLEDGE_RUNTIME_DIR" => RUNTIMES, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1"), ruby, "-S", "bundle", "exec", "fledge", "build", dir:, limit: 150, tail: 14)
  exe = Dir["#{dir}/dist/**/hello.exe"].first
  said = exe ? run(env.slice("SystemRoot", "TEMP", "TMP", "USERPROFILE"), exe, limit: 20).first.strip : "no app"
  RESULTS << [name, ok ? "BUILT" : "FAILED", said, said.downcase.include?("compiled with #{expected.downcase}") ? "the Ruby's MSYS2" : "NOT the Ruby's MSYS2",
    out[/Segmentation fault|MSYS2 could not be found|extconf failed/]].compact.join(" | ")
end
at_exit { puts "\n######## RESULTS #{PLATFORM}", RESULTS }
