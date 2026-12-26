# frozen_string_literal: true

# The parity probe: an app that reports what Ruby looks like from
# inside it.
#
# An app's Ruby code should run under Fledge exactly as it runs under
# ruby main.rb. tasks/parity.rb builds this app with fledge
# build, runs it, runs the same file with the Ruby the runtime came from
# as ruby main.rb, and compares the two reports.
#
# With no command, it prints one line, "FLEDGE-PARITY " followed by a
# JSON object of facts (and a second line, "FLEDGE-PARITY-SHA256 " and
# the object's SHA-256): the globals an app sees, what is loaded and
# loadable, the constants defined at the top level (RubyInstaller on
# Windows, which gems test for, and those a gemspec's requires define),
# RubyGems' paths, the encodings, whether $stdout writes through or
# buffers, the environment, what require "openssl" adds to it, and what a
# child Ruby sees. Under Bundler (bundle exec, or a built app with a
# Gemfile) it also reports the environment Bundler recorded as the one it
# started from, what a child Ruby sees inside
# Bundler.with_original_env and Bundler.with_unbundled_env, which is how
# a Bundler app starts a person's own tools, and whether Bundler takes
# its bundle as frozen, which decides whether Bundler may write the
# lockfile (Bundler.frozen_bundle?, and the frozen setting it reads
# first). Paths are raw; the
# comparison normalizes them. The arguments it was given are among the
# facts.
#
# A windowed app has no terminal to print to, so started as parity report
# FILE it writes the same line to FILE instead, which the windowed check
# (tasks/parity/windowed.rb) reads.
#
# installed.yml's delivery, which has no Ruby to compare with, asks it one thing at a
# time instead:
#
#   parity child-env NAME   prints ENV[NAME] as a child Ruby started
#                           through RbConfig.ruby sees it, or (unset)
#   parity original-child-env NAME
#   parity unbundled-child-env NAME
#                           the same, for a child Ruby started inside
#                           Bundler.with_original_env or
#                           Bundler.with_unbundled_env, or (no Bundler)
#   parity gem-path         prints Gem.path, one folder per line
#   parity irb              opens IRB with binding.irb, with a local
#                           variable, answer, of 42 in scope
#   parity restart          restarts itself as a Ruby program does, with
#                           exec RbConfig.ruby, $0, and prints what the
#                           restarted probe found different from the
#                           first start, a line each, or "restarted as
#                           itself"
#
# It uses nothing but Ruby's standard library, so it runs under any Ruby
# 4.0.

require "json"
require "rbconfig"

# What stands for the answer of a child that Windows ended with its
# Ctrl-C exit, STATUS_CONTROL_C_EXIT. The windowed check compares nothing
# for such a child (Parity::Reports::LOST_CHILD).
LOST_CHILD = "<lost to STATUS_CONTROL_C_EXIT>"

# Whether +status+ is of a child Windows ended with STATUS_CONTROL_C_EXIT,
# which Ruby reports as SIGINT with that to_i. success? is nil for a
# crash too.
def lost?(status, windows: windows?)
  windows && status.to_i == 80_386
end

# +answer+, or LOST_CHILD when the child that gave it ended as +status+
# says.
def answer_of(status, answer)
  lost?(status) ? LOST_CHILD : answer
end

# What a child Ruby, started as an app would start one, prints for
# +code+.
def child_ruby(code)
  output = IO.popen([RbConfig.ruby, "-e", code], err: File::NULL, &:read)
  answer_of($?, output)
rescue SystemCallError => e
  "#{e.class}: #{e.message}"
end

# What a child Ruby prints for +code+ when Bundler's +method+
# (with_original_env or with_unbundled_env) starts it, or nil without
# Bundler.
def bundler_child_ruby(method, code)
  Bundler.public_send(method) { child_ruby(code) } if defined?(Bundler)
end

# The child's ENV as a Hash, through +start+, a method that runs code in
# a child Ruby, or nil when it ran none, or what went wrong when no child
# could start, as on a phone, where an app starts no programs.
def child_env(start, *)
  output = method(start).call(*, "require 'json'; print JSON.generate(ENV.to_h)")
  output && JSON.parse(output)
rescue JSON::ParserError
  output
end

