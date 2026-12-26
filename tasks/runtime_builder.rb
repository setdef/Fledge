# frozen_string_literal: true

require "bundler"
require "digest"
require "fileutils"
require "json"
require "open3"
require "yaml"
require_relative "decompressor"
require_relative "download_cache"
require_relative "license_audit"
require_relative "../lib/fledge/download"
require_relative "../lib/fledge/platform"
require_relative "../lib/fledge/runtime_join"
require_relative "../lib/fledge/runtimes"
require_relative "../lib/fledge/version"

# Builds a runtime (ADR 112).
#
# On macOS and Linux, a runtime is the launcher in runtime/launcher/,
# beside Ruby's own program (bin/ruby, Ruby's main.c with Fledge's code),
# that Ruby's standard library, default gems, and bundled gems, its CA
# bundle, and the license notices of everything it carries. The runtime
# takes a ruby Outfit built (Outfit): the launcher loads that ruby's
# shared libruby when it starts, and bin/ruby links it. Each builds on
# its own platform's runner. On Windows, a runtime is the launcher,
# compiled with llvm-mingw, beside Ruby in ruby\, with the notices: a
# ruby Outfit built, which any computer llvm-mingw runs on can make a
# runtime of.
#
# Before it archives a runtime, the builder audits it (LicenseAudit,
# against runtime/licenses.yml) and refuses to archive one that breaks
# Outfit's licensing rulings. The audit's findings become the
# runtime's notices/NOTICES.txt and notices/sbom.spdx.json, and, beside
# the archive, the release assets that go with it: the SBOM, the
# NOTICES, and the source of the runtime's LGPL libraries.
#
# Every input comes from runtime/sources.yml and is checked against its
# SHA-256. The steps that differ by operating system and by where the
# Ruby comes from (unpacking Ruby, compiling, stripping, signing) live in
# a recipe each: OutfitLinux and OutfitDarwin, which share Outfit and
# Unix, and each what its system's other recipe uses (LinuxRuntime,
# DarwinPrograms); and Windows. The layout is the one the Unix and Windows launcher spikes
# settled.
#
# What a runtime whose build compiles its Ruby leaves out follows one
# rule: an app's Ruby code must run as it does under a standard Ruby 4.1,
# so a runtime keeps everything such a Ruby installs that running Ruby code can
# reach (every default and bundled gem, its executables, the gem cache,
# the C extensions, RbConfig.ruby) and prunes only what no running Ruby
# code reads: documentation, man pages, the headers of gems' extensions,
# static and import libraries, and debug information. Ruby's own headers
# stay, since require "mkmf" reads them. Size matters less than that
# rule. A ruby Outfit built keeps every file its release has.
#
# Every platform also has an opt-in runtime (ADR 111), which
# Fledge::Runtimes finds under a name of its own, and which a builder made
# with +opt_in+ builds and audits whole, in a work folder of its own.
#
# Run it as rake runtime (or rake "runtime[x64-mingw-ucrt]", and
# rake "runtime[x64-mingw-ucrt,optin]" for its opt-in runtime), or
# as ruby tasks/runtime_builder.rb [PLATFORM [optin]] in a container
# that has a C toolchain and any Ruby. ruby tasks/runtime_builder.rb name PLATFORM
# FOLDER renames PLATFORM's runtimes in FOLDER for this version
# (#name_assets, RuntimeBuilder.released), ruby tasks/runtime_builder.rb
# outfit FOLDER puts into FOLDER the archives of Outfit's that the kits
# there are joined with (.keep_outfits), and ruby
# tasks/runtime_builder.rb appimage-runtime
# PLATFORM FILE builds AppImage's runtime into FILE, in Alpine (AppImageRuntime),
# for .github/scripts/linux-runtime.sh to give PLATFORM's glibc Linux runtime,
# and ruby tasks/runtime_builder.rb appimage-runtime-check PLATFORM FILE exits 0
# when FILE is built from what it would be built from now, and 1 when it
# must be built, either way saying why, so that the script starts Alpine
# only for a build. ruby tasks/runtime_builder.rb runtime-check WORK PLATFORM
# [optin] does the same for the runtime in the folder WORK that the script
# builds in Alpine (#reuse_in_image?).
# Alpine is not a platform of Fledge's, so PLATFORM is named, not read from the computer.
# ruby tasks/runtime_builder.rb glibc-image PLATFORM [optin] prints the image
# that script builds the glibc Linux runtime in (#glibc_image).
class RuntimeBuilder
  ROOT = File.expand_path("..", __dir__)

  # Compiler warnings the launcher must build without. Ruby's headers are
  # included with -isystem, so these apply to Fledge's code only.
  WARNINGS = %w[
    -Wall
    -Wextra
    -Werror
    -Wpedantic
    -Wshadow
    -Wstrict-prototypes
    -Wmissing-prototypes
    -Wformat=2
    -Wconversion
    -Wsign-conversion
  ].freeze

  attr_reader :platform, :host, :sources, :downloads

  # A builder of +platform+'s runtime, or with +opt_in+ of its opt-in
  # runtime.
  def initialize(platform: Fledge::Platform.local, host: Fledge::Platform.local, work: File.join(ROOT, "tmp", "runtime"),
    downloads: DownloadCache.folder, sources: File.join(ROOT, "runtime", "sources.yml"), opt_in: false
  )
    @platform = platform
    @opt_in = opt_in
    @host = host
    @work = work
    @downloads = downloads
    @sources_file = sources
    @sources = YAML.safe_load_file(sources)
  end

  # Whether +word+, the word after a platform's name in the task's
  # arguments, asks for the platform's opt-in runtime: +optin+ does,
  # and no word asks for its default runtime. Raises Fledge::UsageError
  # for any other word.
  def self.opt_in?(word)
    return false if word.nil?
    return true if word == "optin"

    raise Fledge::UsageError, "#{word} is not a kind of runtime: write optin for the platform's opt-in runtime, or nothing for its default runtime"
  end

  # A builder of each runtime a release publishes for the platform named
  # +name+: its default runtime and its opt-in runtime, which travel in
  # the same artifact of a CI run, since one file pins the inputs of both.
  def self.released(name)
    platform = platform(name)
    [new(platform:), new(platform:, opt_in: true)]
  end

  # Whether this builder builds its platform's opt-in runtime.
  def opt_in?
    @opt_in
  end

  # The pin of runtime/sources.yml's outfit for the ruby of Outfit's
  # (ADR 110) this runtime takes: its platform's default ruby, or for an
  # opt-in runtime its opt-in ruby (ADR 111).
  def outfit_pin
    sources.dig("outfit", "platforms", platform.name, @opt_in ? "optin" : "default") or
      raise "runtime/sources.yml's outfit pin has no #{@opt_in ? 'optin' : 'default'} ruby for #{platform}"
  end

  # The oldest Linux that apps on this runtime run on
  # (Fledge::LinuxFloor), for a Linux platform's runtime.
  def linux_floor
    platform.linux_floor(opt_in: @opt_in)
  end

  # The image a glibc Linux runtime builds in: the manylinux image, in
  # runtime/sources.yml, of its floor's glibc for its processor, so that
  # what the build compiles needs no newer glibc than the floor, and
  # contains that glibc's start code.
  def glibc_image
    sources.dig("manylinux", "images", linux_floor.glibc, platform.name) or
      raise "runtime/sources.yml's manylinux pin has no image of glibc #{linux_floor.glibc} for #{platform}"
  end

  # The names of the platforms whose computers can build this runtime
  # (Recipe#hosts).
  def hosts
    recipe_class.new(builder: self, build_dir:).hosts
  end

  # Builds the runtime, audits it, and returns the path of its archive,
  # with the release assets that go with it beside it (#assets). A
  # runtime already in the work folder, built from the very inputs this
  # one would be (#key), is returned as it is, and any other is built
  # again, and the output says which and why. Raises LicenseAudit::Failure,
  # and archives nothing, when the runtime breaks Outfit's licensing rulings.
  def call
    recipe = recipe_class.new(builder: self, build_dir:)
    hosts = recipe.hosts
    raise "#{platform} runtimes build on #{hosts.join(', ')} only; this is #{host}" unless hosts.include?(host.name)

    key = self.key
    reason = rebuild_reason(key)
    say(reason)
    if reason.nil?
      keep_outfit
      return archive_path
    end

    ReaderGems::LoadPath.new(downloads: DownloadCache.new(@downloads)).add
    FileUtils.rm_rf(build_dir)
    FileUtils.rm_f([key_path, *assets.values.map { |name| File.join(@work, name) }])
    FileUtils.mkdir_p(stage)
    recipe.build(stage)
    recipe.verify_hardening(stage)
    RubyDescription.write(stage)
    source_bundle.copy_into(stage)
    path = archive(license(stage).loads)
    publish(stage)
    keep_outfit
    File.write(key_path, key.to_json)
    path
  end

  # Puts into +folder+ the archive of Outfit's that each kit there was
  # tested with, as the kit says it, under the name Outfit publishes it,
  # so that the folder holds both parts of each runtime, as
  # FLEDGE_RUNTIME_DIR takes them. It asks the kits and no pin, so that a
  # folder of another commit's kits gets the archives those take.
  def self.keep_outfits(folder, downloads: DownloadCache.folder)
    Dir.glob("fledge-kit-*#{Fledge::Runtimes::EXTENSION}", base: folder).sort.each do |name|
      kit = Fledge::RuntimeJoin::Kit.read(File.join(folder, name))
      keep(DownloadCache.new(downloads).fetch(kit.url, kit.sha256), kit.sha256, folder)
    end
  end

  # Copies the archive at +path+, whose SHA-256 is +sha256+, into +folder+,
  # unless it is there.
  def self.keep(path, sha256, folder)
    kept = File.join(folder, File.basename(path))
    FileUtils.cp(path, kept) unless File.file?(kept) && Digest::SHA256.file(kept).hexdigest == sha256
  end

  # Puts the archive of Outfit's that this runtime's kit is joined with
  # beside the runtime, in the work folder.
  private def keep_outfit
    self.class.keep(fetch_pin(outfit_pin), outfit_pin.fetch("sha256"), @work)
  end

  # What this runtime is built from (Key).
  def key
    keyed(toolchain)
  end

  # The gems a build reads compiled files with decide what the audit finds
  # each file needs, which the SBOM in the runtime records, so a runtime
  # is keyed on the version and SHA-256 of each. The rest of Gemfile.lock
  # changes no byte of a runtime.
  private def keyed(toolchain)
    Key.new(root: ROOT, describing:, toolchain:, values: { "reader gems" => ReaderGems.locked.map(&:to_h) })
  end

  # What a key names the build by: the runtime, and the platform of the
  # computer that builds it.
  private def describing = "#{@opt_in ? "#{platform.name}'s opt-in runtime" : platform.name} on #{host.name}"

  # The versions of the compilers this runtime's build runs (Key.toolchain).
  def toolchain
    cc = ENV.fetch("CC", platform.name.end_with?("-darwin") ? "clang" : "cc")
    Key.toolchain(Key.probes(platform, cc:))
  end

  # Why the runtime in the work folder must be built again, as a clause
  # that follows "because", or nil when it is the runtime +key+ names and
  # every file of it is there, judged by the inputs named +among+ (by
  # default every one).
  def rebuild_reason(key, among: key.parts.keys)
    absent = [archive_path, *published.values.map { |name| File.join(@work, name) }].reject { |file| File.file?(file) }
    return "#{File.basename(absent.first)} is not there" unless absent.empty?

    key.mismatch(File.file?(key_path) ? File.read(key_path) : nil, among:)
  end

  # Whether the runtime in the work folder is the one a build in the
  # image .github/scripts/linux-runtime.sh starts would make now, judged
  # before the image starts, so that a reuse installs nothing there: true,
  # and the output says it is reused; or false, and the output says why
  # it is built. The toolchain is the image's and its packages', which
  # runtime/sources.yml pins and the key's pins cover, so the check
  # doesn't run a compiler, and compares every input but the toolchain.
  def reuse_in_image?
    key = keyed({})
    reason = rebuild_reason(key, among: key.parts.keys - ["toolchain"])
    say(reason)
    reason.nil?
  end

  # Says whether the runtime is reused, or built and why (+reason+, from
  # #rebuild_reason).
  private def say(reason)
    puts(reason ? "#{label}: building, because #{reason}" : "#{label}: reusing #{archive_path}, built from the inputs it would be built from now")
  end

  # The file beside the archive that records the key the runtime was
  # built from.
  def key_path
    File.join(@work, "#{File.basename(archive_path, Fledge::Runtimes::EXTENSION)}#{Key::RECORD}")
  end

  # The archive's path in the work folder.
  def archive_path
    File.join(@work, Fledge::Runtimes.file_name(platform, opt_in: @opt_in))
  end

  # The runtime named +name+: a desktop platform's (Fledge::Platform), or
  # a mobile one's (Mobile::PLATFORMS), which fledge build does
  # not build apps for yet. Raises Fledge::UsageError for any other name.
  def self.platform(name)
    Mobile::PLATFORMS.fetch(name) { Fledge::Platform.find(name) }
  end

  # A builder for AppImage's runtime for the platform named +name+. That
  # runtime builds in Alpine Linux, whose platform (musl) is not one
  # Fledge has a runtime for, so the builder is given the platform and
  # never asks the computer for it.
  def self.appimage_runtime_builder(name)
    platform = platform(name)
    new(platform:, host: platform)
  end

  # Whether this is a mobile runtime.
  def mobile?
    platform.is_a?(Mobile::Platform)
  end

  # The file names of what a build of this runtime can write at
  # +version+, by kind: the runtime archive Fledge::Runtimes joins, its
  # SPDX SBOM and NOTICES (the same files as the archive's notices/), for a
  # desktop runtime the source bundle of its LGPL libraries, named whether
  # or not the runtime ships one (#published), its kit (Kit), which a
  # release publishes in place of the archive (.release_assets), and the
  # makensis for the platform's computers, which no runtime holds
  # (Makensis).
  def assets(version: Fledge::VERSION)
    archive = Fledge::Runtimes.file_name(platform, version:, opt_in: @opt_in)
    base = File.basename(archive, Fledge::Runtimes::EXTENSION)
    described = { runtime: archive, sbom: "#{base}.spdx.json", notices: "#{base}-NOTICES.txt" }
    described[:sources] = LicenseAudit::Notices.source_bundle(version, platform.name, opt_in: @opt_in) unless mobile?
    described[:kit] = Fledge::Runtimes.kit_name(platform, version:, opt_in: @opt_in)
    described[:makensis] = Fledge::Runtimes.makensis_name(platform, version:) if makensis?
    described
  end

  # Whether a build of this runtime builds NSIS's compiler too, for
  # computers of its platform (Makensis): with the platform's default
  # runtime, on a Mac, and on musl Linux, whose program runs on glibc's
  # too.
  private def makensis?
    !@opt_in && Makensis.builds_on?(platform)
  end

  # The #assets a build of this runtime at +version+ writes, its archive
  # among them: the source bundle only where the
  # runtime ships a component whose source Fledge publishes.
  def published(version: Fledge::VERSION)
    assets(version:).reject { |kind, _name| kind == :sources && source_bundle.empty? }
  end

  # Every asset a release of +version+ publishes but SHA256SUMS, sorted:
  # what each runtime released for each desktop and mobile platform
  # (RuntimeBuilder.released) #published, its kit in place of the runtime
  # itself. tasks/release_files.rb checks the release against it.
  def self.release_assets(version: Fledge::VERSION)
    every_published(version).flat_map { |published| published.except(:runtime).values }.sort
  end

  # The archive of each of those runtimes, sorted, which a run of CI
  # uploads beside its kit, tests, and no release publishes.
  def self.runtimes(version: Fledge::VERSION)
    every_published(version).map { |published| published.fetch(:runtime) }.sort
  end

  # Kept for the process: each runtime's answer reads the license map and
  # the pins anew, and a release's gathering asks several times over, which
  # took test/release_files_test.rb over the limit of the check before a
  # push on Windows.
  private_class_method def self.every_published(version)
    (@every_published ||= {})[version] ||= [*Fledge::Platform.names, *Mobile::PLATFORMS.keys].flat_map do |name|
      released(name).map { |builder| builder.published(version:) }
    end
  end

  # Renames each of this platform's #assets in +folder+ that a release of
  # another version would publish to its name at +version+, and returns
  # the new names. What a runtime holds names no version of Fledge's, so
  # a runtime a run at another version built, which this run takes (the
  # plan's runtime-PLATFORM-from), is this version's under another name.
  def name_assets(folder, version: Fledge::VERSION)
    named = assets(version:)
    assets(version: "VERSION").filter_map do |kind, pattern|
      found = Regexp.new("\\A#{Regexp.escape(pattern).sub('VERSION', '\d[0-9A-Za-z.]*')}\\z")
      old = Dir.children(folder).find { |name| name.match?(found) }
      next unless old && old != named.fetch(kind)

      File.rename(File.join(folder, old), File.join(folder, named.fetch(kind)))
      named.fetch(kind)
    end
  end

  # Audits the runtime folder +stage+ against runtime/licenses.yml and
  # writes what it found into +stage+/notices: NOTICES.txt, which names
  # every component and its license and holds every license text, and
  # sbom.spdx.json. Raises LicenseAudit::Failure when the runtime breaks
  # the policy or a component's license text is nowhere, so that no such
  # runtime is ever archived. Returns the audit's Report.
  def license(stage)
    commit = LicenseAudit.commit
    audit = LicenseAudit.new(platform: platform.name, tree: stage, fledge: commit, opt_in: @opt_in, sources: @sources_file)
    report = audit.call
    notices = LicenseAudit::Notices.new(report, commit:, map: audit.map)
    problems = LicenseAudit.problems(report, notices)
    raise LicenseAudit::Failure.new(platform.name, problems) unless problems.empty?

    FileUtils.mkdir_p(File.join(stage, "notices"))
    File.binwrite(File.join(stage, "notices", "NOTICES.txt"), notices.text)
    File.binwrite(File.join(stage, "notices", "sbom.spdx.json"), Fledge::RuntimeJoin::Bill.text(LicenseAudit::Spdx.new(report, commit:).to_h))
    puts "#{platform}: #{report.owners.size} files in #{report.present.size} components meet Outfit's rulings"
    report
  end

  # Writes the release assets beside the archive: copies of the SBOM and
  # NOTICES the runtime carries, the LGPL source bundle, and makensis.
  private def publish(stage)
    FileUtils.cp(File.join(stage, "notices", "sbom.spdx.json"), File.join(@work, assets.fetch(:sbom)))
    FileUtils.cp(File.join(stage, "notices", "NOTICES.txt"), File.join(@work, assets.fetch(:notices)))
    bundle = source_bundle.write(@work, version: Fledge::VERSION, runtime: stage)
    puts "Wrote #{bundle}" if bundle
    Makensis.new(builder: self, build_dir: File.join(build_dir, "makensis")).call(File.join(@work, assets.fetch(:makensis))) if makensis?
  end

  # The source of this runtime's components whose licenses ask for it
  # (LicenseAudit::SourceBundle).
  private def source_bundle
    LicenseAudit::SourceBundle.new(platform: platform.name, downloads: @downloads, opt_in: @opt_in)
  end

  # What the build's output calls this runtime: its platform, or its
  # platform's opt-in runtime.
  private def label
    @opt_in ? "#{platform}'s opt-in runtime" : platform.to_s
  end

  # The folder that becomes the runtime archive's top folder.
  def stage
    File.join(build_dir, "stage", top)
  end

  # The archive's top folder, named for the runtime alone
  # (LicenseAudit.runtime_name): the archive's file name carries the
  # version of the release that publishes it, and what it holds names
  # none, so that every release whose runtime is built from the same
  # files publishes it unchanged (issue 300).
  def top
    LicenseAudit.runtime_name(platform, opt_in: @opt_in)
  end

  # The folder this runtime is built in, which a platform's default and
  # opt-in runtimes each have to themselves.
  def build_dir
    File.join(@work, @opt_in ? "#{platform.name}-optin" : platform.name)
  end

  # Downloads +url+ into the download cache, checked against +sha256+,
  # unless a file with that SHA-256 is already there, trying each of
  # +mirrors+ in order when +url+ fails (DownloadCache#fetch).
  def fetch(url, sha256, mirrors: [])
    DownloadCache.new(@downloads).fetch(url, sha256, mirrors:)
  end

  # Downloads the file the runtime/sources.yml pin +pin+ names, as #fetch
  # does, from its url or else from each of its mirrors.
  def fetch_pin(pin)
    fetch(pin.fetch("url"), pin.fetch("sha256"), mirrors: pin.fetch("mirrors", []))
  end

  # The first of +tools+ found on PATH, as a full path, or nil. On
  # Windows a tool is found by its name with .exe too, as the shell
  # finds it.
  def which(*tools)
    directories = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR)
    tools.each do |tool|
      directories.each do |directory|
        [tool, *("#{tool}.exe" if Gem.win_platform?)].each do |name|
          path = File.join(directory, name)
          return path if File.file?(path) && File.executable?(path)
        end
      end
    end
    nil
  end

  # Unpacks the Zstandard-compressed tarball +archive+ into +into+, with
  # tar's +arguments+ after it (the members to take, or options such as
  # --exclude), with zstd where the computer has it, as GitHub's runners
  # do, or else with 7-Zip's own 7zz, which mise.toml pins, since Linux
  # releases of zstd ship no program. LLVM's release is compressed with a
  # 2 GB window, which zstd reads only with --long=31. The 7z of p7zip,
  # which Ubuntu's runners also carry, is 16.02 and reads no Zstandard, so
  # it is never used here.
  def extract_tar_zst(archive, into, *arguments)
    decompress = if (zstd = which("zstd"))
      [zstd, "-dc", "--long=31", archive]
    elsif (seven_zip = which("7zz"))
      [seven_zip, "x", "-so", "-bd", archive]
    else
      raise "unpacking #{archive} needs zstd or 7-Zip's 7zz on PATH"
    end
    unpacked = unbundled do
      decompressed = IO.popen(["tar", "-xf", "-", "-C", into, *arguments], "wb") { |tar| Decompressor.copy(decompress, to: tar) }
      decompressed && Process.last_status.success?
    end
    raise "could not unpack #{arguments.join(' ')} from #{archive}" unless unpacked
  end

  # Runs a command, echoing it, and raises when it fails. A Hash before
  # the command sets (or, with nil, unsets) variables of its environment,
  # as for Kernel#system. The command runs outside Bundler: under
  # bundle exec rake, RUBYOPT=-rbundler/setup and the BUNDLE_ variables
  # would reach the miniruby that a cross build runs on the build machine,
  # which loads Bundler before it can find rbconfig.
  def run(*command, chdir: ROOT, out: $stdout, err: $stderr)
    env = command.first.is_a?(Hash) ? command.shift : {}
    puts "+ #{command.join(' ')}"
    unbundled { system(env, *command, chdir:, out:, err:, exception: true) }
  end

  # Runs a command outside Bundler, as #run does, and returns its
  # standard output.
  def capture(*command)
    out, status = unbundled { Open3.capture2(*command) }
    raise "#{command.join(' ')} failed" unless status.success?

    out
  end

  # Runs the block with the environment the person's shell had before
  # bundle exec changed it.
  private def unbundled(&)
    Bundler.with_unbundled_env(&)
  end

  # The name of the folder the Ruby library at +ruby+ (a lib/ruby folder)
  # keeps its standard library in, and its gems in gems/ under the same
  # name: RbConfig's ruby_version, such as 4.1.0+5, the one folder there
  # named for a version. A release is named MAJOR.MINOR.0, and a preview
  # or a revision of Ruby's master adds its ABI version
  # (include/ruby/internal/abi.h), which two revisions of one minor need
  # not share. The Ruby's own tree says which it is, so nothing here keeps
  # it a second time.
  def self.ruby_abi(ruby)
    found = Dir.glob(ABI_FOLDER, base: ruby)
    raise "#{ruby} holds no one Ruby standard library: #{found.join(', ')}" unless found.size == 1

    found.first.to_s.delete_suffix("/")
  end

  # The glob of a Ruby library's folder named for its version, in lib/ruby.
  ABI_FOLDER = "[0-9]*.*/"

  # Puts Fledge's rubygems/defaults/operating_system.rb into the Ruby
  # library at +ruby+ (a lib/ruby folder), replacing any there; see the
  # file's own comment.
  def install_rubygems_defaults(ruby)
    defaults = File.join(ruby, RuntimeBuilder.ruby_abi(ruby), "rubygems", "defaults")
    FileUtils.mkdir_p(defaults)
    FileUtils.cp(File.join(ROOT, "runtime", "rubygems", "operating_system.rb"), defaults)
  end

  private def recipe_class
    if mobile?
      (platform.name == "ios") ? IOS : Android
    elsif platform.windows?
      Windows
    elsif platform.name.end_with?("-darwin")
      OutfitDarwin
    elsif platform.musl?
      OutfitMusl
    else
      OutfitLinux
    end
  end

  # Packs the runtime as a release publishes it, joined of its kit
  # (Kit) and Outfit's archive by the object fledge build joins them with
  # (Fledge::RuntimeJoin). +loads+ is what Kit#write takes.
  private def archive(loads)
    join = Fledge::RuntimeJoin.new(platform)
    outfit = fetch_pin(outfit_pin)
    kit = Kit.new(join).write(stage, outfit:, pin: outfit_pin, to: File.join(@work, assets.fetch(:kit)), loads:)
    path = join.call(kit:, outfit:, to: archive_path)
    check_documents(path)
    puts "Built #{path} (#{(File.size(path) / 1_000_000.0).round(1)} MB)"
    path
  end

  # Raises when the join wrote other notices or another SBOM into the
  # runtime at +path+ than the audit wrote for it, since it fits a kit to
  # the ruby it was built on as it fits it to any other.
  private def check_documents(path)
    [Fledge::RuntimeJoin::Fitting::TEXT, Fledge::Sbom::PATH].each do |document|
      next if Fledge::Archive.read(path, "#{top}/#{document}").b == File.binread(File.join(stage, document))

      raise "#{path} has another #{document} than the license audit wrote"
    end
  end
