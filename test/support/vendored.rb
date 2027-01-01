# frozen_string_literal: true

require "fledge/vendored_gems"
require_relative "binaries"

# The files fledge vendor and fledge ios vendor write, made with no
# compiler: each gem's extension is a Mach-O file of the tests'.
module Vendored
  # The Fledge::VendoredGems of the project at +root+ for +platform+, on the
  # fake runtimes in +runtimes+.
  def self.store(root, platform, runtimes, ruby: "4.1.0")
    archive = Digest::SHA256.file(File.join(runtimes, FakeRuntime::OUTFIT)).hexdigest
    Fledge::VendoredGems.new(source: Fledge::VendoredGems::Folder.new(root, platform), platform:, ruby: Fledge::VendoredGems::Origin::Ruby.new(version: ruby, archive:))
  end

  # The gem and package of the FakeGem::Built +built+, as a lockfile locks
  # it, in a hash.
  def self.package(built)
    gem = Fledge::LockedGem.new(name: built.name, version: built.version, platform: built.platform, remote: "https://rubygems.org/", sha256: built.sha256, credentials: nil)
    { gem => Fledge::GemPackage.new(built.path) }
  end

  # Keeps an extension NAME/NAME.bundle, with the bytes +content+, of each of
  # +gems+ for a Mac app, which needs the macOS +macos+, when it says one.
  def self.keep_for_mac(root, runtimes, gems, **)
    keep_packages_for_mac(root, runtimes, gems.reduce({}) { |all, built| all.merge(package(built)) }, **)
  end

  # Keeps one of each of +packages+, by gem.
  def self.keep_packages_for_mac(root, runtimes, packages, content:, args: [], macos: nil, **)
    mac = Fledge::Platform.find("arm64-darwin").needing_macos(macos)
    store = store(root, mac, runtimes, **)
    store.records(packages, build_args: packages.keys.to_h { |gem| [gem.name, args] })
    packages.each do |gem, package|
      next unless package.extensions?

      built = [Fledge::Entry.file("lib/#{gem.name}/#{gem.name}.bundle", content, mode: 0o755)]
      extensions = [
        Fledge::Entry.file("gem.build_complete", ""),
        Fledge::Entry.directory(gem.name),
        Fledge::Entry.file("#{gem.name}/#{gem.name}.bundle", content, mode: 0o755),
]
      compiled = Fledge::NativeBuild.compiled(gem, package, built:, extensions:, extension_dir: "extensions/arm64-darwin-25/4.1.0+5/#{package.spec.full_name}",
        build_args: [], platform: mac, floor: nil)
      Fledge::VendoredGems::Desktop.new(store, mac).keep(gem, compiled, into: Fledge::VendoredGems::Folder.new(root, mac), hidden: Fledge::HiddenFolders.new([root]))
    end
    store
  end

  # The GemBuild for each iOS slice of the gem called +name+, whose
  # libraries' files are in +folder+: an extension, a library for ffi, and
  # for each of +foreign+, a file name and its bytes, a library from outside
  # the gem.
  def self.phone_builds(name, folder, foreign: {})
    %w[ios-arm64 ios-arm64-simulator].to_h do |slice|
      path = -> (file, bytes) { File.join(folder, slice, name, file).tap { |at| [FileUtils.mkdir_p(File.dirname(at)), File.binwrite(at, bytes)] } }
      installed = "lib/ruby/gems/4.1.0+5/gems/#{name}-1.0.0"
      extension = Fledge::MobileExtensions::Library.new(gem: name, feature: "#{name}/#{name}", path: path["#{name}.bundle", "#{name} for #{slice}"], flags: [],
        links: ["#{installed}/lib/#{name}/#{name}.bundle"])
      ffi = Fledge::MobileExtensions::FfiLibrary.new(gem: name, file: "ext/lib#{name}.dylib", path: path["lib#{name}.dylib", "ffi for #{slice}"],
        links: ["#{installed}/ext/lib#{name}.dylib"])
      others = foreign.map { |file, bytes| Fledge::MobileExtensions::ForeignLibrary.new(gem: name, file:, path: path[file, bytes], links: []) }
      [slice, Fledge::MobileExtensions::GemBuild.new(libraries: [extension], ffi_libraries: [ffi], foreign_libraries: others, left: [Fledge::Entry.file("#{installed}/data/table", "same")])]
    end
  end
end