# The features each gem's own files provide, so a gem named io-console
# is required as io/console and english as English.
def feature_of(spec)
  features = spec.files.filter_map { |file| file.sub(%r{\A(?:lib|ext/[^/]+)/}, "")[/\A(.+)\.(?:rb|so|bundle)\z/, 1] }
  candidates = [spec.name, spec.name.tr("-", "/")]
  candidates.each do |candidate|
    found = features.find { |feature| feature.casecmp?(candidate) }
    return found if found
  end
  candidates.last
end

# Gems whose require does more than load code: debug starts a debugger
# session, and test/unit runs every test case at exit. For these, the
# probe only checks that RubyGems can find the file.
RESOLVE_ONLY = %w[debug test-unit].freeze

# A gem that exits while it loads (prism 2.1 does, when the parser gem it
# translates for is missing) raises SystemExit, which is no StandardError:
# the probe reports it as it reports a LoadError and keeps going. A gem
# loads when its require leaves it active, as RubyGems activates it; a
# require that loads something else of the same name, as a linked
# extension found before the gem, is "loads, but not its gem".
def requireable(spec)
  feature = feature_of(spec)
  if RESOLVE_ONLY.include?(spec.name)
    return (Gem.find_files(feature).empty? && !$LOAD_PATH.resolve_feature_path(feature)) ? "missing" : "found"
  end

  require feature
  Gem.loaded_specs.key?(spec.name) ? "loads" : "loads, but not its gem"
rescue LoadError, StandardError, SystemExit => e
  "#{e.class}: #{e.message.lines.first.to_s.chomp}"
end

# A gem's extension required before its gem is active:
# racc/cparse, which a desktop's RubyGems finds among
# racc's files and activates racc for. Whether the
# require loaded it, and whether racc is then active, or
# the class of what it raised. A phone's Ruby has the
# extension as a file among racc's, as a desktop's does.
def extension_before_its_gem
  [require("racc/cparse"), Gem.loaded_specs.key?("racc")]
rescue LoadError => e
  e.class.name
end

# A gem's extension required by its path in the gem's own folders, as
# a gem's require_relative asks for it: syslog's syslog_ext, from
# syslog's extension folder, once syslog is active; whether that loaded
# it, whether its name then finds it loaded, and its constant; or the
# class of what it raised, since Windows has no syslog.
def extension_by_its_path
  gem "syslog"
  path = File.join(Gem.loaded_specs.fetch("syslog").extension_dir, "syslog_ext")
  [require(path), require("syslog_ext"), defined?(Syslog)]
rescue LoadError => e
  e.class.name
end

# A gem's extension required by the path of its file, extension and all,
# as a gem asks for it with File.join(__dir__, "name.#{DLEXT}"): nkf's,
# from nkf's extension folder, once nkf is active, by DLEXT (".bundle"
# on Apple's systems) and then by ".so", and its name by DLEXT; whether
# each loaded it, and its constant, or the class of what it raised.
def extension_by_its_file
  gem "nkf"
  path = File.join(Gem.loaded_specs.fetch("nkf").extension_dir, "nkf")
  dlext = RbConfig::CONFIG.fetch("DLEXT")
  [require("#{path}.#{dlext}"), require("#{path}.so"), require("nkf.#{dlext}"), defined?(NKF)]
rescue LoadError => e
  e.class.name
end

# The root of the project the probe runs in: Bundler's, when Bundler set
# it up (bundle exec, or a built gem-shaped app), and the probe's own
# folder otherwise.
def project_root
  (defined?(Bundler) && Bundler.respond_to?(:root)) ? Bundler.root.to_s : __dir__
end

# The program this process runs, as the operating system knows it, by
# its real path: the launcher, or bin/ruby. Windows and phones are not
# asked.
def running_program
  return File.realpath("/proc/self/exe") if File.exist?("/proc/self/exe")
  return unless RUBY_PLATFORM.include?("darwin")

  File.realpath(IO.popen({ "LC_ALL" => "en_US.UTF-8" }, ["/bin/ps", "-o", "comm=", "-p", Process.pid.to_s], &:read).strip)
end

