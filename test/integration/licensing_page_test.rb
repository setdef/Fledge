# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/binaries"
require_relative "../support/ca_bundles"
require_relative "../support/ruby_source_pin"
require_relative "../../tasks/licensing_page"

# The licensing page from runtime archives for all nine platforms, small
# but made of real (minimal) ELF, Mach-O, and PE files, which the real
# license audit checks against the real runtime/licenses.yml. CI runs
# the page against the nine real runtimes and fails when
# docs/reference/licensing.md differs.
class LicensingPageFromRuntimesTest < Minitest::Test
  # The Rust that compiled the YJIT of jdx/ruby's macOS and glibc Linux
  # builds, and the Rust that compiles YJIT and ZJIT in Fledge's own
  # (runtime/sources.yml's ruby-build), each by the path its standard
  # library's code holds.
  JDX_RUST = "/rustc/db9d1b20bba1968c1ec1fc49616d4742c1725b4b/"
  FLEDGE_RUST = "/rustc/58cf8f9c35b355199727627d07ae34a4e2846d67/"

  # Whether runtime/sources.yml has +platform+ build its Ruby (build:
  # fledge) rather than take jdx/ruby's.
  def fledge?(platform)
    YAML.safe_load_file(LicenseAudit::SOURCES).dig("ruby", "platforms", platform, "build") == "fledge"
  end

  # The Rust and the CA bundle a macOS or glibc Linux runtime holds, by
  # whose Ruby its pin takes.
  def rust(platform) = fledge?(platform) ? FLEDGE_RUST : JDX_RUST

  def certificates(platform) = fledge?(platform) ? CaBundles.curl : CaBundles.jdx

  # A macOS runtime's launcher or bin/ruby, with +more+ in it.
  def darwin_binary(more)
    Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], payload: "#{RubySourcePin.revision} #{rust('arm64-darwin')}#{more}")
  end

  # The revision of Ruby's master the musl runtimes' Ruby is built from,
  # which the license audit looks for in their programs.
  MUSL_REVISION = YAML.safe_load_file(LicenseAudit::MAP).fetch("components").find { |entry| entry.fetch("id") == "ruby-musl" }
    .fetch("embedded").first.fetch("evidence")

  def runtime(directory, platform, files)
    top = "fledge-runtime-0.0.0-#{platform}"
    FakeRuntime.pack(File.join(directory, "#{top}.tar.gz"), top, files.map { |path, bytes| Fledge::Entry.file(path, bytes) })
  end

  def gemspec(name, version, licenses)
    Gem::Specification.new do |gem|
      gem.name = name
      gem.version = version
      gem.summary = name
      gem.authors = ["someone"]
      gem.licenses = licenses
    end.to_ruby
  end

  # A macOS or Linux runtime: its launcher, and its bin/ruby, which is
  # Ruby's main.c with Fledge's code compiled in, so the same
  # binary with the string runtime/licenses.yml looks for.
  def unix(binary, certificates = CaBundles.jdx)
    {
      "launcher" => binary.call(""),
      "bin/ruby" => binary.call(" ruby: could not run "),
      "lib/ruby/4.0.0/rubygems/defaults/operating_system.rb" => "# Fledge's RubyGems defaults for a built app.\n",
      "lib/ruby/4.0.0/set.rb" => "class Set; end\n",
      "libexec/cert.pem" => certificates,
      "lib/ruby/gems/4.0.0/specifications/csv-3.3.5.gemspec" => gemspec("csv", "3.3.5", %w[Ruby BSD-2-Clause]),
      "lib/ruby/gems/4.0.0/gems/csv-3.3.5/LICENSE.txt" => "Ruby or BSD-2-Clause\n",
      "lib/ruby/gems/4.0.0/specifications/rake-13.3.1.gemspec" => gemspec("rake", "13.3.1", %w[MIT]),
      "lib/ruby/gems/4.0.0/gems/rake-13.3.1/MIT-LICENSE" => "MIT\n",
    }
  end

  def page
    TestReaders.need(self, :elf, :macho, :pe)
    Dir.mktmpdir do |directory|
      runtime(directory, "arm64-darwin", unix(method(:darwin_binary), certificates("arm64-darwin")))
      %w[x86_64-linux aarch64-linux].each do |platform|
        elf = -> (more) { Binaries.elf(needed: %w[libcrypt.so.2 libc.so.6], payload: "#{RubySourcePin.revision} #{rust(platform)} GCC: (#{more}") }
        runtime(directory, platform, unix(elf, certificates(platform)).merge(
          "lib/libcrypt.so.2" => Binaries.elf(needed: %w[libc.so.6], payload: "XCRYPT_4.4\0yescrypt-ROMhash"),
          "notices/sources/libxcrypt/libxcrypt-4.5.2.tar.xz" => "pretend libxcrypt",
          "notices/sources/libxcrypt/BUILD.txt" => "how it was built\n"
        ))
      end
      %w[x86_64-linux-musl aarch64-linux-musl].each do |platform|
        runtime(directory, platform, unix(lambda do |more|
          Binaries.elf(needed: %w[libc.so], payload: "#{MUSL_REVISION} /rustc/31fca3adb283cc9dfd56b49cdee9a96eb9c96ffd/ GCC: (Alpine 15.2.0) 15.2.0#{more}")
        end, CaBundles.curl))
      end
      %w[x64-mingw-ucrt aarch64-mingw-ucrt].each do |platform|
        runtime(directory, platform, "launcher.exe" => Binaries.pe(needed: %w[KERNEL32.dll]), "ruby/lib/ruby/4.0.0/set.rb" => "class Set; end\n")
      end
      defaults = "# Fledge's RubyGems defaults for a built app.\n"
      slices = %w[ios-arm64 ios-arm64-simulator].flat_map do |slice|
        [
          ["FledgeRuby.xcframework/#{slice}/lib/ruby/4.0.0/set.rb", "class Set; end\n"],
          ["FledgeRuby.xcframework/#{slice}/lib/ruby/4.0.0/rubygems/defaults/operating_system.rb", defaults],
]
      end.to_h
      runtime(directory, "ios", slices.merge("FledgeRuby.xcframework/Info.plist" => "<plist/>\n"))
      runtime(directory, "android", "include/fledge_ruby.h" => "int fledge_ruby_run_app(void);\n", "lib/ruby/4.0.0/set.rb" => "class Set; end\n",
        "lib/ruby/4.0.0/rubygems/defaults/operating_system.rb" => defaults, "libexec/cert.pem" => CaBundles.curl)
      findings = LicensingPage.audit(directory, version: "9.8.7")
      text = LicensingPage.new(findings, version: "9.8.7").text
      recorded = LicensingPage.parse(LicensingPage.new(findings).audited)
      assert_equal text, LicensingPage.new(recorded, version: "9.8.7").text, "the page from the recorded findings is the page from the runtimes"
      text
    end
  end

  def section(text, title)
    text[/^## #{Regexp.escape(title)}\n.*?(?=^## )/m].to_s
  end

  def test_each_platform_lists_what_its_runtime_holds_and_what_that_asks
    text = page
    darwin = section(text, "macOS on Apple Silicon (arm64-darwin)")
    linux = section(text, "Linux on x86-64 (x86_64-linux)")

    assert_includes text, "for Fledge 9.8.7, every third-party component"
    assert_includes darwin, "| Fledge launcher and RubyGems defaults | 9.8.7 | `MIT` |"
    assert_includes darwin, "no LGPL library ships on this platform"
    refute_includes darwin, "libxcrypt"
    assert_includes linux, "| libxcrypt, which backs String#crypt | 4.5.2 | `LGPL-2.1-or-later` |"
    assert_includes linux, "meet the LGPL for libxcrypt (`lib/libcrypt.so.2`), as"
    assert_includes linux, "| libxcrypt's source code, as its authors released it, and how the runtime's copy was built | 4.5.2 | `LGPL-2.1-or-later` |"
    assert_includes linux, "The source is in every app, in `notices/sources/`, and in Fledge's release as " \
      "`fledge-runtime-9.8.7-x86_64-linux-lgpl-sources.tar.gz`."
    refute_includes linux, "LGPL for libxcrypt's source"
    assert_includes linux, "- `MIT`: rake"
    assert_includes linux, "- `Ruby OR BSD-2-Clause`: csv"
    refute_empty section(text, "Windows on x64 (x64-mingw-ucrt)")
    android = section(text, "Android (aarch64-linux-android, x86_64-linux-android)")
    assert_includes android, "| Fledge's embedding API, and the library and packages it is built into | 9.8.7 | `MIT` |"
    assert_includes android, "no LGPL library ships on this platform"
    refute_empty section(text, "iOS and iPadOS (arm64-ios, arm64-ios-simulator)")
  end

  # bin/ruby on macOS and Linux, and ruby.exe and rubyw.exe on Windows,
  # carry Fledge's own code, so the page counts them among
  # Fledge's files, whose MIT notice goes with them, and the desktop rows
  # say so.
  def test_it_counts_bin_ruby_among_fledges_own_files
    text = page
    everywhere = section(text, "On every platform").split.join(" ")

    assert_includes everywhere, "**Fledge's own files** in an app are `launcher`, the program your app's users run, renamed for your app; " \
      "`bin/ruby`, the Ruby that `RbConfig.ruby` names, which is Ruby's `main.c` with Fledge's code compiled in; " \
      "and `lib/ruby/4.0.0/rubygems/defaults/operating_system.rb`."
    assert_includes section(text, "Linux on x86-64 (x86_64-linux)"), "; bin/ruby on macOS and Linux, and ruby/bin/ruby.exe and rubyw.exe on Windows, which hold Fledge's code beside Ruby's;"
  end

  # A phone's app is built from the project fledge build writes,
  # so the page says what of Fledge's goes into it, and that the host app
  # the developer compiles is Fledge's own code too.
  def test_it_says_what_of_fledges_a_phones_app_holds
    phones = section(page, "On iOS and Android")

    assert_includes phones, "Fledge's embedding API, compiled into the runtime's library"
    assert_includes phones, "`Host/main.m` on iOS and `MainActivity.java` on Android"
    assert_includes phones, "the project's `fledge/notices/` goes into the app"
    assert_includes phones, "Gradle wrapper"
    assert_includes phones, "Both are Fledge's work under the MIT License"
  end

  # A phone's app has no Fledge launcher: the host app starts Ruby, so
  # its section names only the RubyGems defaults among Fledge's files.
  def test_a_phones_section_names_no_launcher_the_apps_user_runs
    text = page
    ["iOS and iPadOS (arm64-ios, arm64-ios-simulator)", "Android (aarch64-linux-android, x86_64-linux-android)"].each do |title|
      phone = section(text, title)

      assert_includes phone, "| Fledge's RubyGems defaults |", title
      assert_includes phone, "which RubyGems loads as the app's Ruby starts", title
      refute_includes phone, "the program the app's user runs", title
    end
    assert_includes section(text, "Linux on x86-64 (x86_64-linux)"), "the program the app's user runs"
  end

  # An app's own gems are the developer's choice and responsibility: the page
  # says Fledge takes no position on them, judges no gem by its license, and
  # writes no notices of its own for them.
  def test_it_says_an_apps_own_gems_are_the_developers_to_comply_with
    gems = section(page, "Your app's own gems")

    assert_includes gems, "Fledge takes no position on the licenses of the gems your app depends on"
    assert_includes gems, "your choice and your responsibility"
    assert_includes gems, "`bundle licenses`"
    refute_includes gems, "`BSD-3-Clause`"
    refute_includes gems, "GEMS.txt"
    refute_includes gems, "fledge.kdl"
  end

  def test_it_cites_the_license_sections_and_says_to_ask_a_lawyer
    text = page

    assert_includes text, "ask your own lawyer"
    assert_includes text, "(LGPL-2.1, section 6)"
    assert_includes text, "(4(d)(1))"
    assert_includes text, "under the MIT License, which asks only that its copyright notice and permission notice be included in all copies"
    refute_includes text, "Affero"
    refute_includes text, "commercial license"
    assert_includes text, "Generated by tasks/licensing_page.rb"
  end

  def test_a_runtime_that_breaks_the_policy_makes_no_page
    TestReaders.need(self, :macho)
    Dir.mktmpdir do |directory|
      runtime(directory, "arm64-darwin", unix(method(:darwin_binary), certificates("arm64-darwin")).merge(
        "stray.txt" => "hello\n"
      ))

      error = assert_raises(RuntimeError) { LicensingPage.audit(directory, platforms: ["arm64-darwin"]) }
      assert_includes error.message, "unaccounted: stray.txt"
    end
  end
end
