# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require_relative "../tasks/parity"

# How the parity check reads, normalizes, and compares the probe's
# reports. CI's legs run the check itself (rake parity) against a
# real runtime and the Ruby it was made from.
class ParityTest < Minitest::Test
  def report(**facts)
    { "paths" => { "app" => "/w/app", "prefix" => "/w/ruby", "home" => "/w/home" } }.merge(facts.transform_keys(&:to_s))
  end

  def test_the_report_is_the_last_marked_line_of_output
    output = "noise\nFLEDGE-PARITY {\"a\":1}\nmore noise\nFLEDGE-PARITY {\"a\":2}\n"

    assert_equal({ "a" => 2 }, Parity::Reports.report(output))
    assert_raises(RuntimeError) { Parity::Reports.report("no report\n") }
  end

  def test_normalize_replaces_the_longest_paths_first_and_backslashes
    normalized = Parity::Reports.normalize(report("$0": "/w/app/main.rb", "Gem.path": ["/w/ruby/lib", "C:\\w\\x"],
      ENV: { "GEM_HOME" => "/tmp/work/gems" }), work: "/tmp/work")

    assert_equal "<app>/main.rb", normalized.fetch("$0")
    assert_equal ["<prefix>/lib", "C:/w/x"], normalized.fetch("Gem.path")
    assert_equal({ "GEM_HOME" => "<work>/gems" }, normalized.fetch("ENV"))
    refute normalized.key?("paths")
  end

  def normalized(report)
    facts = report.dup
    facts["paths"] = facts["paths"].merge("user_dir" => facts.delete("user_dir")).compact
    Parity::Reports.normalize(facts, work: "/tmp/work")
  end

  def test_equal_reports_have_no_differences
    facts = { "ARGV" => ["one"], "ENV" => { "A" => "1" }, "$stdout.sync" => false }

    assert_empty Parity::Reports.compare(facts, facts, platform: "x86_64-linux")
  end

  def test_a_listed_difference_is_justified_and_says_why
    differences = Parity::Reports.compare({ "$0" => "main.rb" }, { "$0" => "<app>/main.rb" }, platform: "x86_64-linux")

    assert_equal 1, differences.size
    assert_predicate differences.first, :justified?
    assert_includes differences.first.to_s, "why: ruby main.rb names the script as typed"
  end

  # RubyGems puts the person's gems in Gem.user_dir: under XDG_DATA_HOME
  # when that is set (rubygems/defaults.rb, Gem.data_home), and so
  # outside the home folder, wherever the person keeps it.
  def test_the_persons_gem_folder_is_justified_wherever_rubygems_puts_it
    ["/w/home/.gem/ruby/4.1.0", "/w/home/.local/share/gem/ruby/4.1.0", "/elsewhere/data/gem/ruby/4.1.0"].each do |user_dir|
      reference = normalized(report(user_dir:, "Gem.path": [user_dir, "/w/ruby/lib/ruby/gems/4.1.0"]))
      built = normalized(report("Gem.path": ["/w/ruby/lib/ruby/gems/4.1.0"]))
      differences = Parity::Reports.compare(reference, built, platform: "x86_64-linux")

      assert_equal 1, differences.size, user_dir
      assert_predicate differences.first, :justified?, user_dir
    end
  end

  def test_another_gem_folder_in_gem_path_is_not_justified
    reference = normalized(report(user_dir: "/elsewhere/gem/ruby/4.1.0", "Gem.path": ["/elsewhere/other", "/w/ruby/lib/ruby/gems/4.1.0"]))
    built = normalized(report("Gem.path": ["/w/ruby/lib/ruby/gems/4.1.0"]))

    refute_predicate Parity::Reports.compare(reference, built, platform: "x86_64-linux").first, :justified?
  end

  def test_an_unlisted_difference_is_not_justified
    differences = Parity::Reports.compare({ "ENV" => { "A" => "1" } }, { "ENV" => { "A" => "2" } }, platform: "x86_64-linux")

    refute_predicate differences.first, :justified?
    assert_equal "DIFFERENT: ENV\n    reference only: \"A\"=\"1\"\n    built app only: \"A\"=\"2\"", differences.first.to_s
  end

  # A phone's Ruby and its desktop's are built from one revision of
  # Ruby's source, so a phone whose gems' versions differ from its
  # desktop's is a real difference.
  def test_a_phone_whose_gems_versions_differ_from_its_desktops_is_a_difference
    description = "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f) +PRISM"
    reference = { "RUBY_DESCRIPTION" => "#{description} [arm64-darwin25]", "gems" => ["json 3.0.2 (default)"] }
    app = { "RUBY_DESCRIPTION" => "#{description} [arm64-darwin]", "gems" => ["json 3.2.0 (default)"] }

    differences = Parity::Reports.compare(reference, app, platform: "arm64-ios-simulator")

    assert_equal ["gems"], differences.reject(&:justified?).map(&:fact)
  end

  # A justification whose patterns name groups on both sides pairs what
  # it explains: Android's Ruby records each extension's file in the
  # folder of its own platform where a desktop's records the file in
  # the desktop's, which is allowed one for one, but an extension loaded
  # on one side only is a difference, as is another Ruby's version in
  # RUBY_DESCRIPTION, and so is an extension recorded by its feature
  # alone, as a Ruby with its extensions linked in records them, on
  # iOS too.
  def test_a_paired_justification_allows_a_renamed_element_but_not_a_missing_one
    arch = "<prefix>/lib/ruby/4.1.0+5/x86_64-linux"
    reference = {
"$LOADED_FEATURES" => ["#{arch}/enc/encdb.so", "#{arch}/json/ext/parser.so"],
"RUBY_DESCRIPTION" => "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f) +PRISM [x86_64-linux]",
}
    app = {
"$LOADED_FEATURES" => ["#{arch}-android/enc/encdb.so", "#{arch}-android/json/ext/parser.so"],
"RUBY_DESCRIPTION" => "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f) +PRISM [x86_64-linux-android]",
}
    compare = -> (changed) { Parity::Reports.compare(reference, app.merge(changed), platform: "x86_64-linux-android") }

    assert compare.call({}).all?(&:justified?)
    refute_predicate compare.call("$LOADED_FEATURES" => ["#{arch}-android/json/ext/parser.so"]).first, :justified?
    refute_predicate compare.call("$LOADED_FEATURES" => [*app.fetch("$LOADED_FEATURES"), "#{arch}-android/date_core.so"]).first,
      :justified?
    refute_predicate compare.call("$LOADED_FEATURES" => ["encdb.so", "json/ext/parser.so"]).first, :justified?
    refute_predicate Parity::Reports.compare(reference.merge("$LOADED_FEATURES" => ["#{arch}/json/ext/parser.so"]),
      { "$LOADED_FEATURES" => ["json/ext/parser.so"] }, platform: "arm64-ios-simulator").first, :justified?
    refute compare.call("RUBY_DESCRIPTION" => "ruby 4.1.0 (2026-12-25 master 0123456789) +PRISM [x86_64-linux-android]")
      .all?(&:justified?)
  end

  # The reference, the desktop's Ruby that Fledge builds, has ZJIT
  # compiled in and off, as an Android app's Ruby does, and sets no
  # certificate variable of its own, where a phone's Ruby sets rv-ruby's:
  # the variable alone is allowed, on every phone, and a JIT that differs
  # is a difference.
  def test_phone_parity_allows_rv_rubys_certificate_variable_and_no_jit_difference_on_android
    jits = { "RubyVM::ZJIT.enabled?" => false, "RbConfig::CONFIG's JITs" => { "YJIT_SUPPORT" => "yes", "ZJIT_SUPPORT" => "yes" } }
    reference = jits.merge("ENV from require 'openssl'" => {})
    app = jits.merge("ENV from require 'openssl'" => { "PORTABLE_RUBY_SSL_CERT_FILE" => "<prefix>/libexec/cert.pem" })
    compare = -> (changed, platform = "x86_64-linux-android") { Parity::Reports.compare(reference, app.merge(changed), platform:) }

    differences = compare.call({})
    assert_equal ["ENV from require 'openssl'"], differences.map(&:fact)
    assert differences.all?(&:justified?), differences.inspect
    assert_equal ["ENV from require 'openssl'"], compare.call({}, "arm64-ios-simulator").select(&:justified?).map(&:fact)
    changed = -> (fact, value) { compare.call(fact => value).find { |difference| difference.fact == fact } }
    without_zjit = reference.merge("RubyVM::ZJIT.enabled?" => nil, "RbConfig::CONFIG's JITs" => { "YJIT_SUPPORT" => "yes", "ZJIT_SUPPORT" => "no" })
    refute Parity::Reports.compare(without_zjit, app, platform: "x86_64-linux-android").any? { |difference| difference.fact.include?("JIT") && difference.justified? },
      "a reference built without ZJIT is a difference"
    refute_predicate changed.call("ENV from require 'openssl'", { "PORTABLE_RUBY_SSL_CERT_FILE" => "/elsewhere/cert.pem" }), :justified?
    refute_predicate changed.call("ENV from require 'openssl'", app.fetch("ENV from require 'openssl'").merge("SSL_CERT_DIR" => "/x")),
      :justified?
  end

  # Requiring win32-registry fails alike on iOS and on the Mac, with
  # Fiddle::DLError, and dlopen names the paths it tried, which differ
  # (as a Mac and the iOS Simulator print them). Only those paths may
  # differ: another gem, another error, or another library is still a
  # difference.
  def test_ios_may_differ_only_in_the_paths_dlopen_tried_for_win32_registry
    tried = -> (*paths) { "Fiddle::DLError: dlopen(kernel32.dll, 0x0009): tried: #{paths.join(', ')}" }
    simulator_root = "/Library/Developer/CoreSimulator/Volumes/iOS_23B86/Library/Developer/CoreSimulator/Profiles/Runtimes/" \
      "iOS 26.1.simruntime/Contents/Resources/RuntimeRoot"
    app_frameworks = "<home>/Library/Developer/CoreSimulator/Devices/AAC06DA1/data/Containers/Bundle/Application/B8CC4F16/" \
      "Parity.app/Frameworks"
    mac = tried.call("'kernel32.dll' (no such file)", "'/System/Volumes/Preboot/Cryptexes/OSkernel32.dll' (no such file)",
      "'/usr/lib/kernel32.dll' (no such file, not in dyld cache)", "'kernel32.dll' (no such file)")
    simulator = tried.call("'#{simulator_root}kernel32.dll' (no such file)", "'#{app_frameworks}/kernel32.dll' (no such file)",
      "'/usr/lib/kernel32.dll' (no such file, not in dyld cache)", "'kernel32.dll' (no such file)",
      "'#{simulator_root}/usr/lib/kernel32.dll' (no such file)")
    compare = lambda do |app, platform = "arm64-ios-simulator"|
      Parity::Reports.compare({ "requireable" => { "win32-registry" => mac } }, { "requireable" => app }, platform:)
    end

    assert compare.call({ "win32-registry" => simulator }).all?(&:justified?)
    refute compare.call({ "win32-registry" => simulator }, "x86_64-linux-android").all?(&:justified?)
    refute compare.call({ "win32-registry" => "LoadError: cannot load such file -- win32/registry" }).all?(&:justified?)
    refute compare.call({ "win32-registry" => simulator.sub("Fiddle::DLError", "RuntimeError") }).all?(&:justified?)
    refute compare.call({ "win32-registry" => simulator.sub("dlopen(kernel32.dll", "dlopen(advapi32.dll") }).all?(&:justified?)
    refute compare.call({}).all?(&:justified?), "a gem missing from the app is a difference"
  end

  # Requiring win32-registry fails alike on Android and on glibc Linux,
  # with Fiddle::DLError, in the words each dynamic linker gives (as the
  # emulator and the desktop print them); another gem, error, or library
  # is still a difference, and so is the same pair on iOS.
  def test_android_may_differ_only_in_the_words_its_linker_gives_for_win32_registry
    linux = "Fiddle::DLError: kernel32.dll: cannot open shared object file: No such file or directory"
    android = 'Fiddle::DLError: dlopen failed: library "kernel32.dll" not found'
    compare = lambda do |app, platform = "x86_64-linux-android"|
      Parity::Reports.compare({ "requireable" => { "win32-registry" => linux } }, { "requireable" => app }, platform:)
    end

    assert compare.call({ "win32-registry" => android }).all?(&:justified?)
    refute compare.call({ "win32-registry" => android }, "arm64-ios-simulator").all?(&:justified?)
    refute compare.call({ "win32-registry" => "LoadError: cannot load such file -- win32/registry" }).all?(&:justified?)
    refute compare.call({ "win32-registry" => android.sub("kernel32.dll", "advapi32.dll") }).all?(&:justified?)
    refute compare.call({ "fiddle" => android }).all?(&:justified?)
  end

  # bundle exec runs the lockfile's Bundler from the person's gems, the
  # app from the runtime's, the same files paired one for one, but for
  # the feature flags only the person's Bundler asks.
  def test_the_bundlers_files_pair_but_for_the_feature_flags
    person = "<work>/person-gems/gems/bundler-4.0.20/lib"
    app = "<prefix>/lib/ruby/gems/4.1.0+5/gems/bundler-4.0.20/lib"
    reference = { "$LOADED_FEATURES" => ["#{person}/bundler.rb", "#{person}/bundler/feature_flag.rb"] }

    assert_predicate Parity::Reports.compare(reference, { "$LOADED_FEATURES" => ["#{app}/bundler.rb"] }, platform: "x86_64-linux",
      check: :bundle).first, :justified?
    refute_predicate Parity::Reports.compare(reference, { "$LOADED_FEATURES" => [] }, platform: "x86_64-linux", check: :bundle).first,
      :justified?
  end

  # The app's program declares UTF-8 as its ANSI code page on Windows
  # alone, so only there may its code page differ. rv-ruby has no
  # RubyGems defaults file, nor has the Ruby Fledge builds, so on every
  # platform only the app loads Fledge's; RubyInstaller's start-up is no
  # runtime's, so nothing of it may differ anywhere.
  def test_a_justification_holds_only_on_its_platforms
    code_page = -> (number) { { "Windows" => { "code page" => number } } }
    defaults = { "$LOADED_FEATURES" => ["<prefix>/lib/ruby/4.0.0/rubygems/defaults/operating_system.rb"] }
    none = { "$LOADED_FEATURES" => [] }

    assert_predicate Parity::Reports.compare(code_page[1252], code_page[65_001], platform: "aarch64-mingw-ucrt").first, :justified?
    refute_predicate Parity::Reports.compare(code_page[1252], code_page[65_001], platform: "x86_64-linux").first, :justified?
    %w[x86_64-linux x64-mingw-ucrt aarch64-mingw-ucrt].each do |platform|
      assert_predicate Parity::Reports.compare(none, defaults, platform:).first, :justified?, platform
    end
    installer_files = [
      "site_ruby/4.0.0/ruby_installer/runtime.rb",
      "site_ruby/4.0.0/ruby_installer/runtime/msys2_installation.rb",
      "site_ruby/4.0.0/ruby_installer/runtime/colors.rb",
      "site_ruby/4.0.0/ruby_installer/runtime/dll_directory.rb",
      "4.0.0/aarch64-mingw-ucrt/win32/dll_directory.so",
      "4.0.0/aarch64-mingw-ucrt/enc/utf_16le.so",
    ]
    installer_files.each do |file|
      installer = { "$LOADED_FEATURES" => ["<prefix>/lib/ruby/#{file}"] }
      refute_predicate Parity::Reports.compare(installer, none, platform: "aarch64-mingw-ucrt").first, :justified?, file
    end
    %w[RubyInstaller Win32].each do |constant|
      refute_predicate Parity::Reports.compare({ "Object.constants" => [constant] }, { "Object.constants" => [] },
        platform: "aarch64-mingw-ucrt").first, :justified?, constant
    end
  end

  # In the windowed check on x64 Windows, the gem commands' last child
  # ruby has ended with Windows' Ctrl-C exit on either side, for a cause
  # not found (issue 342); that exit is quarantined, and any other
  # answer of the child still differs.
  def test_a_windowed_child_ruby_ended_by_windows_ctrl_c_exit_is_quarantined_alone
    exited = { "to_i" => 0, "exitstatus" => 0, "termsig" => nil, "inspect" => "#<Process::Status: exit 0>" }
    interrupted = { "to_i" => 80_386, "exitstatus" => nil, "termsig" => 2, "inspect" => "#<Process::Status: SIGINT (signal 2)>" }
    usual = { "gem commands" => { "ruby" => ["<prefix>/bin/ruby.exe", true], "ruby's status" => exited } }
    ended = { "gem commands" => { "ruby" => ["", nil], "ruby's status" => interrupted } }
    elsewhere = { "gem commands" => { "ruby" => ["C:/Ruby/bin/ruby.exe", true], "ruby's status" => exited } }

    assert_predicate Parity::Reports.compare(usual, ended, platform: "x64-mingw-ucrt", check: :windowed).first, :justified?
    assert_predicate Parity::Reports.compare(ended, usual, platform: "x64-mingw-ucrt", check: :windowed).first, :justified?
    refute_predicate Parity::Reports.compare(usual, elsewhere, platform: "x64-mingw-ucrt", check: :windowed).first, :justified?
    refute_predicate Parity::Reports.compare(usual, ended, platform: "x64-mingw-ucrt", check: :script).first, :justified?
  end

  # A Ruby's folders are named for its ruby_version, which a preview or a
  # revision of master gives its ABI version too, so a justification
  # holds for whichever the runtime's Ruby is, and only for a version.
  def test_a_justification_holds_for_the_folders_of_any_ruby_version
    none = { "$LOADED_FEATURES" => [] }
    %w[4.0.0 4.1.0+5 4.1.0+6].each do |abi|
      defaults = { "$LOADED_FEATURES" => ["<prefix>/lib/ruby/#{abi}/rubygems/defaults/operating_system.rb"] }
      assert_predicate Parity::Reports.compare(none, defaults, platform: "x86_64-linux").first, :justified?
    end
    stray = { "$LOADED_FEATURES" => ["<prefix>/lib/ruby/site_ruby/rubygems/defaults/operating_system.rb"] }
    refute_predicate Parity::Reports.compare(none, stray, platform: "x86_64-linux").first, :justified?
  end

  # The launcher's UTF-8 in place of a bare C locale is justified only in
  # the run with no locale at all; under LC_ALL=C it would be a
  # difference, and the no-locale run still allows what the script check
  # allows.
  def test_a_utf8_locale_in_place_of_c_is_justified_only_with_no_locale
    reference = { "Encoding.default_external" => "US-ASCII", "$0" => "main.rb" }
    app = { "Encoding.default_external" => "UTF-8", "$0" => "<app>/main.rb" }

    assert Parity::Reports.compare(reference, app, platform: "x86_64-linux", check: :no_locale).all?(&:justified?)
    refute_predicate Parity::Reports.compare(reference, app, platform: "x86_64-linux").first, :justified?
    refute_predicate Parity::Reports.compare(app, reference, platform: "x86_64-linux", check: :no_locale).first, :justified?,
      "a C locale where ruby has UTF-8 is not"
  end

  # Windows' own spelling of PATH naming the bundle's gems is justified
  # only in the gem-shaped run with Bundler's variables spelled otherwise,
  # which still allows what the gem-shaped run allows.
  def test_a_path_spelled_as_windows_spells_it_is_justified_only_in_the_spelled_run
    reference = { "Bundler.original_env" => { "Path" => "<work>/person-gems/bin" }, "ENV" => { "GEM_HOME" => "<work>/person-gems" } }
    app = { "Bundler.original_env" => { "Path" => "<prefix>/bin" }, "ENV" => { "GEM_HOME" => "<prefix>" } }

    assert Parity::Reports.compare(reference, app, platform: "x64-mingw-ucrt", check: :spelled).all?(&:justified?)
    refute Parity::Reports.compare(reference, app, platform: "x64-mingw-ucrt", check: :bundle).all?(&:justified?)
    refute Parity::Reports.compare(reference, app, platform: "x86_64-linux", check: :spelled).all?(&:justified?)
  end

  # The app's BUNDLE_GEMFILE where bundle exec keeps the person's
  # bundle_gemfile is justified only in the spelled run, and only when it
  # names the same Gemfile.
  def test_bundlers_spelling_of_the_gemfile_is_justified_only_in_the_spelled_run_for_the_same_gemfile
    reference = { "ENV" => { "bundle_gemfile" => "<project>/Gemfile" }, "Bundler.original_env" => { "bundle_gemfile" => "<project>/Gemfile" } }
    app = { "ENV" => { "BUNDLE_GEMFILE" => "<project>/Gemfile" }, "Bundler.original_env" => {} }
    elsewhere = app.merge("ENV" => { "BUNDLE_GEMFILE" => "<work>/Gemfile" })

    assert Parity::Reports.compare(reference, app, platform: "x64-mingw-ucrt", check: :spelled).all?(&:justified?)
    refute Parity::Reports.compare(reference, app, platform: "x64-mingw-ucrt", check: :bundle).all?(&:justified?)
    refute Parity::Reports.compare(reference, elsewhere, platform: "x64-mingw-ucrt", check: :spelled).all?(&:justified?)
  end

  # A desktop may start a windowed app with no locale, as Launch Services
  # does, so the windowed check allows what the check with no locale
  # allows, and what the script check does, but not the gem-shaped one's.
  def test_the_windowed_check_allows_the_script_and_no_locale_justifications
    reference = { "Encoding.default_external" => "US-ASCII", "$0" => "main.rb" }
    app = { "Encoding.default_external" => "UTF-8", "$0" => "<app>/main.rb" }

    assert Parity::Reports.compare(reference, app, platform: "arm64-darwin", check: :windowed).all?(&:justified?)
    refute_predicate Parity::Reports.compare({ "$0" => "exe/my_cool_app" }, { "$0" => "<app>/my_cool_app" }, platform: "arm64-darwin",
      check: :windowed).first, :justified?
  end

  # A windowed Windows app has no console, so Ruby takes its locale from
  # the ANSI code page, which the launcher's manifest makes UTF-8; only there,
  # and only for that encoding.
  def test_a_windowed_windows_app_may_take_utf8_as_its_locale
    reference = { "Encoding.find('locale')" => "Windows-1252" }
    app = { "Encoding.find('locale')" => "UTF-8" }

    assert Parity::Reports.compare(reference, app, platform: "x64-mingw-ucrt", check: :windowed).all?(&:justified?)
    refute_predicate Parity::Reports.compare(reference, app, platform: "x64-mingw-ucrt").first, :justified?
    refute_predicate Parity::Reports.compare(reference, { "Encoding.find('locale')" => "UTF-16LE" }, platform: "x64-mingw-ucrt",
      check: :windowed).first, :justified?
  end

  # Ruby loads the extension of its locale's encoding as it boots, and
  # the app's, UTF-8, is built in: only the reference's extension, only
  # an encoding's, and only in the windowed check on Windows.
  def test_a_windowed_windows_reference_may_load_its_locales_encoding
    reference = { "$LOADED_FEATURES" => ["<prefix>/lib/ruby/4.1.0+6/x64-mingw-ucrt/enc/windows_1252.so", "a.rb"] }
    app = { "$LOADED_FEATURES" => ["a.rb"] }

    assert Parity::Reports.compare(reference, app, platform: "x64-mingw-ucrt", check: :windowed).all?(&:justified?)
    refute_predicate Parity::Reports.compare(reference, app, platform: "x64-mingw-ucrt").first, :justified?
    refute_predicate Parity::Reports.compare(app, reference, platform: "x64-mingw-ucrt", check: :windowed).first, :justified?
    refute_predicate Parity::Reports.compare({ "$LOADED_FEATURES" => ["<prefix>/lib/ruby/4.1.0+6/x64-mingw-ucrt/socket.so", "a.rb"] },
      app, platform: "x64-mingw-ucrt", check: :windowed).first, :justified?
  end

  # gio launch gives each start its own process ID, and launchd each app
  # Launch Services starts a job name of its own, which no two starts
  # share; nothing else of ENV is touched.
  def test_a_windowed_start_makes_the_values_each_start_has_its_own_one
    started = {
"ENV" => { "GIO_LAUNCHED_DESKTOP_FILE_PID" => "4242", "XPC_SERVICE_NAME" => "application.com.example.App.1.2.UUID", "A" => "1" },
"child ENV" => { "GIO_LAUNCHED_DESKTOP_FILE_PID" => "4242" },
"ARGV" => ["report"],
}

    made = Parity::Windowed.per_start(started)

    assert_equal({ "GIO_LAUNCHED_DESKTOP_FILE_PID" => "<per start>", "XPC_SERVICE_NAME" => "<per start>", "A" => "1" }, made.fetch("ENV"))
    assert_equal({ "GIO_LAUNCHED_DESKTOP_FILE_PID" => "<per start>" }, made.fetch("child ENV"))
    assert_equal ["report"], made.fetch("ARGV")
    assert_equal "4242", started.dig("ENV", "GIO_LAUNCHED_DESKTOP_FILE_PID"), "the report it was given is left alone"
  end

  def test_the_same_elements_in_another_order_differ
    difference = Parity::Reports.compare({ "$LOAD_PATH" => %w[a b] }, { "$LOAD_PATH" => %w[b a] }, platform: "x86_64-linux").first

    refute_predicate difference, :justified?
    assert_includes difference.to_s, "order differs"
  end

  # Each element may be explained by a different justification of its
  # fact, as long as every one is.
  def test_justifications_combine_element_by_element
    reference = { "$LOADED_FEATURES" => ["<prefix>/lib/ruby/4.0.0/bundler/feature_flag.rb", "<work>/person-gems/gems/bundler-4.0.19/lib/bundler.rb"] }
    app = {
"$LOADED_FEATURES" => [
  "<prefix>/lib/ruby/4.0.0/rubygems/defaults/operating_system.rb",
  "<prefix>/lib/ruby/gems/4.0.0/gems/bundler-4.0.19/lib/bundler.rb",
],
}

    difference = Parity::Reports.compare(reference, app, platform: "arm64-darwin", check: :bundle).first

    assert_predicate difference, :justified?
    assert_equal 3, difference.justifications.size
    refute_predicate Parity::Reports.compare(reference, app, platform: "arm64-darwin").first, :justified?, "the bundle check's only"
  end

  # The app's Bundler reads no settings file, so RubyGems' YAML
  # serializer and its hollow Psych may not show in a built app.
  def test_the_yaml_serializer_and_its_psych_must_not_load_in_the_app
    serializer = { "$LOADED_FEATURES" => ["<prefix>/lib/ruby/4.1.0+5/rubygems/yaml_serializer.rb"], "Object.constants" => ["Psych"] }
    none = { "$LOADED_FEATURES" => [], "Object.constants" => [] }

    assert_equal 2, Parity::Reports.compare(none, serializer, platform: "x86_64-linux", check: :bundle).count { |difference| !difference.justified? }
  end

  # A built app sets up the development and test groups, as bundle exec
  # does, so a development gem may not be missing from it.
  def test_a_development_gem_must_be_in_the_app
    rake = { "gems" => ["rake 13.4.2"], "requireable" => { "rake" => "loads" } }
    none = { "gems" => [], "requireable" => {} }

    assert_equal 2, Parity::Reports.compare(rake, none, platform: "x86_64-linux", check: :bundle).count { |difference| !difference.justified? }
  end

  # The built app's gemspec requires what the project's gemspec requires,
  # as Bundler evaluates it under bundle exec, so neither the file nor its
  # constant may be missing.
  def test_a_file_the_gemspec_requires_must_load_in_the_app
    version = { "$LOADED_FEATURES" => ["<project>/lib/my_cool_app/version.rb"], "Object.constants" => ["MyCoolApp"] }
    none = { "$LOADED_FEATURES" => [], "Object.constants" => [] }

    assert_equal 2, Parity::Reports.compare(version, none, platform: "x86_64-linux", check: :bundle).count { |difference| !difference.justified? }
  end

  def test_the_gem_shaped_check_has_its_own_names_for_the_program
    reference = { "$0" => "exe/my_cool_app" }

    assert_predicate Parity::Reports.compare(reference, { "$0" => "<app>/my_cool_app" }, platform: "x86_64-linux", check: :bundle).first,
      :justified?
    refute_predicate Parity::Reports.compare(reference, { "$0" => "<app>/my_cool_app" }, platform: "x86_64-linux").first, :justified?
  end

  # ENV's order is how the environment was built, not something Ruby
  # promises an app; Arrays keep their order.
  def test_a_hashs_order_does_not_count_and_an_arrays_does
    assert_empty Parity::Reports.compare({ "ENV" => { "A" => "1", "B" => "2" } }, { "ENV" => { "B" => "2", "A" => "1" } }, platform: "x86_64-linux")

    difference = Parity::Reports.compare({ "$LOAD_PATH" => %w[a b] }, { "$LOAD_PATH" => %w[b a] }, platform: "x86_64-linux").first
    refute_predicate difference, :justified?
    assert_includes difference.to_s, "order differs"
  end

  def test_normalize_names_the_project_apart_from_the_programs_folder
    normalized = Parity::Reports.normalize(report("$LOAD_PATH": ["/w/project/lib"], "$0": "/w/project/exe/app").tap do |facts|
      facts["paths"] = { "app" => "/w/project/exe", "project" => "/w/project", "prefix" => "/w/ruby", "home" => "/w/home" }
    end, work: "/tmp/work")

    assert_equal [["<project>/lib"], "<app>/app"], [normalized.fetch("$LOAD_PATH"), normalized.fetch("$0")]
  end

  # A Mac bundle's program finds the runtime through the links in
  # Contents/MacOS (Fledge::MacBundle::LINKED), so a path through one of
  # them is a path in the prefix, which dyld spells as the program's run
  # path leads.
  def test_normalize_takes_a_path_through_a_bundles_links_as_one_in_the_prefix
    normalized = Parity::Reports.normalize(report(error: "tried: '/w/A.app/Contents/MacOS/lib/k.dll'", "$0": "/w/A.app/Contents/MacOS/A").tap do |facts|
      facts["paths"] = { "app" => "/w/A.app/Contents/Resources/app", "prefix" => "/w/A.app/Contents/Resources", "home" => "/w/home" }
    end, work: "/tmp/work")

    assert_equal ["tried: '<prefix>/lib/k.dll'", "/w/A.app/Contents/MacOS/A"], [normalized.fetch("error"), normalized.fetch("$0")]
  end

  # The gem-shaped checks install the Bundler their lockfiles name from
  # the .gem file Fledge's setup installed it from: the Bundler running
  # these tests, which Fledge's own Gemfile.lock locks.
  def test_the_bundler_gem_is_the_one_fledges_bundle_runs
    path = Parity.bundler_gem

    assert_equal ["bundler-#{Bundler::VERSION}.gem", Bundler::VERSION], [File.basename(path), Gem::Package.new(path).spec.version.to_s]
  end

  # The mobile check asks a Parity that no desktop check has run for the
  # reference Ruby, so it unpacks the runtime's, once.
  def test_a_parity_no_check_has_run_unpacks_the_reference_ruby_when_asked_for_it
    platform = Fledge::Platform.local
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "runtime", "root", "bin"))
      File.write(File.join(dir, "runtime", "root", "bin", platform.executable("ruby")), "")
      archive = File.join(dir, "runtimes", Fledge::Runtimes.file_name(platform))
      FileUtils.mkdir_p(File.dirname(archive))
      system("tar", "-czf", File.basename(archive), "-C", File.join(dir, "runtime"), "root", chdir: File.dirname(archive), exception: true)
      builder = RuntimeBuilder.new(platform:)
      builder.define_singleton_method(:outfit_pin) { nil }
      parity = Parity.new(platform:, work: File.join(dir, "work"), runtimes: File.dirname(archive), out: StringIO.new, builder:)

      ruby = parity.reference_ruby

      assert ruby.end_with?(File.join("reference", "root", "bin", platform.executable("ruby"))), ruby
      FileUtils.rm_rf(File.join(dir, "work"))
      assert_equal ruby, parity.reference_ruby, "unpacked once"
    end
  end

  # Where the runtime's ruby is Outfit's, the reference is Outfit's ruby
  # as its release publishes it, not the runtime, whose bin/ruby is
  # Fledge's.
  def test_the_reference_of_a_runtime_on_outfits_ruby_is_outfits_ruby
    platform = Fledge::Platform.local
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "outfit", "ruby-x86_64_linux", "bin"))
      File.write(File.join(dir, "outfit", "ruby-x86_64_linux", "bin", platform.executable("ruby")), "")
      archive = File.join(dir, "ruby-4.1.0-dev.x86_64_linux.tar.gz")
      system("tar", "-czf", File.basename(archive), "-C", File.join(dir, "outfit"), "ruby-x86_64_linux", chdir: dir, exception: true)
      builder = RuntimeBuilder.new(platform:)
      builder.define_singleton_method(:outfit_pin) { { "url" => "https://example.invalid/ruby.tar.gz", "sha256" => "0" * 64 } }
      builder.define_singleton_method(:fetch_pin) { |_pin| archive }
      parity = Parity.new(platform:, work: File.join(dir, "work"), runtimes: File.join(dir, "no-runtimes"), out: StringIO.new, builder:)

      assert parity.reference_ruby.end_with?(File.join("reference", "ruby-x86_64_linux", "bin", platform.executable("ruby")))
    end
  end

  # A phone whose Ruby Fledge builds, which is not Outfit's revision, is
  # compared with the archive built from that pin, never Outfit's.
  def test_the_reference_of_a_phone_whose_ruby_fledge_builds_is_the_ruby_it_is_built_from
    platform = Fledge::Platform.find("x86_64-linux")
    Dir.mktmpdir do |dir|
      archive = fake_ruby_archive(dir, platform, "ruby/3.4.0")
      parity = Parity.for_phone(platform:, phone: "ios", work: File.join(dir, "work"), runtimes: File.join(dir, "no-runtimes"), out: StringIO.new, archive:)
      parity.instance_variable_get(:@builder).define_singleton_method(:fetch_pin) { |_pin| flunk "took Outfit's ruby" }

      assert parity.reference_ruby.end_with?(File.join("reference", "ruby", "3.4.0", "bin", "ruby")), parity.reference_ruby
    end
  end

  # A phone that takes Outfit's ruby is compared with Outfit's ruby for the
  # desktop, of the same release, as a desktop app is, and the archive of
  # Fledge's own Ruby is never built.
  def test_the_reference_of_a_phone_that_takes_outfits_ruby_is_outfits_ruby_for_the_desktop
    platform = Fledge::Platform.find("x86_64-linux")
    Dir.mktmpdir do |dir|
      outfit = fake_ruby_archive(dir, platform, "ruby-x86_64_linux")
      parity = Parity.for_phone(platform:, phone: "android", work: File.join(dir, "work"), runtimes: File.join(dir, "no-runtimes"), out: StringIO.new,
        archive: File.join(dir, "never-built.tar.gz"))
      parity.instance_variable_get(:@builder).define_singleton_method(:fetch_pin) { |_pin| outfit }

      assert parity.reference_ruby.end_with?(File.join("reference", "ruby-x86_64_linux", "bin", "ruby")), parity.reference_ruby
    end
  end

  def test_a_phones_stock_ruby_that_was_not_built_is_reported_with_the_script_that_builds_it
    platform = Fledge::Platform.find("x86_64-linux")
    Dir.mktmpdir do |dir|
      archive = File.join(dir, "ruby-3.4.0-x86_64-linux.tar.gz")
      parity = Parity.for_phone(platform:, phone: "ios", work: File.join(dir, "work"), runtimes: dir, out: StringIO.new, archive:)

      error = assert_raises(RuntimeError) { parity.unpack_reference }

      assert_includes error.message, archive
      assert_includes error.message, ".github/scripts/ruby-archive.sh x86_64-linux"
    end
  end

  # Where the desktop's Ruby is the one the phone is built from, the
  # reference is the runtime's, as for a desktop app.
  def test_the_reference_of_a_phone_on_a_platform_with_fledges_own_ruby_is_in_the_runtimes_archive
    platform = Fledge::Platform.find("aarch64-mingw-ucrt")
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "root", "bin"))
      File.write(File.join(dir, "root", "bin", platform.executable("ruby")), "")
      archive = File.join(dir, "runtimes", Fledge::Runtimes.file_name(platform))
      FileUtils.mkdir_p(File.dirname(archive))
      system("tar", "-czf", File.basename(archive), "-C", dir, "root", chdir: File.dirname(archive), exception: true)
      parity = Parity.new(platform:, work: File.join(dir, "work"), runtimes: File.dirname(archive), out: StringIO.new, builder: fledge_built(platform))

      assert parity.reference_ruby.end_with?(File.join("reference", "root", "bin", platform.executable("ruby")))
    end
  end

  # A platform that takes Outfit's rubies takes the opt-in one for its
  # copyleft runtime, and the check compares the app with that ruby.
  def test_the_reference_of_a_copyleft_runtime_on_outfits_ruby_is_outfits_opt_in_ruby
    platform = Fledge::Platform.find("x86_64-linux")
    pins = [false, true].map do |copyleft|
      Parity.new(platform:, copyleft:, work: "/tmp/work", runtimes: "/tmp/runtimes", out: StringIO.new)
        .instance_variable_get(:@builder).outfit_pin.fetch("url")
    end

    assert_match(/\.x86_64_linux\.tar\.gz\z/, pins.first)
    assert_match(/\.x86_64_linux_optin\.tar\.gz\z/, pins.last)
  end

  # Where the runtime's Ruby is not Outfit's, the reference is in the
  # copyleft runtime's archive, never the default runtime's.
  def test_the_reference_of_a_copyleft_runtime_is_in_its_archive
    platform = Fledge::Platform.find("aarch64-mingw-ucrt")
    Dir.mktmpdir do |dir|
      %w[default copyleft].each do |kind|
        FileUtils.mkdir_p(File.join(dir, kind, "root", "bin"))
        File.write(File.join(dir, kind, "root", "bin", platform.executable("ruby")), "")
        archive = File.join(dir, "runtimes", Fledge::Runtimes.file_name(platform, copyleft: kind == "copyleft"))
        FileUtils.mkdir_p(File.dirname(archive))
        system("tar", "-czf", File.basename(archive), "-C", File.join(dir, kind), "root", chdir: File.dirname(archive), exception: true)
      end
      FileUtils.rm(File.join(dir, "runtimes", Fledge::Runtimes.file_name(platform)))
      parity = Parity.new(platform:, copyleft: true, work: File.join(dir, "work"), runtimes: File.join(dir, "runtimes"), out: StringIO.new,
        builder: fledge_built(platform))

      assert parity.reference_ruby.end_with?(File.join("reference", "root", "bin", platform.executable("ruby")))
    end
  end

  # A builder of +platform+'s runtime whose pins name no ruby of Outfit's.
  private def fledge_built(platform)
    RuntimeBuilder.new(platform:).tap { |builder| builder.define_singleton_method(:outfit_pin) { nil } }
  end

  # The fixtures ask for no copyleft runtime, so a check of apps built on
  # one makes each project ask, after what its fledge.kdl says already.
  def test_a_copyleft_check_makes_a_project_ask_for_the_copyleft_runtime
    platform = Fledge::Platform.find("x86_64-linux")
    Dir.mktmpdir do |dir|
      FileUtils.cp_r(Parity::BUNDLED_WITH_APP, File.join(dir, "with"))
      FileUtils.mkdir_p(File.join(dir, "without"))
      copyleft = Parity.new(platform:, copyleft: true, work: dir, out: StringIO.new)
      %w[with without].each { |folder| copyleft.opt_in(File.join(dir, folder)) }

      assert_equal [true, true], %w[with without].map { |folder| Fledge::Config.load(File.join(dir, folder)).copyleft_runtime?("linux") }
      assert_equal "BundledWith", Fledge::Config.load(File.join(dir, "with")).name
    end
  end

  # An app takes its name from its folder when its fledge.kdl names none, and
  # the check finds the built app by that name.
  def test_a_copyleft_check_builds_a_copy_of_a_fixture_in_a_folder_of_the_same_name
    platform = Fledge::Platform.find("x86_64-linux")
    Dir.mktmpdir do |dir|
      copy = Parity.new(platform:, copyleft: true, work: dir, out: StringIO.new).project_for(Parity::PROBE)

      assert_equal File.join(dir, "copyleft", "parity"), copy
      assert_equal "Parity", Fledge::App.at(copy).name
      assert Fledge::Config.load(copy).copyleft_runtime?("linux")
      refute Fledge::Config.load(Parity::PROBE).copyleft_runtime?("linux")
    end
  end

  def test_a_default_check_builds_the_fixture_itself
    parity = Parity.new(platform: Fledge::Platform.find("x86_64-linux"), work: "/nowhere", out: StringIO.new)

    assert_equal Parity::PROBE, parity.project_for(Parity::PROBE)
  end

  def test_a_default_check_leaves_each_project_as_it_is
    Dir.mktmpdir do |dir|
      Parity.new(platform: Fledge::Platform.find("x86_64-linux"), work: dir, out: StringIO.new).opt_in(dir)

      assert_empty Dir.children(dir)
    end
  end

  # rake parity[PLATFORM,copyleft] passes both to the task, which refuses
  # a word that names no kind of runtime before it builds anything.
  def test_the_rake_task_passes_the_kind_of_runtime_to_the_check
    out, status = Open3.capture2e("bundle", "exec", "rake", "parity[x86_64-linux,optin]", chdir: File.expand_path("..", __dir__))

    refute_predicate status, :success?
    assert_includes out, "optin is not a kind of runtime"
  end

  private def fake_ruby_archive(dir, platform, prefix)
    FileUtils.mkdir_p(File.join(dir, "built", prefix, "bin"))
    File.write(File.join(dir, "built", prefix, "bin", platform.executable("ruby")), "")
    archive = File.join(dir, "ruby-3.4.0-#{platform.name}.tar.gz")
    system("tar", "-czf", File.basename(archive), "-C", File.join(dir, "built"), prefix.split("/").first, chdir: dir, exception: true)
    archive
  end
end
