# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "license_audit"
require_relative "../lib/fledge/platform"
require_relative "../lib/fledge/mobile_platform"
require_relative "../lib/fledge/archive"
require_relative "../lib/fledge/config/node"
require_relative "../lib/fledge/version"
require_relative "licensing_page/lgpl_section"

# Writes docs/reference/licensing.md, the page that tells developers who build
# apps with Fledge what ships inside each app and what each license asks of
# them, from the license audit of each platform's runtime.
#
# This page comes from the pipeline, never by
# hand, so it holds only what the
# audit finds in the runtimes, what runtime/licenses.yml records of each
# component, and prose that names license sections. Most of a change to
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
  # gems' names by license, and its LGPL libraries.
  # +lgpl+ is those the platform's default runtime holds, and +optin_lgpl+
  # those that only its opt-in runtime does (LicensingPage.opt_in_only?),
  # which no default runtime's audit can find. A library of Outfit's ruby,
  # or one compiled into Fledge's programs from the source that ruby
  # carries (source_in_runtime), is among the findings' outfit instead.
  class Summary < Data.define(:components, :gems, :lgpl, :optin_lgpl); end

  # A component, as the page shows it. +source+ is the pin of its
  # published source, which a runtime keeps in notices/sources/.
  class Row < Data.define(:name, :version, :license, :ships, :files, :embedded, :first_party, :source, :tool_only); end

  # An LGPL library in one of a platform's runtimes: its name, its
  # license, where the app holds it (+held+), the folder of the app that
  # holds its source (+source+), and for one of Outfit's ruby which of
  # LgplSection's texts says what its license asks (+text+).
  class Library < Data.define(:name, :license, :held, :source, :text); end

  # The two runtimes a platform with an LGPL library has.
  RUNTIMES = %w[default opt-in].freeze

  # Whether the page names the files +component+ owns on +platform+: an
  # LGPL library's, whose obligations name them, and Fledge's own, on
  # the platform the page names them from (OWN_FILES).
  def self.files?(platform, component)
    !opt_in_only?(component) && (lgpl?(component) || embedded?(platform, component))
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

  # Whether +component+ is an LGPL library, whose obligations the page
  # states, and not its published source.
  def self.lgpl?(component)
    component.kind != "source" && component.license.include?("LGPL")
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
  # sentence: Cutter's version commit rewrites that sentence alone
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
    <<~HEADER + YAML.dump(@findings.transform_values(&:to_h))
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
      lgpl_section(reports),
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
        first_party: component.first_party, source: component.source, tool_only: component.tool_only)
    end
    corrections = @map.fetch("gems", {})
    gems = found.gems.group_by { |name, declared| corrections.fetch(name, {}).fetch("license", declared) }
    _sources, libraries = components.partition { |component| component.kind == "source" }
    optin = all.select { |component| LicensingPage.opt_in_only?(component) && LicensingPage.lgpl?(component) && component.source_in_runtime.empty? }
    Summary.new(components: components.map(&row), gems: gems.transform_values { |list| list.map(&:first).sort }.sort.to_h,
      lgpl: libraries.select { |component| LicensingPage.lgpl?(component) }.map(&row),
      optin_lgpl: optin.map { |component| Row.new(name: component.name, version: component.version, license: component.license, ships: component.ships, files: [], embedded: [], first_party: false, source: component.source, tool_only: nil) })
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

      # What Ships Inside an App Built with Fledge, and What Its Licenses Ask of You

      This page lists, for Fledge #{@version}, every third-party component of the runtime that `fledge build` copies into an app on each platform, the license it is under, and what that license asks of you when you give the app to other people. Where a version or a file's name below says VERSION, it is that version of Fledge. Your app's own gems are yours, not Fledge's, and [their section](#your-apps-own-gems) says what Fledge does with them. Fledge's CI writes it from the same license audit that every runtime must pass before it is published, so it lists what the runtimes hold, not what someone remembered.

      It states facts and cites the sections of each license they come from. It is not legal advice, and it makes no claim about what any license requires of you in your situation: ask your own lawyer.

      Each app carries the same facts in `notices/NOTICES.txt` (each component, its license, and the full text of every license) and `notices/sbom.spdx.json` (an SPDX 2.3 software bill of materials listing every file with its checksums and what each compiled file links). The ruby is Outfit's on every platform, and Outfit's own `notices/outfit/NOTICES.txt` and `notices/outfit/sbom.spdx.json` say the same of it, so Fledge's two list what Fledge adds to it. Each [release](#{RELEASES}) publishes Fledge's two for every platform, beside the runtime they describe, as `fledge-runtime-VERSION-PLATFORM-NOTICES.txt` and `fledge-runtime-VERSION-PLATFORM.spdx.json`, and includes this page as `fledge-VERSION-licensing.md`, written from the runtimes it includes.

      Each platform's section lists its default runtime's components. A project chooses a platform's [opt-in runtime](fledge-kdl.md#opt-in-components) with `accept-additional-license-obligations { opt-in-components }`; that page's table lists the components each opt-in runtime contains that ask more than a notice, and an opt-in runtime's files in the release have `-optin` after the platform's name.
    HEADER
  end

  private def everywhere(reports)
    ours = reports.fetch("x86_64-linux").components.find(&:first_party) or raise "no runtime holds Fledge's own files"
    <<~EVERYWHERE
      ## On every platform

      **Your own code stays yours.** Nothing in a runtime asks for your app's source code or object files. The GPL appears in a runtime only with an exception that lifts its terms from programs compiled with the code (GCC's runtime library exception, LLVM's exception, Bison's exception) or beside another license you may take instead (Perl's Artistic License, for Ruby's `win32/win32.c`, or the LGPL). The LGPL appears only in an opt-in runtime: as a separate shared library, linked into a program that is not Fledge's own (AppImage's runtime, in an opt-in Linux app's AppImage), or as glibc's start code in the launcher and `bin/ruby` of an ARM64 Linux app on the opt-in runtime, which comes with the source of both programs, so that anyone can link them again. Fledge's audit applies [Outfit's licensing rulings](https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md) to what Fledge adds (`runtime/licenses.yml`): a default runtime holds only what Outfit rules "both", an opt-in runtime may hold what it rules "opt-in only" with its source, and a license Outfit hasn't ruled on is in neither, so the audit fails the build of any runtime that holds anything else.

      **Keep the notices.** The permissive licenses below ask that copies of the software keep their copyright notices and license texts: MIT asks that "the above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software"; BSD-2-Clause and BSD-3-Clause ask that a redistribution in binary form "reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution"; Apache-2.0, section 4, asks for a copy of the license and the attribution notices; Ruby is under Ruby's license or, at your choice, BSD-2-Clause. The app's `notices/NOTICES.txt` holds them, and `notices/outfit/NOTICES.txt` holds those of Outfit's ruby; ship the app's folder with its `notices/` folder in it.

      #{certificates}

      **A windowed app's installers** hold the app, its `notices/` with them, and on Windows and Linux more of the runtime's components, which its section lists as shipping in `tools/`: a Windows app's setup program is made of NSIS's stub and plug-ins (the zlib license, which asks nothing of a binary) and compressed with NSIS's bzip2 module (the bzip2 license, which asks nothing of a binary) when the app is built on a default runtime, or with NSIS's LZMA module when it is built on an opt-in runtime. The LZMA module is under the Common Public License 1.0, which Outfit rules "opt-in only", so an app on a default runtime contains none of NSIS but its stub and plug-ins: the `makensis` that makes the setup program holds LZMA's compressor whichever module the setup program uses, and `fledge build` leaves it out of a default app. Where an app does contain LZMA's module, the license's section 3 asks that a program distributed in object code say that its source is available and how to get it, and Fledge does both, putting NSIS's source in the app's `notices/sources/nsis/`, which the setup program installs with the app, and saying so in the app's `notices/NOTICES.txt`. The release also publishes NSIS's source beside each Windows runtime, a default runtime's too, whose archive holds the `makensis` that `fledge build` runs, as #{nsis_sources}. Each source bundle has `lgpl-sources` in its name, but NSIS is under `Zlib AND bzip2-1.0.6 AND CPL-1.0`, not the LGPL. An opt-in Linux app's AppImage begins with AppImage's runtime (MIT), which only the opt-in runtime contains and Fledge builds from AppImage's source, with libfuse (LGPL-2.1, as [below](#libraries-under-the-lgpl) says), squashfuse (BSD-2-Clause), zstd (BSD-3-Clause), zlib, mimalloc, and musl (MIT) linked in. A macOS app's disk image holds nothing but the app. Each installer's notices are the app's `notices/`, which it holds: `NOTICES.txt`, and the sources in `notices/sources/` of an app on an opt-in runtime.

      **Fledge's own files** in an app are #{own_files(ours)}. Fledge's code in them is Fledge's work, copyright 2026 setdef, under the MIT License, which asks only that its copyright notice and permission notice be included in all copies; `notices/NOTICES.txt` names those files and carries Fledge's license text, so keeping `notices/` meets it.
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

      For a phone, `fledge ios project` and `fledge android project` write a project that you build into the app ([Build for iPhone and Android](../how-to/phones.md)). The app links Fledge's library, `FledgeRuby.xcframework` on iOS and `FledgeRuby.aar` on Android, which holds #{ours.name.sub(/,.*/, '')} and links Ruby's library, [Outfit](https://github.com/outfit-rb)'s `OutfittedRuby.xcframework` on iOS and `OutfittedRuby.aar` on Android; it carries Ruby's default and bundled gems, and the CA certificates as files, in its bundle's `fledge/` folder on iOS and in its asset `fledge.zip` on Android; and the project's `fledge/notices/` goes into the app with them, so the app carries `NOTICES.txt` and the SBOM as a desktop app does, with Outfit's notices and SBOM for its ruby in `notices/outfit/`. Where this page gives a file of a phone's app, `Frameworks/` is in the iOS app's bundle, `lib/arm64-v8a/` and `lib/x86_64/` are in the Android app's APK, and `notices/` is in that `fledge/` folder or that `fledge.zip`. Each phone's section below lists what Fledge adds to Outfit's ruby, which asks only that you keep the notices, and says which libraries under the LGPL each of the phone's runtimes contains.

      **Fledge's own code** in a phone's app is #{ours.name.sub(/,.*/, '')}, compiled into Fledge's library, and the host app in the project's template, `Host/main.m` on iOS and `MainActivity.java` on Android, which you compile into the app and may change. Both are Fledge's work under the MIT License, as the desktop launcher is, and ask only that you keep the notices. The project's Gradle wrapper (`gradlew` and `gradle/wrapper/`, Gradle's, under Apache-2.0) builds the app and is not part of it.
    PHONES
  end

  # What the page says of an app's own gems: that they, and their
  # licenses, are the developer's,
  # and where their own notices are in the app.
  private def app_gems
    <<~GEMS
      ## Your app's own gems

      Fledge takes no position on the licenses of the gems your app depends on. Which gems your app uses, and what their licenses ask of you, are your choice and your responsibility, as they are however else you ship a Ruby app. `fledge build` ships every gem your app gets from `Gemfile.lock` for each platform ([Which gems ship](../how-to/gem-sources.md#which-gems-ship)), whatever its license, whether or not it declares one, and whatever its compiled files hold. Everything else on this page, the policy and the obligations alike, is about what Fledge itself puts into your app: its runtime.

      Each gem ships as RubyGems or Bundler installs it, with all of its own files, its license files among them, in the app's gem folder (in `lib/ruby/gems/`, or `ruby\\lib\\ruby\\gems\\` on Windows, the folder named for its Ruby's library, such as `4.1.0+5`), and its specification, which declares its license, in that folder's `specifications/`. Fledge writes no notices of its own for your gems: `bundle licenses` lists the license each one's specification declares, and each gem's own notices say what it asks of you. `fledge build` refuses a gem only when it would not run where the app goes: one with an extension that does not compile, one whose `required_ruby_version` excludes the runtime's Ruby, or one whose compiled files need a library that neither the operating system, nor the runtime, nor the gem itself provides.
    GEMS
  end

  private def section(platform, summary)
    rows = summary.components.map do |row|
      "| #{cell(row.name)} | #{cell(row.version)} | `#{cell(row.license)}` | #{cell(row.ships)} |"
    end
    gems = summary.gems.map { |license, names| "- `#{cell(license)}`: #{names.join(', ')}" }
    obligations = libraries(platform, summary).values.all?(&:empty?) ? "Nothing beyond keeping the notices: no LGPL library ships on this platform." : obligation(platform, summary)
    <<~SECTION
      ## #{TITLES.fetch(platform)}

      #{outfit_note}| Component | Version | License | How it ships |
      |---|---|---|---|
      #{rows.join("\n")}

      Its #{summary.gems.values.sum(&:size)} default and bundled gems, the ones its Ruby installs, by the license Outfit's software bill of materials, `notices/outfit/sbom.spdx.json`, gives each:

      #{gems.join("\n")}

      **What you must do on this platform:** #{obligations}
    SECTION
  end

  # The paragraph about the CA certificates, which come inside Outfit's
  # ruby, the Common CA Database's roots under CDLA-Permissive-2.0, as
  # Outfit's SBOM lists them.
  private def certificates
    "**The CA certificates** (`cert.pem`) ship as files, inside Outfit's ruby, as the Common CA Database's root certificates that Mozilla " \
      "trusts for TLS, under CDLA-Permissive-2.0, whose section 2.1 asks that whoever shares the certificates make the text of the " \
      "agreement available with them; `notices/outfit/NOTICES.txt` holds that text."
  end

  # What of the platform's section is Outfit's to say (ADR 110): Outfit's
  # license audit lists that ruby's components, and the table lists what
  # Fledge adds to it.
  private def outfit_note
    "The ruby in this platform's runtimes is [Outfit](https://github.com/outfit-rb)'s, and Outfit's notices and SBOM, which an app contains " \
      "in `notices/outfit/`, list that ruby's components. The table lists what Fledge adds to the ruby.\n\n"
  end

  private def obligation(platform, summary)
    "keep the notices, and meet the LGPL for the libraries of the runtime your app is built on, as [below](#libraries-under-the-lgpl) says. " \
      "#{contents(libraries(platform, summary))} The source is in the app, in the folders [the table below](#libraries-under-the-lgpl) lists for each runtime." \
      "#{published_by_fledge(platform, summary)}#{published_by_outfit(platform)}"
  end

  # Where Fledge's release publishes the source of the LGPL code that
  # Fledge adds to the platform's runtimes, as a sentence, or none.
  private def published_by_fledge(platform, summary)
    return "" if summary.lgpl.empty? && summary.optin_lgpl.empty?

    bundles = RUNTIMES.filter_map do |runtime|
      opt_in = runtime == "opt-in"
      next if LicenseAudit::SourceBundle.new(platform:, opt_in:).components.empty?

      "`#{LicenseAudit::Notices.source_bundle(NAMED, platform, opt_in:)}` for the #{runtime} runtime"
    end
    " Fledge's release publishes what is in `#{LicenseAudit::SourceBundle::FOLDER}/` as #{bundles.join(' and ')}."
  end

  private def published_by_outfit(platform)
    return "" if @findings.fetch(platform).outfit.values.all?(&:empty?)

    " Outfit's release publishes the source of what its ruby holds."
  end

  # Which of a platform's runtimes contains which LGPL library, as a
  # sentence.
  private def contents(runtimes)
    listed = runtimes.transform_values { |libraries| libraries.empty? ? "none" : libraries.map { |library| "#{library.name} (#{library.held})" }.then { |names| Fledge::Config::Node.sentence(names) } }
    return "Both of its runtimes contain #{listed['default']}." if listed["default"] == listed["opt-in"]

    "The default runtime contains #{listed['default']}; the opt-in runtime contains #{listed['opt-in']}."
  end

  # The LGPL libraries of each of +platform+'s runtimes, by runtime: what
  # its audit found in the default runtime, and for a ruby that is Outfit's
  # the libraries of Outfit's ruby for that runtime, which Fledge's audit
  # leaves to Outfit's (runtime/licenses.yml's outfit_lgpl). The copyleft
  # runtime has all of the default runtime's.
  private def libraries(platform, summary)
    library = lambda do |row|
      Library.new(name: row.name.sub(/,.*/, ""), license: row.license, source: "#{LicenseAudit::SourceBundle::FOLDER}/#{row.source}/",
        held: row.files.empty? ? "linked into AppImage's runtime" : row.files.map { |file| "`#{file}`" }.join(", "), text: nil)
    end
    found = summary.lgpl.map(&library)
    { "default" => found + outfit_libraries(platform, "default"), "opt-in" => found + summary.optin_lgpl.map(&library) + outfit_libraries(platform, "optin") }
  end

  # The libraries of Outfit's ruby for +platform+'s +ruby+, default or
  # optin, as the runtime holds them, with what runtime/licenses.yml's
  # outfit_lgpl says more of each. Raises when that names a component the
  # ruby lacks, or the page has no text for one.
  private def outfit_libraries(platform, ruby)
    more = @map.dig("outfit_lgpl", platform, ruby).to_h
    held = @findings.fetch(platform).outfit.fetch(ruby)
    unknown = more.keys - held.map { |component| component.fetch("id") }
    raise stale("records no component #{unknown.first} on #{platform}, which runtime/licenses.yml's outfit_lgpl names") unless unknown.empty?

    held.map { |component| outfit_library(platform, component, more.fetch(component.fetch("id"), {}).fetch("held_in", [])) }
  end

  private def outfit_library(platform, component, more)
    id, name, license, files = component.values_at("id", "name", "license", "files")
    text = LgplSection.text_for(id, license, files) or
      raise "Fledge has no text for what #{license} asks of an app's developer, which #{name} on #{platform} is under: write it in tasks/licensing_page/lgpl_section.rb"
    Library.new(name:, license:, held: Fledge::Config::Node.sentence((more + files).map { |file| "`#{file}`" }), source: component.fetch("source"), text:)
  end

  # The section on each choice of accept-additional-license-obligations,
  # the one node of fledge.kdl that holds what adds to what a developer
  # owes (ADR 111): what the choice puts in an app, and who answers for it.
  private def choices(reports)
    <<~CHOICES
      ## What each choice of `accept-additional-license-obligations` adds

      Whatever is in an app and asks more of you than keeping a notice is there only because your project chose it in the `accept-additional-license-obligations` node of `fledge.kdl`, and you answer for it. [The node's reference](fledge-kdl.md#accept-additional-license-obligations) says how to write each choice. A project that writes none gets an app that contains, of what Fledge adds, only what Outfit rules "both" in its [licensing rulings](https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md), which asks you for the app's notices and nothing else.

      ### `opt-in-components`

      **What it puts in an app:** the opt-in runtime of the app's platform, in place of the default one, and whatever Fledge adds only with it. #{opt_in_components(reports)}

      **Who answers for it:** you, for each component the runtime contains. Fledge puts each component's license and source in the app's `notices/` folder, and does the parts [the section on the LGPL](#libraries-under-the-lgpl) marks as Fledge's; the rest, such as your app's terms and where it shows its notices, only you can do.

      ### `libraries`

      **What it puts in an app:** each library file you list, copied from your computer into a macOS app's `lib/shipped` folder, such as Homebrew's SDL for a gem that links it. Fledge doesn't know the license of a library, and the build says that its license is yours to check.

      **Who answers for it:** you, for each library: you distribute it with your app, so you need the right to, and you meet its license.

      ### `visual-c-runtime`

      **What it puts in an app:** Microsoft's Visual C++ DLLs (`vcruntime140.dll`, `msvcp140.dll`, and the rest), copied from your computer's System32 into a Windows app, for a gem's DLL that needs them. Having the setup program download them from Microsoft instead (`windows { visual-c-runtime central }`) puts none of them in the app.

      **Who answers for it:** you. Microsoft allows copying them only to a licensed Visual Studio user, and the build says that their license is yours to check.
    CHOICES
  end

  # What the opt-in runtime of each platform contains that
  # its default runtime doesn't and that asks more than a notice, as
  # sentences, and which platforms' opt-in runtimes contain none.
  private def opt_in_components(reports)
    held = reports.to_h do |platform, summary|
      runtimes = libraries(platform, summary)
      added = runtimes.fetch("opt-in") - runtimes.fetch("default")
      tools = summary.components.select(&:tool_only).map { |row| "#{row.name.sub(/,.*/, '')} (#{row.license})" }
      [platform, added.map { |library| "#{library.name} (#{library.license})" } + tools]
    end
    sentences = held.reject { |_platform, names| names.empty? }.map do |platform, names|
      "On #{TITLES.fetch(platform)}: #{Fledge::Config::Node.sentence(names)}."
    end
    [*sentences, bare_opt_in_runtimes(held.select { |_platform, names| names.empty? }.keys)].compact.join(" ")
  end

  # The platforms whose opt-in runtime contains no component that asks
  # more than a notice, as a sentence.
  private def bare_opt_in_runtimes(platforms)
    return if platforms.empty?

    "The opt-in runtime of #{Fledge::Config::Node.sentence(platforms.map { |platform| TITLES.fetch(platform) })} contains no component that asks more than a notice, " \
      "so choosing it there changes what an app contains by its notices alone, and the build says so."
  end

  private def lgpl_section(reports)
    held = reports.to_h { |platform, summary| [platform, libraries(platform, summary).values.flatten] }
    LgplSection.new(library_rows(reports), held.values.flatten, phones: held.values_at(*Fledge::MobilePlatform.names).any?(&:any?)).text
  end

  # The table's rows: each library of each runtime of each platform that
  # has one.
  private def library_rows(reports)
    reports.flat_map do |platform, summary|
      libraries(platform, summary).flat_map do |runtime, list|
        list.map do |library|
          "| #{TITLES.fetch(platform)} | #{runtime} | #{library.name} | `#{library.license}` | #{library.held} | `#{library.source}` |"
        end
      end
    end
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