# The identifier of the bundle macOS takes this process to be part of
# (NSBundle.mainBundle), which an .app's Info.plist names, or nil. Fiddle
# is a bundled gem that a Gemfile's bundle leaves out, so under Bundler
# it is not asked.
def main_bundle
  return unless RUBY_PLATFORM.include?("darwin") && !defined?(Bundler)

  require "fiddle"
  objc = Fiddle.dlopen("/usr/lib/libobjc.A.dylib")
  Fiddle.dlopen("/System/Library/Frameworks/Foundation.framework/Foundation")
  pointer = Fiddle::TYPE_VOIDP
  find_class = Fiddle::Function.new(objc["objc_getClass"], [pointer], pointer)
  selector = Fiddle::Function.new(objc["sel_registerName"], [pointer], pointer)
  message = Fiddle::Function.new(objc["objc_msgSend"], [pointer, pointer], pointer)
  bundle = message.call(find_class.call("NSBundle"), selector.call("mainBundle"))
  identifier = message.call(bundle, selector.call("bundleIdentifier"))
  identifier.null? ? nil : message.call(identifier, selector.call("UTF8String")).to_s
end

# The gem command the probe runs, and the constant that holds its gem's
# version: rake, which every Ruby carries, or, under a bundle that sets up
# chores, the development gem test/fixtures/my_cool_app locks in its place,
# chores.
GEM_COMMAND, GEM_VERSION = Gem.loaded_specs.key?("chores") ? %w[chores Chores::VERSION] : %w[rake Rake::VERSION]

# What the command prints to say who ran it: the Ruby, and the version of
# its gem that Ruby loaded.
COMMAND_SAYS = "print RbConfig.ruby, 32.chr, #{GEM_VERSION}"

# What the block's command printed, and whether it succeeded, or what
# went wrong when it could not start, as on a phone, or RubyGems found no
# such command.
def says
  output, status = yield
  answer_of(status, [output, status.success?])
rescue SystemCallError, Gem::Exception => e
  "#{e.class}: #{e.message}"
end

# What +command+ prints, and whether it succeeded.
def popen_says(*command)
  says { [IO.popen(command, err: File::NULL, &:read), $?] }
end

# What system prints for +command+, and what it returned: nil when the
# command could not start.
def system_says(*command)
  reader, writer = IO.pipe
  ran = system(*command, out: writer, err: File::NULL)
  writer.close
  answer_of($?, [reader.read, ran])
ensure
  [reader, writer].each { |io| io&.close unless io&.closed? }
end

# A gem's command run as programs run one: by its name, which PATH
# finds, through system, backquotes, Open3, and a child Ruby;
# through ruby -S, which searches PATH itself; and by the file
# Gem.bin_path names. Each says which Ruby ran it and which version of
# the command's gem that Ruby loaded. And ruby by its name, which a gem's command
# runs when no ruby is beside it. Under
# bundle exec PATH finds the bundle's commands, and the Ruby they run is
# the program's own.
def gem_commands
  require "open3"
  {
    "system" => system_says(GEM_COMMAND, "--execute", COMMAND_SAYS),
    "backquotes" => says { [`#{GEM_COMMAND} --execute "#{COMMAND_SAYS}" 2>#{File::NULL}`, $?] },
    "Open3" => says { Open3.capture2(GEM_COMMAND, "--execute", COMMAND_SAYS, err: File::NULL) },
    "a child Ruby" => child_ruby("print IO.popen([#{GEM_COMMAND.inspect}, '--execute', #{COMMAND_SAYS.inspect}], err: File::NULL, &:read)"),
    "ruby -S" => popen_says(RbConfig.ruby, "-S", GEM_COMMAND, "--execute", COMMAND_SAYS),
    "Gem.bin_path" => says { [IO.popen([RbConfig.ruby, Gem.bin_path(GEM_COMMAND, GEM_COMMAND), "--execute", COMMAND_SAYS], err: File::NULL, &:read), $?] },
    "ruby" => popen_says("ruby", "-e", "print RbConfig.ruby"),
  }
end

# Collects what Ruby warns, in place of $stderr.
class Warnings
  attr_reader :text

  def initialize
    @text = +""
  end

  def write(*strings)
    strings.each { |string| @text << string.to_s }
  end
end

# Whether $stdout has written what it was given, rather than buffered
# it: Ruby warns when IO#syswrite would pass bytes still in the buffer.
# It writes a newline to learn it.
def stdout_writes_through
  verbose = $VERBOSE
  stderr = $stderr
  $VERBOSE = false
  $stderr = Warnings.new
  $stdout.write("\n")
  $stdout.syswrite("")
  !$stderr.text.include?("syswrite for buffered IO")
ensure
  $VERBOSE = verbose
  $stderr = stderr
end

