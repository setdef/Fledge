# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require_relative "../lib/fledge/license_policy"

# The notices of what is compiled into the extensions of the Rust gems
# that Fledge's app contains (tasks/fledge_app.rb): each crate an
# extension links, Rust's standard library with the crates in it, and
# what the C compiler links in, such as GCC's unwinder. fledge build
# compiles such a gem from its source, whose folder has the notices of
# the gem alone.
#
# The texts are copies of the files each crate's package and Rust's
# toolchain have, from the versions this computer's cargo and rustc
# compile with, so they move with Gemfile.lock and with Rust. A crate
# without a license file, or under a license Outfit doesn't rule "both"
# (Fledge::LicensePolicy), fails the build.
class ExtensionNotices
  class Error < StandardError; end

  # The names of a notice in a crate's package, or of a folder of them, at
  # any depth.
  TEXTS = /\A(?:licen[sc]es?|copying|copyright|notice|unlicense)(?:\W.*)?\z/i

  # What Rust's toolchain gives for its standard library, below its
  # sysroot: the notices of the library and of each crate in it, and the
  # licenses' texts, GCC's among them.
  RUST = "share/doc/rust"
  LIBRARY = "COPYRIGHT-library.html"

  # Something the C compiler links into an extension: its name, its
  # license, where its source is, and the folder of runtime/notices, if
  # any, with its text.
  Linked = Data.define(:name, :license, :source, :notice)

  GCC = Linked.new(name: "GCC's runtime library (libgcc, with its unwinder), linked statically by GCC",
    license: "GPL-3.0-or-later WITH GCC-exception-3.1", source: "https://gcc.gnu.org/", notice: nil)
  LLVM = Linked.new(name: "LLVM's libunwind and compiler-rt builtins, linked statically by Clang",
    license: "Apache-2.0 WITH LLVM-exception", source: "https://github.com/llvm/llvm-project", notice: "llvm")
  MINGW = Linked.new(name: "The MinGW-w64 runtime (CRT startup code), linked into every DLL",
    license: "LicenseRef-MinGW-w64-runtime", source: "https://www.mingw-w64.org/", notice: "mingw-w64")

  # What the C compiler links in, by platform. On glibc Linux and macOS
  # the unwinder is the system's.
  LINKED = {
    "x86_64-linux-musl" => [GCC],
    "aarch64-linux-musl" => [GCC],
    "x64-mingw-ucrt" => [GCC, MINGW],
    "aarch64-mingw-ucrt" => [LLVM, MINGW],
  }.freeze

  # The texts of runtime/notices, which a runtime's notices take too.
  STORED = File.expand_path("../runtime/notices", __dir__)

  # The output of +command+, or an Error with what it printed.
  RUN = lambda do |*command|
    out, err, status = Open3.capture3(*command)
    raise Error, "#{command.join(' ')} failed:\n#{err}" unless status.success?

    out
  end

  # An extension written in Rust: the gem it is in, with its version, and
  # its crate's Cargo.toml.
  Extension = Data.define(:gem, :manifest)

  # A crate that extensions link: its name with its version, its license,
  # the folders of its source, whether each came from a registry, and the
  # gems whose extensions link it.
  Crate = Data.define(:name, :license, :sources, :registry, :gems)

  # The notices of the extensions of those of +gems+, the app's
  # specifications, that are written in Rust, which have a Cargo.toml
  # beside the file that builds the extension, compiled for +platform+.
  # +run+ runs cargo and rustc.
  def initialize(gems:, platform:, run: RUN)
    @extensions = gems.flat_map { |gem| ExtensionNotices.rust_extensions(gem) }
    raise Error, "No gem of the app's has an extension written in Rust" if @extensions.empty?

    @platform = platform.to_s
    @run = run
  end

  # The extensions of +gem+ that are written in Rust.
  def self.rust_extensions(gem)
    manifests = gem.extensions.map { |extension| File.join(gem.full_gem_path, File.dirname(extension), "Cargo.toml") }
    manifests.uniq.select { |manifest| File.file?(manifest) }.map { |manifest| Extension.new(gem: "#{gem.name} #{gem.version}", manifest:) }
  end

  # Writes NOTICES.txt into the folder +to+, and the texts it lists into
  # +to+'s notices folder.
  def write(to)
    entries = crates.map { |crate| crate_entry(crate, to) } << library_entry(to)
    entries.concat(LINKED.fetch(@platform, []).map { |linked| linked_entry(linked, to) })
    File.write(File.join(to, "NOTICES.txt"), "#{header}\n#{entries.join("\n")}")
  end

  private def header
    <<~HEADER
      The notices of Fledge's app

      Fledge is under the MIT License, in LICENSE beside this file. The Ruby
      runtime the app runs on has its notices in notices/NOTICES.txt of the
      app's folder, and each gem has its own in its folder.

      These gems have an extension compiled from Rust, which contains code of
      the projects below: #{@extensions.map(&:gem).uniq.join(', ')}.
      The text of each license is in the folder notices beside this file.
    HEADER
  end

  # The crates the extensions link, each once.
  private def crates
    linked = @extensions.flat_map { |extension| linked_packages(extension).map { |package| [extension.gem, package] } }
    linked.group_by { |_, package| package.values_at("name", "version") }.sort.map do |name, found|
      packages = found.map(&:last)
      Crate.new(name: name.join(" "), license: packages.first["license"].to_s, sources: packages.map { |package| File.dirname(package.fetch("manifest_path")) }.uniq,
        registry: packages.all? { |package| package["source"] }, gems: found.map(&:first).uniq)
    end
  end

  # The packages of the crates +extension+ links, as cargo metadata
  # describes them, without the gem's crate. cargo tree leaves out what
  # only a build script or a procedural macro uses, which no part of the
  # extension is.
  private def linked_packages(extension)
    command = ["--locked", "--manifest-path", extension.manifest]
    tree = @run.call("cargo", "tree", *command, "--edges", "normal,no-proc-macro", "--prefix", "none", "--format", "{p}")
    linked = tree.lines.filter_map { |line| line.match(/\A(\S+) v(\S+)/)&.captures }
    metadata = JSON.parse(@run.call("cargo", "metadata", *command, "--format-version", "1"))
    ours = metadata.fetch("workspace_members")
    metadata.fetch("packages").select { |package| linked.include?(package.values_at("name", "version")) && !ours.include?(package.fetch("id")) }
  end

  private def crate_entry(crate, to)
    ruled_both("The crate #{crate.name}, in #{crate.gems.join(' and ')},", crate.license.gsub("/", " OR "))
    folder = crate.name.tr(" ", "-")
    texts = crate.sources.flat_map do |source|
      found = texts_in(source)
      raise Error, "The crate #{crate.name}, in #{crate.gems.join(' and ')}, has no license file in #{source}" if found.empty?

      copy(found, source, folder, to)
    end
    entry(crate.name, crate.license, "https://crates.io/crates/#{crate.name.tr(' ', '/')}", texts.uniq,
      ["In: #{crate.gems.join(', ')}", *("Changed: a gem has a changed copy of its source" unless crate.registry)])
  end

  # The notices in the crate's folder +source+, relative to it.
  private def texts_in(source)
    Dir.glob("**/*", base: source).select do |path|
      path.split("/").any? { |part| part.match?(TEXTS) } && File.extname(path) != ".rs" && File.file?(File.join(source, path))
    end
  end

  private def library_entry(to)
    source = File.join(@run.call("rustc", "--print", "sysroot").chomp, RUST)
    raise Error, "Rust's toolchain has no #{LIBRARY} in #{source}, which has the notices of its standard library" unless File.file?(File.join(source, LIBRARY))

    version = @run.call("rustc", "--version")[/\Arustc (\S+)/, 1]
    texts = copy([LIBRARY, *Dir.glob("licenses/*", base: source)], source, "rust-#{version}", to)
    entry("Rust's standard library #{version}, and the crates in it", "MIT OR Apache-2.0, and those #{LIBRARY} lists",
      "https://github.com/rust-lang/rust/tree/#{version}/library", texts.first(1),
      ["#{LIBRARY} covers every system Rust compiles for. The crate", "fortanix-sgx-abi, under the MPL-2.0, is for another system than this app's."])
  end

  private def linked_entry(linked, to)
    ruled_both(linked.name, linked.license)
    stored = linked.notice
    return entry(linked.name, linked.license, linked.source, gcc_texts(to)) unless stored

    source = File.join(STORED, stored)
    entry(linked.name, linked.license, linked.source, copy(Dir.children(source).sort, source, stored, to))
  end

  # GCC's texts, which are among the licenses Rust's toolchain has.
  private def gcc_texts(to)
    texts = %w[GCC-exception-3.1 GPL-3.0-or-later].map { |license| Dir.glob("notices/rust-*/licenses/#{license}.txt", base: to).first }
    raise Error, "Rust's toolchain has no text of GCC's license" unless texts.all?

    texts
  end

  # Copies +texts+, of the folder +source+, into the folder +name+ of
  # +to+'s notices, and returns their paths in +to+.
  private def copy(texts, source, name, to)
    texts.sort.map do |text|
      path = File.join("notices", name, text)
      FileUtils.mkdir_p(File.dirname(File.join(to, path)))
      FileUtils.cp(File.join(source, text), File.join(to, path))
      path
    end
  end

  private def entry(name, license, source, texts, notes = [])
    lines = ["License: #{license}", "Source: #{source}", *notes, *texts.map { |text| "License text: #{text}" }]
    "#{name}\n#{lines.map { |line| "  #{line}\n" }.join}"
  end

  private def ruled_both(what, license)
    return if Fledge::LicensePolicy.ruling(license) == :both

    raise Error, "#{what} is under #{license}, which Outfit doesn't rule \"both\""
  end
end
