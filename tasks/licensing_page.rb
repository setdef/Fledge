# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "generated_file"
require_relative "license_audit"
require_relative "../lib/fledge/platform"
require_relative "../lib/fledge/mobile_platform"
require_relative "../lib/fledge/archive"
require_relative "../lib/fledge/config/node"
require_relative "../lib/fledge/version"
require_relative "licensing_page/opt_in_section"

# Writes docs/reference/licensing.md, the page that tells developers who build
# apps with Fledge what ships inside each app, and under which licenses,
# from the license audit of each platform's runtime. It tells them to read
# each license and comply with it, and never how, as Outfit's licensing
# rulings (ADR 111) have documentation do.
#
# This page comes from the pipeline, never by
# hand, so it holds only what the
# audit finds in the runtimes, what runtime/licenses.yml records of each
# component, and prose. Most of a change to
# the page comes from the repository: Fledge's version, the map's names,
# versions, licenses, and words for how each component ships, and this
# file's prose. Only the rest comes from a runtime, and
# runtime/audited.yml records it, as Findings: which of the map's
# components a runtime lacks, the few files the page names, the
# runtime's gems, and what of Outfit's ruby is opt-in only. So the page is written from runtime/audited.yml and the
# repository, in milliseconds, with no runtime, and a unit test fails
# before a push when it is stale. Each run of CI audits the default runtime
# of each desktop platform and each phone, and writes both files from
# them, failing only when a runtime breaks the license
# policy or the page can't be written; the release publishes that page,
# and once a run on trunk passes, .github/workflows/licensing-record.yml
# pushes both files when trunk's differ.
#
#   ruby tasks/licensing_page.rb               # both files, from runtime/audited.yml
#   ruby tasks/licensing_page.rb RUNTIMES_DIR  # both files, from the runtimes
#
# RUNTIMES_DIR holds one fledge-runtime-VERSION-PLATFORM.tar.gz and one
# fledge-runtime-VERSION-PLATFORM-optin.tar.gz for each platform; their
# contents, not their version, decide the page (a
# runtime's files do not change with Fledge's version), and the page names
# Fledge::VERSION.
class LicensingPage
  PAGE = File.join(LicenseAudit::ROOT, "docs", "reference", "licensing.md")
  AUDITED = File.join(LicenseAudit::ROOT, "runtime", "audited.yml")
  RELEASES = "https://github.com/setdef/Fledge/releases"

  # What a person sees for each platform.
  TITLES = {
    "arm64-darwin" => "macOS on Apple Silicon (arm64-darwin)",
    "x86_64-linux" => "Linux on x86-64 (x86_64-linux)",
    "aarch64-linux" => "Linux on ARM64 (aarch64-linux)",
    "x86_64-linux-musl" => "Linux on x86-64 with musl (x86_64-linux-musl)",
    "aarch64-linux-musl" => "Linux on ARM64 with musl (aarch64-linux-musl)",
    "x64-mingw-ucrt" => "Windows on x64 (x64-mingw-ucrt)",
    "aarch64-mingw-ucrt" => "Windows on ARM64 (aarch64-mingw-ucrt)",
    "ios" => "iOS and iPadOS (arm64-ios, arm64-ios-simulator)",
    "android" => "Android (aarch64-linux-android, x86_64-linux-android)",
  }.freeze

  # The platforms the page lists: every desktop's, then each phone's.
  PLATFORMS = [*Fledge::Platform.names, *Fledge::MobilePlatform.names].freeze

  # The platform whose runtime's files of Fledge's the page names, for
  # every desktop.
  OWN_FILES = "x86_64-linux"

  # What the page reads of one platform's runtime that only the runtime
  # can say, as runtime/audited.yml records it: the tree's {prefix} and
  # {abi} (LicenseAudit#prefix, LicenseAudit#abi); the ids of the
  # components runtime/licenses.yml maps for the platform that the
  # runtime does not hold (+absent+); the files the page names, by
  # component id, of each component LicensingPage.files? says (+files+,
  # the files it owns; +embedded+, the files it is compiled into); and the
  # license of each gem, by the gem's name, as Outfit's SBOM gives it, or
  # else as its specification declares it (+gems+); and the components of
  # Outfit's ruby that are opt-in only, by the runtime, default or optin,
  # with the files an app holds each in
  # (+outfit+, LicenseAudit::OutfitRuby#opt_in_only_in_app).
  class Findings < Data.define(:prefix, :abi, :absent, :files, :embedded, :gems, :outfit)
    # The findings of +report+, the audit +audit+ made of +platform+'s
    # default runtime, and of +optin+, the components of its opt-in
    # runtime's Outfit ruby that are opt-in only.
    def self.of(platform, audit, report, optin)
      present = report.present.map(&:id)
      held, lacked = report.components.reject(&:gem_dir).partition { |component| present.include?(component.id) }
      named = held.select { |component| LicensingPage.files?(platform, component) }
      own = held.select { |component| LicensingPage.embedded?(platform, component) }
      new(prefix: audit.prefix, abi: audit.abi, absent: lacked.map(&:id), files: named.to_h { |component| [component.id, report.owned(component)] },
        embedded: own.to_h { |component| [component.id, report.embedded_in(component)] },
        gems: gem_licenses(audit, report), outfit: { "default" => record(report.outfit.opt_in_only_in_app), "optin" => record(optin) })
    end

    # The license of each gem in the tree +audit+ read, by the gem's name,
    # as Outfit's SBOM gives it, or else as its specification declares it.
    def self.gem_licenses(audit, report)
      declared = LicenseAudit::Inventory.new(audit).declared_licenses
      declared.merge(report.outfit.gem_licenses.slice(*declared.keys)).sort.to_h
    end

    # +components+, of Outfit's ruby, as runtime/audited.yml records them.
    def self.record(components)
      components.map { |each| { "id" => each.id, "name" => each.name, "license" => each.license, "files" => each.files, "source" => each.source } }
    end

    # The findings runtime/audited.yml records as +entry+.
    def self.from_h(entry)
      new(prefix: entry.fetch("prefix"), abi: entry.fetch("abi"), absent: entry.fetch("absent"), files: entry.fetch("files"),
        embedded: entry.fetch("embedded"), gems: entry.fetch("gems"), outfit: entry.fetch("outfit"))
    end

    # These findings without what +components+, the map's components for
    # +platform+, no longer asks of them: an absent id the map no longer
    # lists, and the files of a component the page no longer names. An
    # audit under that map would find the same, so this needs no runtime.
    def within(platform, components)
      listed = components.to_h { |component| [component.id, component] }
      with(absent: absent.select { |id| listed.key?(id) },
        files: files.select { |id, _files| listed.key?(id) && LicensingPage.files?(platform, listed.fetch(id)) },
        embedded: embedded.select { |id, _files| listed.key?(id) && LicensingPage.embedded?(platform, listed.fetch(id)) })
    end

    # The findings as runtime/audited.yml records them.
    def to_h
      { "prefix" => prefix, "abi" => abi, "absent" => absent, "files" => files, "embedded" => embedded, "gems" => gems, "outfit" => outfit }
    end
  end

  # What the page needs of a platform: its components but gems, its
  # gems' names by license, and +optin+, those Fledge adds to the opt-in
  # runtime alone under a license Outfit rules "opt-in only", which no
  # default runtime's audit can find. A component of Outfit's ruby,
  # or one compiled into Fledge's programs from the source that ruby
  # carries (source_in_runtime), is among the findings' outfit instead.
  class Summary < Data.define(:components, :gems, :optin); end

  # A component, as the page shows it.
  class Row < Data.define(:name, :version, :license, :ships, :files, :embedded, :first_party, :tool_only); end

  # A component of a platform's opt-in runtime that Outfit rules "opt-in
  # only": its +id+, its name, its license, where the app holds it
  # (+held+), and the folder of the app that holds its source (+source+),
  # or nil.
  class OptIn < Data.define(:id, :name, :license, :held, :source)
    # The component as a sentence names it.
    def to_s = "#{name} (#{license})"
  end

  # Whether the page names the files +component+ owns on +platform+:
  # Fledge's own, on the platform the page names them from (OWN_FILES).
  def self.files?(platform, component)
    !opt_in_only?(component) && embedded?(platform, component)
  end

  # Whether +component+ is in its platform's opt-in runtime alone, which
  # no default runtime's audit can find: the map says so, or Outfit rules
  # its license "opt-in only" and it isn't a tool that only makes an app.
  def self.opt_in_only?(component)
    component.optin_only || (LicenseAudit.ruling(component.license) == :opt_in_only && !component.tool_only)
  end

  # Whether the page names the files +component+ is compiled into on
  # +platform+: Fledge's own, on OWN_FILES, where bin/ruby holds them.
  def self.embedded?(platform, component)
    component.first_party && platform == OWN_FILES
  end

  # The findings of each platform's runtime archives in +runtimes+, by
  # platform, of every platform or those of +platforms+, by the pins of
  # +sources+. Raises when a default runtime breaks Outfit's licensing
  # rulings, or an opt-in runtime's Outfit SBOM is not Outfit's.
  def self.audit(runtimes, version: Fledge::VERSION, platforms: PLATFORMS, sources: LicenseAudit::SOURCES)
    platforms.to_h do |platform|
      with_tree(runtimes, platform) do |tree|
        audit = LicenseAudit.new(platform:, tree:, fledge: version, sources:)
        report = audit.call
        raise "the #{platform} runtime breaks Outfit's licensing rulings: #{report.violations.first}" unless report.violations.empty?

        optin = with_tree(runtimes, platform, "-optin") do |optin_tree|
          optin_of(LicenseAudit.new(platform:, tree: optin_tree, fledge: version, sources:, opt_in: true), report)
        end
        [platform, Findings.of(platform, audit, report, optin)]
      end
    end
  end

  # What the block answers for the unpacked tree of the one archive of
  # +platform+'s runtime in +runtimes+, or of its opt-in runtime with
  # +suffix+ "-optin".
  def self.with_tree(runtimes, platform, suffix = "")
    archives = Dir.glob(File.join(runtimes, "fledge-runtime-*-#{platform}#{suffix}.tar.gz"))
    raise "#{runtimes} holds no single runtime for #{platform}#{suffix}: #{archives}" unless archives.size == 1

    Dir.mktmpdir("licensing-#{platform}") do |directory|
      Fledge::Archive.unpack(archives.first.to_s, into: directory)
      yield Dir.glob(File.join(directory, "fledge-runtime-*")).first || raise("#{archives.first} holds no runtime folder")
    end
  end

  # The components that are opt-in only of the Outfit ruby in the opt-in
  # runtime +audit+ is of, those beside the default ruby of +report+ among
  # them.
  def self.optin_of(audit, report)
    ruby = audit.outfit_ruby
    raise "the #{audit.platform} opt-in runtime's Outfit SBOM is not Outfit's: #{ruby.problems.first.join(' ')}" unless ruby.problems.empty?

    ruby.opt_in_only_in_app(beside: report.outfit.package_names)
  end
  private_class_method :with_tree, :optin_of

  # The findings runtime/audited.yml (or +path+) records, by platform.
  def self.load(path = AUDITED)
    parse(File.read(path))
  end

  # The findings +text+, as runtime/audited.yml holds them, records.
  def self.parse(text)
    YAML.safe_load(text).transform_values { |entry| Findings.from_h(entry) }
  end

  # The two files the page's generator writes, by path, from +findings+:
  # runtime/audited.yml and docs/reference/licensing.md.
  def self.files(findings, version: Fledge::VERSION)
    page = new(findings, version:)
    { AUDITED => page.audited, PAGE => page.text }
  end

  # What the page writes for Fledge's version everywhere but its first
  # sentence: Cutter rewrites that sentence alone in the commit it releases
  # (.config/cutter.yml), and runs no generator.
  NAMED = "VERSION"

  def initialize(findings, version: Fledge::VERSION, map: LicenseAudit::MAP)
    @version = version
    @map_file = map
    @map = YAML.safe_load_file(map)
    @findings = findings.to_h do |platform, found|
      [platform, found.within(platform, components(platform, found))]
    end
  end

  # runtime/audited.yml: the findings, without what the map no longer
  # asks of them (Findings#within).
  def audited
    GeneratedFile.seal(<<~HEADER + YAML.dump(@findings.transform_values(&:to_h)))
      # SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT
      #
      # Generated by tasks/licensing_page.rb from the license audit of each
      # runtime. Do not edit; CI writes it. What
      # docs/reference/licensing.md reads of each platform's runtime that only
      # the runtime can say (LicensingPage::Findings): the map's components the
      # runtime lacks, the files the page names, and the license each gem
      # declares.
    HEADER
  end

  # The page, from the findings of each platform's runtime.
  def text
    reports = PLATFORMS.to_h { |platform| [platform, summary(platform)] }
    [
      header,
      everywhere(reports),
      phones(reports),
      app_gems,
      *reports.map { |platform, report| section(platform, report) },
      opt_in_section(reports),
      choices(reports),
      footer,
].join("\n")
  end

  # The map's components for +platform+ and the build of Ruby its pin
  # names (LicenseAudit.entries), their words expanded with what
  # +found+ says of the tree.
  private def components(platform, found)
    facts = @map.fetch("platforms").fetch(platform)
    expand = -> (text) { LicenseAudit.expand(text, facts, prefix: -> { found.prefix }, abi: -> { found.abi }, fledge: NAMED) }
    LicenseAudit.entries(@map, platform).map { |entry| LicenseAudit::Component.from_map(entry, expand) }
  end

  private def summary(platform)
    found = @findings.fetch(platform) { raise stale("records no runtime for #{platform}") }
    all = components(platform, found)
    components = all.reject { |component| LicensingPage.opt_in_only?(component) || found.absent.include?(component.id) }
    components = components.sort_by { |component| [component.first_party ? 0 : 1, component.name.downcase] }
    row = lambda do |component|
      files = LicensingPage.files?(platform, component) ? found.files.fetch(component.id) { raise stale("names no files of #{component.id} on #{platform}") } : []
      embedded = LicensingPage.embedded?(platform, component) ? found.embedded.fetch(component.id) { raise stale("names nothing #{component.id} is compiled into on #{platform}") } : []
      Row.new(name: component.name, version: component.version, license: component.license, ships: component.ships, files:, embedded:,
        first_party: component.first_party, tool_only: component.tool_only)
    end
    corrections = @map.fetch("gems", {})
    gems = found.gems.group_by { |name, declared| corrections.fetch(name, {}).fetch("license", declared) }
    Summary.new(components: components.map(&row), gems: gems.transform_values { |list| list.map(&:first).sort }.sort.to_h,
      optin: all.select { |component| added_opt_in?(component) }.map { |component| added(component) })
  end

  # Whether Fledge adds +component+ to an opt-in runtime under a license
  # Outfit rules "opt-in only", and the page takes it from the map: not its
  # source, a tool the default runtime holds too, or a component whose
  # source Outfit's ruby carries, which the findings list.
  private def added_opt_in?(component)
    component.kind != "source" && !component.tool_only && LicenseAudit.ruling(component.license) == :opt_in_only &&
      component.source_in_runtime.none? { |folder| folder.start_with?(LicenseAudit::OutfitRuby::FOLDER) }
  end

  private def added(component)
    source = component.source_in_runtime.first || "#{LicenseAudit::SourceBundle::FOLDER}/#{component.source}"
    held = component.in_app or raise "runtime/licenses.yml doesn't say where an app holds #{component.id} (in_app)"
    OptIn.new(id: component.id, name: component.name.sub(/,.*/, ""), license: component.license, held:, source: "#{source}/")
  end

  # Why the findings cannot write the page: they come from runtimes
  # built before this change, which only runtimes built with it can
  # correct.
  private def stale(what)
    "runtime/audited.yml #{what}, which only a runtime built with this change can say: " \
      "build every platform's runtime and run bundle exec rake \"licensing[DIR]\""
  end

  private def header
    <<~HEADER
      <!-- Generated by tasks/licensing_page.rb from the license audit of each runtime. Do not edit; CI writes it. -->

      # What Ships Inside an App Built with Fledge, and Under Which Licenses

      This page lists, for Fledge #{@version}, every third-party component of the runtime that `fledge build` copies into an app on each platform, with its license, how it ships, and where its license text and its source are. Read the license of each component in your app, and comply with it. This page is not legal advice: for advice, ask your own lawyer.

      Where a version or a file's name on this page says VERSION, it is that version of Fledge. Your app's gems are yours, not Fledge's, and [their section](#your-apps-own-gems) says what Fledge does with them. Fledge's CI writes this page from the license audit that every runtime must pass before it is published.

      Each app contains the same facts in `notices/NOTICES.txt` (each component, its license, and the license texts) and `notices/sbom.spdx.json` (an SPDX 2.3 software bill of materials listing every file with its checksums and what each compiled file links). The ruby is Outfit's on every platform, and Outfit's `notices/outfit/NOTICES.txt` and `notices/outfit/sbom.spdx.json` say the same of it, so Fledge's two list what Fledge adds to it. [Notices](built-app.md#notices) says how the bills of materials differ from an app's files. Each [release](#{RELEASES}) publishes Fledge's two for every platform, beside the runtime they describe, as `fledge-runtime-VERSION-PLATFORM-NOTICES.txt` and `fledge-runtime-VERSION-PLATFORM.spdx.json`, and includes this page as `fledge-VERSION-licensing.md`, written from the runtimes it includes.

      Each platform's section lists its default runtime's components. A project chooses a platform's [opt-in runtime](fledge-kdl.md#opt-in-components) with `accept-additional-license-obligations { opt-in-components }`. [#{OptInSection::TITLE}](#{OptInSection::LINK}) lists what that adds, and an opt-in runtime's files in the release have `-optin` after the platform's name. An app whose project [chose another release's ruby](fledge-kdl.md#ruby) can contain other components than this page lists, and the app's `notices/outfit/` lists them.
    HEADER
  end

  private def everywhere(reports)
    ours = reports.fetch("x86_64-linux").components.find(&:first_party) or raise "no runtime holds Fledge's own files"
    <<~EVERYWHERE
      ## On every platform

      **What Fledge may ship.** [Outfit's licensing rulings](https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md) sort licenses into those any app may hold with their notices, "both", and those only a project that opts in gets, "opt-in only". An app on a default runtime contains, of what Fledge chooses to put in it, only what Outfit rules "both". An app on an opt-in runtime may also contain what Outfit rules "opt-in only". Fledge ships nothing under a license Outfit hasn't ruled on. Fledge's audit holds each runtime to this as it is built, and the build of one that breaks it fails. An app on a default runtime contains such code under the GPL or the LGPL only where an exception for linked programs comes with it (GCC's, or Bison's) or where the component offers another license too, as Perl's code in Ruby's `win32/win32.c` offers the Artistic License.

      **Where the license texts are.** The app's `notices/NOTICES.txt` holds the license texts of what Fledge adds, and `notices/outfit/NOTICES.txt` holds those of Outfit's ruby. `fledge build` puts both in every app and in what each installer installs.

      #{certificates}

      **An app's installers**, a console app's `.deb` and `.rpm` among them, hold the app, with its `notices/`. On Windows and Linux, a setup program and an AppImage also hold components of the runtime that its section lists as shipping in `tools/`:

      - A Windows app's setup program contains NSIS's stub and plug-ins (`Zlib`) and one of NSIS's compression modules: bzip2's (`bzip2-1.0.6`) in an app on a default runtime, or LZMA's (`CPL-1.0`, which Outfit rules "opt-in only") in an app on an opt-in runtime. NSIS's compiler, `makensis`, contains LZMA's compressor, so `fledge build` leaves it out of an app on a default runtime. Fledge puts NSIS's source in `notices/sources/nsis/` of an app on an opt-in runtime. The release publishes it beside each Windows runtime, whose archive contains `makensis`, as #{nsis_sources}. Each of those files has `lgpl-sources` in its name, but NSIS is under `Zlib AND bzip2-1.0.6 AND CPL-1.0`, not the LGPL.
      - An AppImage, which only a project that opts in gets, begins with AppImage's runtime (`MIT`). Fledge builds it from AppImage's source, with libfuse (`LGPL-2.1-only`), squashfuse (`BSD-2-Clause`), zstd (`BSD-3-Clause OR GPL-2.0-only`), zlib (`Zlib`), mimalloc (`MIT`), musl (`MIT`), and GCC's runtime library (`GPL-3.0-or-later WITH GCC-exception-3.1`) linked in.
      - A macOS app's disk image holds nothing but the app.

      **What a build adds outside the runtime** comes from what `fledge build` compiles your gems with. On x64 Windows and on Linux with musl, it links GCC's C++ and unwinding libraries (`GPL-3.0-or-later WITH GCC-exception-3.1`) into a gem's extension that needs them, and on x64 Windows MinGW-w64's thread library (`LicenseRef-MinGW-w64-runtime`) too. In an Android app whose gem needs it, it puts the NDK's `libc++_shared.so` (`Apache-2.0 WITH LLVM-exception`), with its license in `notices/libc++_shared.txt`. An app whose `fledge.kdl` sets `build-tools` holds Fledge in `tools/fledge/`, with the licenses of Fledge's gems beside them.

      **Fledge's own files** in an app are #{own_files(ours)}. Fledge's code in them is Fledge's work, copyright 2026 setdef, under the MIT License. `notices/NOTICES.txt` lists those files and holds that license's text.
    EVERYWHERE
  end

  # The names of the release's source bundles that hold NSIS's source, as
  # a sentence: one for each runtime of each platform that ships NSIS.
  private def nsis_sources
    names = PLATFORMS.product([false, true]).filter_map do |platform, opt_in|
      bundle = LicenseAudit::SourceBundle.new(platform:, opt_in:, map: @map_file)
      "`#{LicenseAudit::Notices.source_bundle(NAMED, platform, opt_in:)}`" if bundle.components.any? { |entry| entry.fetch("id") == "nsis" }
    end
    Fledge::Config::Node.sentence(names)
  end

  # Fledge's files in a desktop app, as a sentence: the launcher it owns,
  # each file its code is compiled into beside Ruby's (bin/ruby), and
  # its other files.
  private def own_files(ours)
    launcher, *rest = ours.files
    parts = ["`#{launcher}`, the program your app's users run, renamed for your app"]
    parts.concat(ours.embedded.map { |file| "`#{file}`, the Ruby that `RbConfig.ruby` names, which is Ruby's `main.c` with Fledge's code compiled in" })
    parts.concat(rest.map { |file| "`#{file}`" })
    return parts.join if parts.size == 1

    "#{parts[0...-1].to_a.join('; ')}; and #{parts.last}"
  end

  # What the page says of an app for a phone, which is not a
  # copy of the runtime but an app the developer builds from the project
  # fledge build writes, around the runtime's library.
  private def phones(reports)
    ours = reports.fetch("ios").components.find { |row| row.first_party && row.ships.include?("FledgeRuby.framework") } or
      raise "no mobile runtime holds Fledge's embedding API"
    <<~PHONES
      ## On iOS and Android

      For a phone, `fledge ios project` and `fledge android project` write a project that you build into the app ([Build for iPhone and Android](../how-to/phones.md)). The app links Fledge's library, which holds #{ours.name.sub(/,.*/, '')}: on iOS the framework `FledgeRuby`, which the project compiles from the C in `FledgeRuby/`, and on Android `FledgeRuby.aar`. It links Ruby's library, [Outfit](https://github.com/outfit-rb)'s `OutfittedRuby.xcframework` on iOS and `OutfittedRuby.aar` on Android; it carries Ruby's default and bundled gems, and the CA certificates as files, in its bundle's `fledge/` folder on iOS and in its asset `fledge.zip` on Android; and the project's `fledge/notices/` goes into the app with them, so the app carries `NOTICES.txt` and the SBOM as a desktop app does, with Outfit's notices and SBOM for its ruby in `notices/outfit/`. Where this page gives a file of a phone's app, `Frameworks/` is in the iOS app's bundle, `lib/arm64-v8a/` and `lib/x86_64/` are in the Android app's APK, and `notices/` is in that `fledge/` folder or that `fledge.zip`. Each phone's section lists what Fledge adds to Outfit's ruby, and what the opt-in runtime contains that the default one doesn't.

      **Fledge's own code** in a phone's app is #{ours.name.sub(/,.*/, '')}, compiled into Fledge's library, and the host app in the project's template, `Host/main.m` on iOS and `MainActivity.java` on Android, which you compile into the app and may change. Both are Fledge's work under the MIT License, as the desktop launcher is. The project's Gradle wrapper (`gradlew` and `gradle/wrapper/`, Gradle's, under Apache-2.0) builds the app and is not part of it.
    PHONES
  end

  # What the page says of an app's own gems: that they, and their
  # licenses, are the developer's,
  # and where their own notices are in the app.
  private def app_gems
    <<~GEMS
      ## Your app's own gems

      Fledge takes no position on the licenses of the gems your app depends on. Which gems your app uses is your choice, and their licenses are yours to read and comply with, as they are however else you ship a Ruby app. `fledge build` ships every gem your app gets from `Gemfile.lock` for each platform ([Which gems ship](../how-to/gem-sources.md#which-gems-ship)), whatever its license, whether or not it declares one, and whatever its compiled files hold. Everything else on this page is about what Fledge puts into your app: its runtime.

      Each gem ships as RubyGems or Bundler installs it, with all of its own files, its license files among them, in the app's gem folder (in `lib/ruby/gems/`, or `ruby\\lib\\ruby\\gems\\` on Windows, the folder named for its Ruby's library, such as `4.1.0+5`), and its specification, which declares its license, in that folder's `specifications/`. Fledge writes no notices of its own for your gems: `bundle licenses` lists the license each one's specification declares, and [Include the notices of your app's gems](../how-to/gem-notices.md) shows how to find what a gem compiles in, and to add its notices. `fledge build` refuses a gem only when it would not run where the app goes: one with an extension that does not compile, one whose `required_ruby_version` excludes the runtime's Ruby, or one whose compiled files need a library that neither the operating system, nor the runtime, nor the gem itself, nor [a gem it depends on](../how-to/native-gems.md#libraries-from-another-gem) provides.
    GEMS
  end

  private def section(platform, summary)
    rows = summary.components.map do |row|
      "| #{cell(row.name)} | #{cell(row.version)} | `#{cell(row.license)}` | #{cell(row.ships)} |"
    end
    gems = summary.gems.map { |license, names| "- `#{cell(license)}`: #{names.join(', ')}" }
    <<~SECTION
      ## #{TITLES.fetch(platform)}

      #{outfit_note}| Component | Version | License | How it ships |
      |---|---|---|---|
      #{rows.join("\n")}

      Its #{summary.gems.values.sum(&:size)} default and bundled gems, the ones its Ruby installs, by the license Outfit's software bill of materials, `notices/outfit/sbom.spdx.json`, gives each:

      #{gems.join("\n")}

      **Only on the opt-in runtime:** #{only_opt_in(platform, summary)}
    SECTION
  end

  # The paragraph about the CA certificates, which come inside Outfit's
  # ruby, the Common CA Database's roots under CDLA-Permissive-2.0, as
  # Outfit's SBOM lists them.
  private def certificates
    "**The CA certificates** (`cert.pem`) ship as files, inside Outfit's ruby, as the Common CA Database's root certificates that Mozilla " \
      "trusts for TLS, under CDLA-Permissive-2.0. `notices/outfit/NOTICES.txt` holds that agreement's text."
  end

  # What of the platform's section is Outfit's to say (ADR 110): Outfit's
  # license audit lists that ruby's components, and the table lists what
  # Fledge adds to it.
  private def outfit_note
    "The ruby in this platform's runtimes is [Outfit](https://github.com/outfit-rb)'s, and Outfit's notices and SBOM, which an app contains " \
      "in `notices/outfit/`, list that ruby's components. The table lists what Fledge adds to the ruby.\n\n"
  end

  # What the platform's opt-in runtime contains that Outfit rules "opt-in
  # only", and where its source is, as sentences.
  private def only_opt_in(platform, summary)
    found = opt_in(platform, summary)
    tool = " For NSIS's compiler, see [the installers](#on-every-platform)." if summary.components.any?(&:tool_only)
    return "nothing under a license Outfit rules \"opt-in only\".#{tool}" if found.empty?

    names = Fledge::Config::Node.sentence(found.map { |component| "#{component.name} (#{component.held})" })
    "#{names}.#{sources(platform, summary)}#{tool}"
  end

  # Where the source of the platform's opt-in only components is, as
  # sentences.
  private def sources(platform, summary)
    " [The table of these components](#{OptInSection::LINK}) gives each one's license and the folder of the app that holds its source." \
      "#{published_by_fledge(platform, summary)}#{published_by_outfit(platform)}"
  end

  # Where Fledge's release publishes the source of what Fledge adds to the
  # platform's opt-in runtime, as a sentence, or none.
  private def published_by_fledge(platform, summary)
    return "" if summary.optin.empty?

    bundle = LicenseAudit::SourceBundle.new(platform:, opt_in: true, map: @map_file)
    folders = [LicenseAudit::SourceBundle::FOLDER, *bundle.outfit_sources.keys].map { |folder| "`#{folder}/`" }
    " Fledge's release publishes what is in #{Fledge::Config::Node.sentence(folders)} as `#{LicenseAudit::Notices.source_bundle(NAMED, platform, opt_in: true)}`."
  end

  private def published_by_outfit(platform)
    return "" if @findings.fetch(platform).outfit.fetch("optin").empty?

    " Outfit's release publishes the source of what its ruby holds."
  end

  # What of +platform+'s opt-in runtime Outfit rules "opt-in only": what
  # Fledge adds, and the components of Outfit's opt-in ruby, as the runtime
  # holds them, with what runtime/licenses.yml's outfit_lgpl says more of
  # each. A default runtime holds none (LicenseAudit::DefaultRuby). Raises
  # when the map names a component the ruby lacks.
  private def opt_in(platform, summary)
    more = @map.dig("outfit_lgpl", platform, "optin").to_h
    held = @findings.fetch(platform).outfit.fetch("optin")
    unknown = more.keys - held.map { |component| component.fetch("id") }
    raise stale("records no component #{unknown.first} on #{platform}, which runtime/licenses.yml's outfit_lgpl names") unless unknown.empty?

    summary.optin + held.map { |component| of_outfits(component, more.fetch(component.fetch("id"), {}).fetch("held_in", [])) }
  end

  private def of_outfits(component, more)
    id, name, license, files, source = component.values_at("id", "name", "license", "files", "source")
    OptIn.new(id:, name:, license:, held: Fledge::Config::Node.sentence((more + files).map { |file| "`#{file}`" }), source:)
  end

  # The section on each choice of accept-additional-license-obligations,
  # the one node of fledge.kdl that holds what adds to what a developer
  # owes (ADR 111): what the choice puts in an app, and who answers for it.
  private def choices(reports)
    <<~CHOICES
      ## What each choice of `accept-additional-license-obligations` adds

      Of what Fledge puts in an app, whatever is not under a license that Outfit rules "both" is there only because your project chose it in the `accept-additional-license-obligations` node of `fledge.kdl`. [The node's reference](fledge-kdl.md#accept-additional-license-obligations) says how to write each choice. For whatever a choice adds, read its license, and comply with it.

      ### `opt-in-components`

      **What it puts in an app:** the opt-in runtime of the app's platform, in place of the default one, and whatever Fledge adds only with it. #{opt_in_components(reports)}

      **Who answers for it:** you, for each component. Fledge puts each one's license text and source in the app's `notices/` folder.

      ### `libraries`

      **What it puts in an app:** each library file you list, copied from your computer into a macOS app's `lib/shipped` folder, such as Homebrew's SDL for a gem that links it. Fledge doesn't know the license of a library, or where its text and its source are, and the build says that its license is yours to check.

      **Who answers for it:** you, for each library.

      ### `visual-c-runtime`

      **What it puts in an app:** Microsoft's Visual C++ DLLs (`vcruntime140.dll`, `msvcp140.dll`, and the rest), copied from your computer's System32 into a Windows app, for a gem's DLL that needs them. Having the setup program download them from Microsoft instead (`windows { visual-c-runtime central }`) puts none of them in the app.

      **Who answers for it:** you. They are under the [Microsoft Software License Terms](https://visualstudio.microsoft.com/license-terms/), for licensed Visual Studio users, and the build says that their license is yours to check.
    CHOICES
  end

  # What an app gets from each platform's opt-in runtime that Outfit
  # rules "opt-in only", as sentences, and which platforms' opt-in runtimes
  # contain none.
  private def opt_in_components(reports)
    held = reports.to_h do |platform, summary|
      tools = summary.components.select(&:tool_only).map { |row| "#{row.name.sub(/,.*/, '')} (#{row.license})" }
      [platform, opt_in(platform, summary).map(&:to_s) + tools]
    end
    sentences = held.reject { |_platform, names| names.empty? }.map do |platform, names|
      "On #{TITLES.fetch(platform)}: #{Fledge::Config::Node.sentence(names)}."
    end
    [*sentences, bare_opt_in_runtimes(held.select { |_platform, names| names.empty? }.keys)].compact.join(" ")
  end

  # The platforms whose opt-in runtime contains no component that Outfit
  # rules "opt-in only", as a sentence.
  private def bare_opt_in_runtimes(platforms)
    return if platforms.empty?

    "The opt-in runtime of #{Fledge::Config::Node.sentence(platforms.map { |platform| TITLES.fetch(platform) })} contains no component that Outfit rules \"opt-in only\", " \
      "so choosing it there changes what an app contains by its notices alone, and the build says so."
  end

  private def opt_in_section(reports)
    held = reports.to_h { |platform, summary| [platform, opt_in(platform, summary)] }
    rows = held.flat_map { |platform, components| components.map { |component| opt_in_row(platform, component) } }
    OptInSection.new(rows, glibc_start: held.values.flatten.any? { |component| component.id.start_with?("glibc-start") }).text
  end

  # The table's row for +component+ on +platform+.
  private def opt_in_row(platform, component)
    source = component.source ? "`#{component.source}`" : "none"
    "| #{TITLES.fetch(platform)} | #{component.name} | `#{component.license}` | #{component.held} | #{source} |"
  end

  private def footer
    <<~FOOTER
      ## Where this comes from

      `runtime/licenses.yml` holds the policy and the map of what is compiled into what; `tasks/license_audit.rb` checks each runtime against it as the runtime is built; this page and each runtime's `notices/` come from that audit, except every runtime's `notices/outfit/`, which Outfit writes. Questions about Fledge's own licensing go to the maintainer, through [the repository](https://github.com/setdef/Fledge).
    FOOTER
  end

  private def cell(text)
    text.to_s.gsub("|", "\\|").gsub("\n", " ")
  end
end

if $PROGRAM_NAME == __FILE__
  runtimes = ARGV.first
  expected = LicensingPage.files(runtimes ? LicensingPage.audit(runtimes) : LicensingPage.load)
  expected.each { |path, text| File.write(path, text) }
  puts "Wrote #{expected.keys.join(' and ')}"
end