end

require_relative "runtime_builder/key"
require_relative "runtime_builder/ruby_description"
require_relative "runtime_builder/readers"
require_relative "runtime_builder/hardening"
require_relative "runtime_builder/recipe"
require_relative "runtime_builder/unix"
require_relative "runtime_builder/darwin_programs"
require_relative "runtime_builder/glibc_runtime"
require_relative "runtime_builder/outfit_archive"
require_relative "runtime_builder/kit"
require_relative "runtime_builder/outfit"
require_relative "runtime_builder/outfit_linux"
require_relative "runtime_builder/outfit_musl"
require_relative "runtime_builder/outfit_darwin"
require_relative "runtime_builder/appimage_runtime"
require_relative "runtime_builder/makensis"
require_relative "runtime_builder/windows"
require_relative "runtime_builder/mobile"
require_relative "runtime_builder/ios"
require_relative "runtime_builder/android"

if $PROGRAM_NAME == __FILE__
  if ARGV.first == "name"
    _, name, folder = ARGV
    abort "usage: ruby tasks/runtime_builder.rb name PLATFORM FOLDER" unless folder
    RuntimeBuilder.released(name).flat_map { |builder| builder.name_assets(folder) }.each { |file| puts "Named #{file}" }
    exit
  end
  if ARGV.first == "outfit"
    _, folder = ARGV
    abort "usage: ruby tasks/runtime_builder.rb outfit FOLDER" unless folder
    RuntimeBuilder.keep_outfits(folder)
    exit
  end
  if ARGV.first == "glibc-image"
    _, name, kind = ARGV
    abort "usage: ruby tasks/runtime_builder.rb glibc-image PLATFORM [optin]" unless name
    puts RuntimeBuilder.new(platform: RuntimeBuilder.platform(name), opt_in: RuntimeBuilder.opt_in?(kind)).glibc_image
    exit
  end
  if ARGV.first == "runtime-check"
    _, work, name, kind = ARGV
    abort "usage: ruby tasks/runtime_builder.rb runtime-check WORK PLATFORM [optin]" unless name
    platform = RuntimeBuilder.platform(name)
    exit RuntimeBuilder.new(platform:, host: platform, opt_in: RuntimeBuilder.opt_in?(kind), work: File.expand_path(work)).reuse_in_image? ? 0 : 1
  end
  if ARGV.first == "appimage-runtime-check"
    _, name, file = ARGV
    abort "usage: ruby tasks/runtime_builder.rb appimage-runtime-check PLATFORM FILE" unless file
    builder = RuntimeBuilder.appimage_runtime_builder(name)
    exit RuntimeBuilder::AppImageRuntime.new(builder:, build_dir: File.join(builder.build_dir, "appimage-runtime")).reuse?(File.expand_path(file)) ? 0 : 1
  end
  if ARGV.first == "appimage-runtime"
    _, name, file = ARGV
    abort "usage: ruby tasks/runtime_builder.rb appimage-runtime PLATFORM FILE" unless file
    builder = RuntimeBuilder.appimage_runtime_builder(name)
    puts RuntimeBuilder::AppImageRuntime.new(builder:, build_dir: File.join(builder.build_dir, "appimage-runtime")).call(File.expand_path(file))
    exit
  end
  platform = ARGV.first ? RuntimeBuilder.platform(ARGV.first) : Fledge::Platform.local
  puts RuntimeBuilder.new(platform:, opt_in: RuntimeBuilder.opt_in?(ARGV[1])).call
end
