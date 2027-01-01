# frozen_string_literal: true

# Makes every file Binaries::CATALOG (test/support/binaries.rb) lists,
# with LLVM's own compiler and linker, which make ELF, Mach-O, and PE
# files on any computer: clang compiles a C file that refers to one
# symbol in each library the file is to need, and lld links it against a
# stub of each library, as a gem's extension is linked against the
# system's. The stubs are an empty shared object named for each ELF
# library (and for libc.so.6 one whose symbols carry the glibc versions
# asked for), a text stub (.tbd) for each Mach-O dylib, and an import
# library llvm-dlltool writes for each DLL.
#
#   ruby test/fixtures/binaries/build.rb [LLVM_BIN]
#
# LLVM_BIN, or FLEDGE_LLVM, is the bin folder of the llvm-mingw that
# runtime/sources.yml pins, which has clang, lld, and llvm-dlltool. The
# files are checked in as base64 text, NAME.base64, which
# test/support/binaries.rb decodes (it says why); run this only to add
# one to the catalog.
require "fileutils"
require "open3"
require "tmpdir"
require_relative "../../support/binaries"

# Makes one catalog entry's file.
class FixtureBuilder
  # clang's target for an ELF file for each processor.
  ELF_TARGETS = {
    "x86_64" => "x86_64-linux-gnu", "aarch64" => "aarch64-linux-gnu", "i386" => "i386-linux-gnu", "arm" => "armv7a-linux-gnueabihf"
  }.freeze

  # The symbol-version names each library's versions begin with, as its
  # system's own library defines them.
  VERSIONED = { "libc.so.6" => /\AGLIBC_/, "libstdc++.so.6" => /\A(?:GLIBCXX|CXXABI)_/ }.freeze

  # llvm-dlltool's machine and lld-link's for a PE file for each
  # processor.
  PE_MACHINES = { "x86_64" => %w[i386:x86-64 x64], "aarch64" => %w[arm64 arm64] }.freeze

  def initialize(llvm, work)
    @llvm = llvm
    @work = work
  end

  def build(spec)
    spec = Binaries.normalize(spec)
    dir = File.join(@work, Binaries.name(spec))
    FileUtils.mkdir_p(dir)
    output = File.join(dir, Binaries.name(spec))
    __send__(spec.fetch(:format), spec, dir, output)
    File.write(Binaries.path(spec), [File.binread(output)].pack("m"))
    puts "#{File.basename(Binaries.path(spec))}: #{spec}"
  end

  private def run(*command)
    output, status = Open3.capture2e(*command)
    raise "#{command.join(' ')} failed:\n#{output}" unless status.success?
  end

  private def tool(name)
    File.join(@llvm, name)
  end

  private def symbol(index)
    "fledge_fixture_#{index}"
  end

  # A C file whose one function calls +count+ functions, one from each
  # library, declared as +declaration+ makes them, and each function that
  # +spec+ imports, the weak ones among them. It defines those +spec+
  # exports.
  private def source(dir, count, declaration = "extern void %s(void);", spec = {})
    path = File.join(dir, "fixture.c")
    weak = spec.fetch(:weak, [])
    names = Array.new(count) { |index| symbol(index) } + spec.fetch(:imports, [])
    declarations = names.map { |name| format(declaration, name) } + weak.map { |name| "extern void #{name}(void) __attribute__((weak));" }
    definitions = spec.fetch(:exports, []).map { |name| "void #{name}(void) {}" }
    calls = (names + weak).map { |name| "#{name}();" }.join(" ")
    File.write(path, "#{(declarations + definitions).join("\n")}\nvoid fledge_fixture(void) { #{calls} }\n")
    path
  end

  private def elf(spec, dir, output)
    needed = spec.fetch(:needed)
    versions = spec.fetch(:versions)
    calls = needed.size + versions.size
    object = File.join(dir, "fixture.o")
    target = "--target=#{ELF_TARGETS.fetch(Binaries.cpu(spec))}"
    code = source(dir, calls, "extern void %s(void);", spec)
    run(tool("clang"), target, "-fPIC", "-fno-builtin", "-c", code, "-o", object)
    stubs = needed.each_with_index.map do |library, index|
      own = versions.each_index.select { |offset| VERSIONED[library]&.match?(versions.fetch(offset)) }
      elf_stub(dir, library, [symbol(index), *own.map { |offset| symbol(needed.size + offset) }], own.map { |offset| versions.fetch(offset) }, target)
    end
    soname = spec[:soname] ? ["-soname", spec.fetch(:soname)] : []
    runpath = spec[:runpath] ? ["--enable-new-dtags", "-rpath", spec.fetch(:runpath)] : []
    runpath = ["--disable-new-dtags", "-rpath", spec.fetch(:rpath)] if spec[:rpath]
    kind = spec[:program] ? ["-pie", "--entry", "fledge_fixture", "--dynamic-linker", spec.fetch(:program)] : ["-shared"]
    run(tool("ld.lld"), *kind, "--no-as-needed", "--hash-style=gnu", *soname, *runpath, object, *stubs, "-o", output)
  end

  # A shared object named +library+ that defines +symbols+, the last of
  # them each at one of +versions+, compiled with clang's +target+.
  private def elf_stub(dir, library, symbols, versions, target)
    stub = File.join(dir, "stub-#{library}")
    FileUtils.mkdir_p(stub)
    code = File.join(stub, "stub.c")
    File.write(code, symbols.map { |name| "void #{name}(void) {}\n" }.join)
    object = File.join(stub, "stub.o")
    run(tool("clang"), target, "-fPIC", "-c", code, "-o", object)
    arguments = ["-shared", "-soname", library, object, "-o", File.join(stub, library)]
    unless versions.empty?
      script = File.join(stub, "versions.map")
      versioned = symbols.last(versions.size)
      nodes = versions.zip(versioned).map { |version, name| [version, [name]] }
      nodes.first.last.concat(symbols - versioned)
      File.write(script, nodes.map { |version, names| "#{version} { global: #{names.join('; ')}; };\n" }.join)
      arguments += ["--version-script", script]
    end
    run(tool("ld.lld"), *arguments)
    File.join(stub, library)
  end

  private def macho(spec, dir, output)
    needed = spec.fetch(:needed)
    object = File.join(dir, "fixture.o")
    cpu = Binaries.cpu(spec)
    run(tool("clang"), "--target=#{cpu}-apple-#{spec.fetch(:platform)}#{spec.fetch(:minos)}", "-c", source(dir, needed.size), "-o", object)
    stubs = needed.each_with_index.map { |library, index| tbd(dir, library, index, "#{cpu}-#{spec.fetch(:platform)}") }
    kind = spec[:install_name] ? ["-dylib", "-install_name", spec.fetch(:install_name)] : ["-bundle"]
    kind = ["-execute", "-e", "_fledge_fixture"] if spec[:program]
    rpaths = spec.fetch(:rpaths, []).flat_map { |rpath| ["-rpath", rpath] }
    run(tool("lld"), "-flavor", "darwin", "-arch", cpu, *kind, "-platform_version", spec.fetch(:platform), spec.fetch(:minos),
      spec.fetch(:minos), *rpaths, object, *stubs, "-o", output)
  end

  # A text stub of the dylib whose install name is +library+, exporting
  # the +index+th symbol for +target+ (such as arm64-macos), as Apple's
  # SDKs describe their libraries.
  private def tbd(dir, library, index, target)
    path = File.join(dir, "stub-#{index}.tbd")
    File.write(path, "--- !tapi-tbd\ntbd-version: 4\ntargets: [ #{target} ]\ninstall-name: '#{library}'\n" \
      "exports:\n  - targets: [ #{target} ]\n    symbols: [ _#{symbol(index)} ]\n...\n")
    path
  end

  private def pe(spec, dir, output)
    libraries = spec.fetch(:needed) + spec.fetch(:delayed)
    object = File.join(dir, "fixture.o")
    helper = spec.fetch(:delayed).empty? ? "" : "void *__delayLoadHelper2(void *a, void *b) { return 0; }\n"
    entry = spec.fetch(:program) ? "int fledge_entry(void) { return 0; }\n" : ""
    code = source(dir, libraries.size, "__declspec(dllimport) void %s(void);", spec)
    File.write(code, File.read(code) + helper + entry)
    cpu = Binaries.cpu(spec)
    run(tool("clang"), "--target=#{cpu}-pc-windows-msvc", "-c", code, "-o", object)
    imports = libraries.each_with_index.map do |library, index|
      definition = File.join(dir, "import-#{index}.def")
      File.write(definition, "LIBRARY #{library}\nEXPORTS\n#{symbol(index)}\n")
      run(tool("llvm-dlltool"), "-m", PE_MACHINES.fetch(cpu).first, "-d", definition, "-l", File.join(dir, "import-#{index}.lib"))
      File.join(dir, "import-#{index}.lib")
    end
    kind = spec.fetch(:program) ? ["/subsystem:#{spec.fetch(:program)}", "/entry:fledge_entry"] : ["/dll", "/noentry"]
    run(tool("lld"), "-flavor", "link", *kind, "/machine:#{PE_MACHINES.fetch(cpu).last}", "/nodefaultlib", "/Brepro", *["fledge_fixture", *spec.fetch(:exports, [])].map { |name| "/export:#{name}" }, "/implib:#{File.join(dir, 'fixture.lib')}", object, *imports,
      *spec.fetch(:delayed).map { |library| "/delayload:#{library}" }, "/out:#{output}")
  end
end

llvm = ARGV[0] || ENV.fetch("FLEDGE_LLVM") { abort "usage: ruby test/fixtures/binaries/build.rb LLVM_BIN (or set FLEDGE_LLVM)" }
Dir.mktmpdir("fixtures") do |work|
  builder = FixtureBuilder.new(llvm, work)
  Binaries::CATALOG.each { |spec| builder.build(spec) }
end