# The title the probe gives its process with $0=: 150 characters, longer
# than the arguments an Android app's process started with, so that it
# fits only where Ruby writes on into the environment's strings, as on
# Linux.
TITLE = "fledge-parity-title-#{'x' * 130}".freeze

# Whether, once $0 = TITLE, the system names the process by it: the first
# word of its command line, as ps reads it, is TITLE. That is
# /proc/self/cmdline where there is one, and on Darwin, macOS and iOS
# alike, what sysctl's KERN_PROCARGS2 reads (the argument count, the
# executable's path, then the arguments), through fiddle, which a
# Gemfile's bundle may leave out, and then it is not asked. Windows
# keeps no title, and is not asked.
def titled?
  $0 = TITLE
  return File.binread("/proc/self/cmdline").split("\0").first == TITLE if File.exist?("/proc/self/cmdline")
  return unless RUBY_PLATFORM.include?("darwin")
  # A bundle that leaves fiddle out would have Ruby warn as it refuses it.
  return if defined?(Bundler) && !Gem.loaded_specs.key?("fiddle")

  begin
    require "fiddle"
  rescue LoadError
    return
  end
  pointer = Fiddle::TYPE_VOIDP
  sysctl = Fiddle::Function.new(Fiddle.dlopen(nil)["sysctl"], [pointer, Fiddle::TYPE_UINT, pointer, pointer, pointer, Fiddle::TYPE_SIZE_T],
    Fiddle::TYPE_INT)
  buffer = "\0" * 65_536
  size = [buffer.bytesize].pack("J")
  return "sysctl: #{Fiddle.last_error}" unless sysctl.call([1, 49, Process.pid].pack("i*"), 3, buffer, size, nil, 0).zero?

  buffer.byteslice(4, size.unpack1("J") - 4).split("\0").reject(&:empty?)[1] == TITLE
end

# Whether Thread.main, on which the probe runs, is the thread the system
# started the process on, as under ruby main.rb (thread_pthread.c,
# Init_native_thread): on Linux and Android, whether its id is the
# process's, as the kernel numbers a process's first thread; on Darwin,
# macOS and iOS alike, whether pthread_main_np is 1, through fiddle,
# which a Gemfile's bundle may leave out, and then it is not asked.
# Windows is not asked.
def main_thread?
  return Thread.main.native_thread_id == Process.pid if RUBY_PLATFORM.include?("linux")
  return unless RUBY_PLATFORM.include?("darwin")
  return if defined?(Bundler) && !Gem.loaded_specs.key?("fiddle")

  begin
    require "fiddle"
  rescue LoadError
    return
  end
  Fiddle::Function.new(Fiddle::Handle::DEFAULT["pthread_main_np"], [], Fiddle::TYPE_INT).call == 1
end

# Whether this is Windows, where Fiddle asks Windows itself what Ruby
# does not say: the process's program, its ANSI code page, and its
# AppUserModelID, and how a DLL loads by a narrow path.
def windows?
  RUBY_PLATFORM.match?(/mingw|mswin/)
end

# A function of kernel32.dll, through Fiddle.
def kernel32(name, arguments, result)
  Fiddle::Function.new(Fiddle.dlopen("kernel32.dll")[name], arguments, result)
end

# The process's ANSI code page (GetACP), which its program's manifest
# decides.
def code_page
  require "fiddle"
  kernel32("GetACP", [], Fiddle::TYPE_INT).call
end

# Whether the DLL at +path+ loads as the ffi gem loads a gem's DLL, with
# LoadLibraryExA, which reads the path in the ANSI code page
# (ext/ffi_c/DynamicLibrary.c, lines 215 to 225, at ffi 1.17.4):
# "loaded", or "no DLL".
def narrow_load(path)
  require "fiddle"
  pointer = Fiddle::TYPE_VOIDP
  # LOAD_WITH_ALTERED_SEARCH_PATH, as ffi passes for a full path.
  kernel32("LoadLibraryExA", [pointer, pointer, Fiddle::TYPE_INT], pointer).call(path, nil, 8).null? ? "no DLL" : "loaded"
end

# code_page and narrow_load as code for a child Ruby, which prints what
# they return.
CHILD_CODE_PAGE = 'require "fiddle"; print Fiddle::Function.new(Fiddle.dlopen("kernel32.dll")["GetACP"], [], Fiddle::TYPE_INT).call'

