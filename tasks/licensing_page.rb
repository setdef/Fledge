# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "license_audit"
require_relative "../lib/fledge/platform"
require_relative "../lib/fledge/mobile_platform"
require_relative "../lib/fledge/archive"
require_relative "../lib/fledge/config/node"
require_relative "../lib/fledge/version"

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
# components a runtime lacks, the few files the page names, and the
# runtime's gems. So the page is written from runtime/audited.yml and the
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
# RUNTIMES_DIR holds one fledge-runtime-VERSION-PLATFORM.tar.gz for each
# platform; their contents, not their version, decide the page (a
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
  # license each gem's specification declares, by the gem's name (+gems+).
  class Findings < Data.define(:prefix, :abi, :absent, :files, :embedded, :gems)
    # The findings of +report+, the audit +audit+ made of +platform+'s
    # tree.
    def self.of(platform, audit, report)
      present = report.present.map(&:id)
      held, lacked = report.components.reject(&:gem_dir).partition { |component| present.include?(component.id) }
      named = held.select { |component| LicensingPage.files?(platform, component) }
      own = held.select { |component| LicensingPage.embedded?(platform, component) }
      new(prefix: audit.prefix, abi: audit.abi, absent: lacked.map(&:id), files: named.to_h { |component| [component.id, report.owned(component)] },
        embedded: own.to_h { |component| [component.id, report.embedded_in(component)] },
        gems: LicenseAudit::Inventory.new(audit).declared_licenses.sort.to_h)
    end

    # The findings runtime/audited.yml records as +entry+.
    def self.from_h(entry)
      new(prefix: entry.fetch("prefix"), abi: entry.fetch("abi"), absent: entry.fetch("absent"), files: entry.fetch("files"),
        embedded: entry.fetch("embedded"), gems: entry.fetch("gems"))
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
      { "prefix" => prefix, "abi" => abi, "absent" => absent, "files" => files, "embedded" => embedded, "gems" => gems }
    end
  end

  # What the page needs of a platform: its components but gems, its
  # gems' names by license, and its LGPL libraries.
  # +lgpl+ is those the platform's default runtime holds, and +optin_lgpl+
  # those that only its opt-in runtime does (LicensingPage.opt_in_only?),
  # which no default runtime's audit can find. A library whose source is
  # in the runtime in folders the map names (source_in_runtime) is a row
  # of runtime/licenses.yml's outfit_lgpl instead.
  class Summary < Data.define(:components, :gems, :lgpl, :optin_lgpl); end

  # A component, as the page shows it. +source+ is the pin of its
  # published source, which a runtime keeps in notices/sources/.
  class Row < Data.define(:name, :version, :license, :ships, :files, :embedded, :first_party, :source, :tool_only); end

  # An LGPL library in one of a platform's runtimes: its name, its
  # license, where the app holds it (+held+), and the folder of the app
  # that holds its source (+source+).
  class Library < Data.define(:name, :license, :held, :source); end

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

  # The findings of each platform's runtime archive in +runtimes+, by
  # platform, of every platform or those of +platforms+, by the pins of
  # +sources+. Raises when a runtime breaks Outfit's licensing rulings.
  def self.audit(runtimes, version: Fledge::VERSION, platforms: PLATFORMS, sources: LicenseAudit::SOURCES)
    platforms.to_h do |platform|
      archives = Dir.glob(File.join(runtimes, "fledge-runtime-*-#{platform}.tar.gz"))
      raise "#{runtimes} holds no single runtime for #{platform}: #{archives}" unless archives.size == 1

      Dir.mktmpdir("licensing-#{platform}") do |directory|
        Fledge::Archive.unpack(archives.first.to_s, into: directory)
        tree = Dir.glob(File.join(directory, "fledge-runtime-*")).first or raise "#{archives.first} holds no runtime folder"
        audit = LicenseAudit.new(platform:, tree:, fledge: version, sources:)
        report = audit.call
        raise "the #{platform} runtime breaks Outfit's licensing rulings: #{report.violations.first}" unless report.violations.empty?

        [platform, Findings.of(platform, audit, report)]
      end
    end
  end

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
      lgpl(reports),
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

      **Your own code stays yours.** Nothing in a runtime asks for your app's source code or object files. The GPL appears in a runtime only with an exception that lifts its terms from programs compiled with the code (GCC's runtime library exception, LLVM's exception, Bison's exception) or beside a permissive license you may take instead (Perl's Artistic License, for Ruby's `win32/win32.c`). The LGPL appears only in an opt-in runtime: as a separate shared library, linked into a program that is not Fledge's own (AppImage's runtime, in an opt-in Linux app's AppImage), or as glibc's start code in the launcher and `bin/ruby` of an ARM64 Linux app on the opt-in runtime, which comes with the source of both programs, so that anyone can link them again. Fledge's audit applies [Outfit's licensing rulings](https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md) to what Fledge adds (`runtime/licenses.yml`): a default runtime holds only what Outfit rules "both", an opt-in runtime may hold what it rules "opt-in only" with its source, and a license Outfit hasn't ruled on is in neither, so the audit fails the build of any runtime that holds anything else.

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

      For a phone, `fledge ios project` and `fledge android project` write a project that you build into the app ([Build for iPhone and Android](../how-to/phones.md)). The app links Fledge's library, `FledgeRuby.xcframework` on iOS and `FledgeRuby.aar` on Android, which holds #{ours.name.sub(/,.*/, '')} and links Ruby's library, [Outfit](https://github.com/outfit-rb)'s `OutfittedRuby.xcframework` on iOS and `OutfittedRuby.aar` on Android; it carries Ruby's default and bundled gems, and the CA certificates as files, in its bundle's `fledge/` folder on iOS and in its asset `fledge.zip` on Android; and the project's `fledge/notices/` goes into the app with them, so the app carries `NOTICES.txt` and the SBOM as a desktop app does, with Outfit's notices and SBOM for its ruby in `notices/outfit/`. Each phone's section below lists what Fledge adds to Outfit's ruby. None is under the LGPL, so keeping the notices is all they ask of you.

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

      Its #{summary.gems.values.sum(&:size)} default and bundled gems, the ones its Ruby installs, by the license each one's specification declares (or `runtime/licenses.yml` corrects):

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
    runtimes = libraries(platform, summary)
    bundles = RUNTIMES.filter_map do |runtime|
      opt_in = runtime == "opt-in"
      next if LicenseAudit::SourceBundle.new(platform:, opt_in:).components.empty?

      "`#{LicenseAudit::Notices.source_bundle(NAMED, platform, opt_in:)}` for the #{runtime} runtime"
    end
    "keep the notices, and meet the LGPL for the libraries of the runtime your app is built on, as [below](#libraries-under-the-lgpl) says. " \
      "#{contents(runtimes)} The source is in the app, in the folders [the table below](#libraries-under-the-lgpl) lists for each runtime, " \
      "and Fledge's release publishes what is in `#{LicenseAudit::SourceBundle::FOLDER}/` as #{bundles.join(' and ')}."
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
        held: row.files.empty? ? "linked into AppImage's runtime" : row.files.map { |file| "`#{file}`" }.join(", "))
    end
    found = summary.lgpl.map(&library)
    outfit = outfit_libraries(platform)
    { "default" => found + outfit.fetch("default"), "opt-in" => found + summary.optin_lgpl.map(&library) + outfit.fetch("optin") }
  end

  # The libraries of each of Outfit's rubies for +platform+, by ruby, as
  # the runtime holds them.
  private def outfit_libraries(platform)
    none = { "default" => [], "optin" => [] }
    @map.fetch("outfit_lgpl", {}).fetch(platform, none).transform_values do |entries|
      entries.map do |entry|
        held = entry.fetch("held_in", [entry.fetch("file")])
        Library.new(name: entry.fetch("name"), license: entry.fetch("license"), held: Fledge::Config::Node.sentence(held.map { |file| "`#{file}`" }),
          source: LicenseAudit::OutfitRuby.app_path(entry.fetch("source")))
      end
    end
  end

  private def lgpl(reports)
    <<~LGPL
      ## Libraries under the LGPL

      Three parts of a Linux app's runtime are under the GNU Lesser General Public License: libxcrypt, as `lib/libcrypt.so.2` in a Linux app whose runtime contains it, its own shared library, which the app loads when it starts, and which CI proves can be replaced with another build each time it builds that runtime (`ci.yml`'s step Replace libcrypt); glibc's start code, in the programs of an ARM64 app on the opt-in runtime; and libfuse, linked into AppImage's runtime, the program at the front of an opt-in Linux app's AppImage, which mounts the app's files and starts the app, never into the app itself. A platform has a default runtime and an opt-in runtime ([accept-additional-license-obligations](fledge-kdl.md#accept-additional-license-obligations)), and a project builds on one of them. For each platform and each of its runtimes, this table says which libraries the runtime contains, where the app holds each, and the folder of the app that holds its source:

      | Platform | Runtime | Library | License | Where the app holds it | Source in the app |
      |---|---|---|---|---|---|
      #{library_rows(reports).join("\n")}

      The LGPL asks nothing of your app's own source or object files used either way. It does ask the following of whoever gives the app to others. Fledge does the parts marked as Fledge's; the rest are yours.

      ### libxcrypt (LGPL-2.1-or-later)

      - A prominent notice that the library is used in the app and that it and its use are covered by the LGPL, and a copy of the license (LGPL-2.1, section 6). Fledge's `notices/NOTICES.txt` does this.
      - If your app displays copyright notices while it runs, include the library's among them, with a reference to the license (section 6).
      - Use a suitable shared library mechanism, so that a modified, interface-compatible version the user installs works (section 6(b)). Fledge's layout does this: leave `lib/libcrypt.so.2` a separate file.
      - Make the library's source available, in one of the ways section 6 lists: accompany the app with it (6(a)), offer access to it from the same place you offer the app (6(d)), or include a written offer, valid for at least three years, to give it (6(c)). Fledge puts the exact source, and how its copy was built, into every app whose runtime contains the library, in the folder the table above gives for the runtime, so an app that keeps its `notices/` folder is accompanied by the source wherever it goes, as section 6(a) describes, whatever becomes of any server. On Linux the library is in Outfit's ruby, so its source is in the folder where the runtime keeps Outfit's notices, which the table gives, and Outfit's release publishes it as well. Because the license is "or later", you may instead take LGPL-3.0's terms, which convey source by GNU GPL version 3, section 6; its section 6(d) allows the source to be "on a different server (operated by you or a third party)" with "clear directions next to the object code", while you "remain obligated to ensure that it is available for as long as needed".
      - Your app's terms must permit modification of the work for the customer's own use and reverse engineering for debugging such modifications (section 6, first paragraph). This falls on your license agreement, if your app has one.

      ### glibc's start code (LGPL-2.1-or-later), in an ARM64 Linux app on the opt-in runtime

      Every Linux program contains a few instructions of the glibc it was linked against, which run before the program does. The programs of the opt-in runtime for ARM64, your app's launcher and `bin/ruby`, contain glibc 2.28's, so that the app runs on glibc 2.28. That code has no exception for linking on ARM64. The default runtime contains glibc 2.39's, whose exception lets anyone link it into a program and distribute the program without conditions from it, so this section doesn't concern an app on the default runtime, or on x86-64.

      - A prominent notice, and a copy of the license (LGPL-2.1, section 6). Outfit's `notices/outfit/NOTICES.txt`, which the app contains, does this for its ruby, whose `bin/ruby` Fledge replaces with one linked against glibc 2.28 too.
      - If your app displays copyright notices while it runs, include glibc's among them, with a reference to the license (section 6).
      - The library's source, and the program linked with it as source or object code, so that whoever receives the app can link the program again with a modified library (section 6(a)). The app contains the source of AlmaLinux 8's glibc 2.28, in the folder the table above gives. It contains the source of the launcher and `bin/ruby` too, in `notices/sources/fledge-programs/` (Fledge's, under the MIT License, and Ruby's `main.c`), with `BUILD.txt`, which says how to link them again with another glibc.
      - Your app's terms must permit modification of the work for the customer's own use and reverse engineering for debugging such modifications (section 6, first paragraph), as for libxcrypt.

      ### libfuse (LGPL-2.1-only), in an opt-in Linux app's AppImage

      libfuse is linked into AppImage's runtime (MIT), a program of its own that is not your app and not Fledge's launcher; the app inside the AppImage is started by it, and links nothing of libfuse. The LGPL's terms for a work linked with the library apply to that runtime, and Fledge meets the ones that ask for source:

      - A prominent notice that the library is used and is covered by the LGPL, and a copy of the license (LGPL-2.1, section 6). Fledge's `notices/NOTICES.txt`, which the AppImage holds, does this, and so does the runtime's own `--appimage-help`.
      - The complete machine-readable source of the library, and of the runtime it is linked into, so that whoever receives the AppImage can modify libfuse and relink the runtime with it (section 6(a)). Fledge puts both into every app built on a Linux opt-in runtime, and so into its AppImage, in `notices/sources/appimage-runtime/` (AppImage's runtime at the commit Fledge built it from, with its build scripts and its patch to libfuse, and how Fledge built it) and `notices/sources/libfuse/` (libfuse's release), which is section 6(a)'s way, and publishes the same folders in `fledge-runtime-VERSION-PLATFORM-optin-lgpl-sources.tar.gz` beside each Linux platform's opt-in runtime.
      - Terms that permit modification of the runtime for the customer's own use and reverse engineering for debugging such modifications (section 6, first paragraph) concern the runtime, which is MIT and permits both; your app's own terms need say nothing of it.
    LGPL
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
      libraries = libraries(platform, summary)
      added = libraries.fetch("opt-in") - libraries.fetch("default")
      tools = summary.components.select(&:tool_only).map { |row| "#{row.name.sub(/,.*/, '')} (#{row.license})" }
      [platform, added.map { |library| "#{library.name} (#{library.license})" } + tools]
    end
    sentences = held.reject { |_platform, names| names.empty? }.map do |platform, names|
      "On #{TITLES.fetch(platform)}: #{Fledge::Config::Node.sentence(names)}."
    end
    (sentences + [bare_opt_in_runtimes(held.select { |_platform, names| names.empty? }.keys)]).join(" ")
  end

  # The platforms whose opt-in runtime contains no component that asks
  # more than a notice, as a sentence.
  private def bare_opt_in_runtimes(platforms)
    return if platforms.empty?

    "The opt-in runtime of #{Fledge::Config::Node.sentence(platforms.map { |platform| TITLES.fetch(platform) })} contains no component that asks more than a notice, " \
      "so choosing it there changes what an app contains by its notices alone, and the build says so."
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