# The child finds the DLL in +folder+, whose name is ASCII, by itself:
# Ruby reads -e code in the console's code page, so a name outside ASCII
# written into the code would not survive under code page 437.
def child_narrow_load(folder)
  child_ruby(<<~RUBY)
    require "fiddle"
    load = Fiddle::Function.new(Fiddle.dlopen("kernel32.dll")["LoadLibraryExA"],
      [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], Fiddle::TYPE_VOIDP)
    print load.call(Dir.glob(File.join(#{folder.inspect}, "*", "*.dll")).fetch(0), nil, 8).null? ? "no DLL" : "loaded"
  RUBY
end

# A DLL of Ruby's: the first beside ruby.exe, whatever the Ruby keeps
# there (libffi-8.dll, or on ARM64 libc++.dll, in Outfit's).
def rubys_dll
  Dir.glob(File.join(RbConfig::CONFIG["bindir"], "*.dll")).min or raise "no DLL beside ruby.exe"
end

# The UTF-16 string of +length+ characters at +pointer+, as UTF-8.
def wide_string(pointer, length)
  pointer.to_s(length * 2).force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8)
end

# The AppUserModelID Windows groups the process's windows under, which
# the launcher sets from the app's identifier, or nil.
def app_user_model_id
  pointer = Fiddle::TYPE_VOIDP
  out = Fiddle::Pointer.malloc(Fiddle::SIZEOF_VOIDP)
  get = Fiddle::Function.new(Fiddle.dlopen("shell32.dll")["GetCurrentProcessExplicitAppUserModelID"], [pointer], Fiddle::TYPE_INT)
  return unless get.call(out).zero?

  wide_string(out.ptr, kernel32("lstrlenW", [pointer], Fiddle::TYPE_INT).call(out.ptr))
end

# Whether +answer+, a child's, is +own+, its parent's, or LOST_CHILD for
# a child that answered nothing.
def same_in_child(answer, own)
  (answer == LOST_CHILD) ? answer : answer == own
end

# What Windows says of this process, or nil off Windows and under
# Bundler, which leaves Fiddle out, as main_bundle says: the program it
# runs, its ANSI code page, its AppUserModelID, and whether a DLL of
# Ruby's, under the app's folder, loads through a narrow path.
def windows_process
  return unless windows? && !defined?(Bundler)

  require "fiddle"
  path = Fiddle::Pointer.malloc(65_536)
  length = kernel32("GetModuleFileNameW", [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], Fiddle::TYPE_INT).call(nil, path, 32_768)
  {
    "program" => wide_string(path, length),
    "code page" => code_page,
    "AppUserModelID" => app_user_model_id,
    "narrow DLL load" => narrow_load(rubys_dll),
  }
end

# What a child Ruby started through RbConfig.ruby finds of its own
# process, beside what this one finds, on Windows outside Bundler, or
# nil: the ANSI code page, which a child takes from its own program's
# manifest, and whether a DLL under a folder named outside
# ASCII loads through a narrow path.
def windows_child
  return unless windows? && !defined?(Bundler)

  require "fileutils"
  require "tmpdir"
  Dir.mktmpdir do |dir|
    dll = File.join(dir, "Ünïcödé 日本", File.basename(rubys_dll))
    FileUtils.mkdir_p(File.dirname(dll))
    FileUtils.cp(rubys_dll, dll)
    {
      "code page" => code_page,
      "child's code page is its parent's" => same_in_child(child_ruby(CHILD_CODE_PAGE), code_page.to_s),
      "narrow DLL load" => narrow_load(dll),
      "child's narrow DLL load is its parent's" => same_in_child(child_narrow_load(dir), narrow_load(dll)),
    }
  end
end

# +value+ with every string as valid UTF-8, for JSON: a path read in a C
# locale is US-ASCII with bytes outside it, which is itself what a
# restart compares, in "encoding".
def utf8(value)
  case value
  when Hash then value.to_h { |key, item| [utf8(key), utf8(item)] }
  when Array then value.map { |item| utf8(item) }
  when String then value.dup.force_encoding(Encoding::UTF_8).scrub
  else value
  end
end

# What a restart keeps: the process, the program it runs, where the app
# and Ruby are, the locale, the gems, and the environment, and on
# Windows what Windows says of the process. Windows has no exec that
# keeps the process: Ruby's own starts the program, waits for it, and
# exits with its status (win32/win32.c, child_result), so there a
# restart is a new process, under ruby.exe as in an app, and its PID is
# not asked.
def restart_facts
  utf8(
    "pid" => windows? ? nil : Process.pid,
    "program" => running_program,
    "main bundle" => main_bundle,
    "Windows" => windows_process,
    "$0" => $0,
    "__FILE__" => __FILE__,
    "__dir__" => __dir__,
    "encoding" => [Encoding.default_external.name, __FILE__.encoding.name],
    "RbConfig.ruby" => RbConfig.ruby,
    "Gem.path" => Gem.path,
    "Gem.loaded_specs" => Gem.loaded_specs.keys.sort,
    "Bundler.original_env" => defined?(Bundler) ? Bundler.original_env : nil,
    "ENV" => ENV.to_h,
  )
end

# The facts +before+ a restart as the restarted Ruby must find them. Each
# Ruby that loads jdx/ruby's rbconfig.rb puts its prefix's lib/pkgconfig
# before ENV["PKG_CONFIG_PATH"] (its rbconfig_portability_patch), so
# under ruby main.rb on that Ruby a restart finds the folder once more,
# and so does an app's: one more of exactly that folder, with the rest of
# the value as it was. The patch also sets RbConfig's PKG_CONFIG_PATH,
# which no other Ruby has, so only a Ruby that carries it expects this.
def restarted_facts(before)
  folder = File.join(File.expand_path("..", File.dirname(RbConfig.ruby)), "lib", "pkgconfig")
  return before unless RbConfig::CONFIG.fetch("PKG_CONFIG_PATH", "").split(File::PATH_SEPARATOR).first == folder

  reloaded = -> (env) { env&.merge("PKG_CONFIG_PATH" => [folder, *env["PKG_CONFIG_PATH"]].reject(&:empty?).join(File::PATH_SEPARATOR)) }
  before.merge(utf8("ENV" => reloaded.(before["ENV"]), "Bundler.original_env" => reloaded.(before["Bundler.original_env"])))
end

def facts
  {
    "paths" => { "app" => __dir__, "project" => project_root, "prefix" => RbConfig::TOPDIR, "home" => Dir.home, "user_dir" => Gem.user_dir },
    "$0" => $0,
    "__FILE__" => __FILE__,
    "__dir__" => __dir__,
    "$PROGRAM_NAME" => $PROGRAM_NAME,
    "ARGV" => ARGV,
    "$LOAD_PATH" => $LOAD_PATH.map(&:to_s),
    "$LOADED_FEATURES" => $LOADED_FEATURES.sort,
    "Object.constants" => Object.constants.map(&:to_s).sort,
    "RbConfig.ruby" => RbConfig.ruby,
    "RbConfig.ruby is a program" => File.file?(RbConfig.ruby) && File.executable?(RbConfig.ruby),
    "RbConfig.ruby runs" => child_ruby("print 6 * 7"),
    # What require "mkmf" looks for before it aborts (lib/mkmf.rb).
    "Ruby's headers" => File.exist?(File.join(RbConfig::CONFIG["rubyhdrdir"], "ruby", "ruby.h")),
    "Gem.ruby" => Gem.ruby,
    "Gem.path" => Gem.path,
    "Gem.dir" => Gem.dir,
    "gems" => Gem::Specification.map { |spec| "#{spec.name} #{spec.version}#{' (default)' if spec.default_gem?}" }.sort,
    "Encoding.default_external" => Encoding.default_external.name,
    "Encoding.default_internal" => Encoding.default_internal&.name,
    "Encoding.find('locale')" => Encoding.find("locale").name,
    "Encoding.find('filesystem')" => Encoding.find("filesystem").name,
    "$stdout.sync" => $stdout.sync,
    "$stderr.sync" => $stderr.sync,
    "$stdin.sync" => $stdin.sync,
    "$stdout.external_encoding" => $stdout.external_encoding&.name,
    "$VERBOSE" => $VERBOSE,
    "$DEBUG" => $DEBUG,
    "ENV" => ENV.to_h,
    "child ENV" => child_env(:child_ruby),
    "Bundler.original_env" => defined?(Bundler) ? Bundler.original_env : nil,
    "Bundler.unbundled_env" => defined?(Bundler) ? Bundler.unbundled_env : nil,
    "original child ENV" => child_env(:bundler_child_ruby, :with_original_env),
    "unbundled child ENV" => child_env(:bundler_child_ruby, :with_unbundled_env),
    "Bundler.frozen_bundle?" => defined?(Bundler) ? Bundler.frozen_bundle? : nil,
    "Bundler.settings[:frozen]" => defined?(Bundler) ? Bundler.settings[:frozen] : nil,
    "RUBY_PLATFORM" => RUBY_PLATFORM,
    "RUBY_DESCRIPTION" => RUBY_DESCRIPTION,
    "RubyVM::YJIT.enabled?" => defined?(RubyVM::YJIT) ? RubyVM::YJIT.enabled? : nil,
    "RubyVM::ZJIT.enabled?" => defined?(RubyVM::ZJIT) ? RubyVM::ZJIT.enabled? : nil,
    "RbConfig::CONFIG's JITs" => RbConfig::CONFIG.slice("YJIT_SUPPORT", "ZJIT_SUPPORT"),
    # Last but these two, since each may require fiddle.
    "Thread.main is the main thread" => main_thread?,
    # Last but requireable, since it requires fiddle.
    "Windows" => windows_child,
  }
end

# The report: the facts, then what requiring changes, as one line,
# "FLEDGE-PARITY " followed by JSON, and a line of its digest.
def parity_line
  report = facts
  # After the facts, since requiring changes $LOADED_FEATURES, and before
  # requireable, which activates every gem.
  report["require racc/cparse before racc is active"] = extension_before_its_gem
  report["require syslog's extension by its path"] = extension_by_its_path
  report["require nkf's extension by the path of its file"] = extension_by_its_file
  # After the facts, since requiring changes $LOADED_FEATURES and ENV:
  # what require "openssl" adds to ENV, as openssl.rb names the CA
  # certificates OpenSSL is to read.
  before = ENV.to_h
  require "openssl"
  report["ENV from require 'openssl'"] = ENV.to_h.reject { |name, value| before[name] == value }
  report["$stdout writes through"] = stdout_writes_through
  # After the facts, since requiring open3 changes $LOADED_FEATURES, and
  # before requireable, which activates every gem.
  report["gem commands"] = gem_commands
  # Last, since requiring changes $LOADED_FEATURES.
  report["requireable"] = Gem::Specification.to_h { |spec| [spec.name, requireable(spec)] }.sort.to_h
  # Last of all, since it changes $0.
  report["$0= titles the process"] = titled?
  # In a C locale, ARGV and paths outside ASCII are US-ASCII strings with
  # bytes outside it, which JSON refuses; the encodings are among the
  # facts.
  json = JSON.generate(utf8(report))
  # A phone's log can lose an entry from the middle of this line and
  # leave text that is still JSON, so the line after it holds its
  # SHA-256, for the phone's check to know the report whole.
  require "digest/sha2"
  "FLEDGE-PARITY #{json}\nFLEDGE-PARITY-SHA256 #{Digest::SHA256.hexdigest(json)}"
end

case ARGV.first
when "child-env"
  puts child_ruby("print ENV.fetch(#{ARGV.fetch(1).inspect}, '(unset)')")
when "child-gemfile"
  # The Gemfile the bundler/setup in RUBYOPT sets a child Ruby up with,
  # or nothing when that fails.
  puts child_ruby("print defined?(Bundler) ? Bundler.default_gemfile : '(no Bundler)'")
when "original-child-env", "unbundled-child-env"
  method = (ARGV.first == "original-child-env") ? :with_original_env : :with_unbundled_env
  puts bundler_child_ruby(method, "print ENV.fetch(#{ARGV.fetch(1).inspect}, '(unset)')") || "(no Bundler)"
when "gem-path"
  puts Gem.path
when "irb"
  answer = 6 * 7
  binding.irb # rubocop:disable Lint/Debugger
when "restart"
  exec(RbConfig.ruby, $0, "restarted", JSON.generate(restart_facts))
when "restarted"
  before = restarted_facts(JSON.parse(ARGV.fetch(1)))
  after = JSON.parse(JSON.generate(restart_facts))
  changed = before.keys.reject { |key| before[key] == after[key] }
  puts(changed.empty? ? "restarted as itself" : changed.map { |key| "#{key}: #{before[key].inspect} became #{after[key].inspect}" })
when "report"
  # A windowed app has no terminal to print to: the report goes to the
  # file named, written whole and then moved into place, so whoever
  # waits for it never reads half of one.
  path = ARGV.fetch(1)
  File.write("#{path}.partial", "#{parity_line}\n")
  File.rename("#{path}.partial", path)
else
  puts parity_line
end
