# frozen_string_literal: true

require_relative "test_helper"

class ConfigTest < Minitest::Test
  def load(kdl)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "fledge.kdl"), kdl) if kdl
      Fledge::Config.load(dir)
    end
  end

  # Each document's refusal, as the message after the file's name. A node
  # is refused by its path and has no line. Every document that is not
  # refused as given is reported together.
  def assert_refusals(refusals)
    wrong = refusals.filter_map do |kdl, message|
      actual = begin
        load(kdl)
        "no refusal"
      rescue Fledge::Error => e
        e.message.sub(/\A.*fledge\.kdl/, "fledge.kdl")
      end
      lined = actual.match?(/fledge\.kdl:\d/)
      "#{kdl.inspect}\n  wanted #{message.inspect}\n  got    #{actual.inspect}" unless message.match?(actual) && !lined
    end
    assert_empty wrong, "refused as given:\n#{wrong.join("\n")}"
  end

  def program(kdl = 'program "a"')
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "fledge.kdl"), kdl)
      Fledge::Config::Program.from(Fledge::Config::Document.read(File.join(dir, "fledge.kdl")).one("program") || flunk)
    end
  end

  def test_no_file_is_no_configuration
    assert_equal Fledge::Config.none, load(nil)
    assert_equal Fledge::Config.none, load("")
    assert_equal Fledge::Config.none, load("// only a comment\n")
  end

  def test_reads_the_license_links_and_packages
    config = load(<<~KDL)
      license "MIT OR Apache-2.0"
      links {
          source "https://github.com/example/alibi"
          issues "https://example.com/issues"
      }
      packages {
          rubygems "alibi"
          pypi "Alibi.Checker"
          npm "@example/alibi" {
              platforms x86_64-linux arm64-darwin
              platforms x86_64-linux
          }
      }
    KDL
    assert_equal ["MIT OR Apache-2.0", "alibi", "Alibi.Checker"], [config.license, config.packages&.rubygems, config.packages&.pypi]
    assert_equal Fledge::Config::NpmPackage.new(name: "@example/alibi", platforms: %w[x86_64-linux arm64-darwin]), config.packages&.npm
    assert_equal Fledge::Config::Links.new(source: "https://github.com/example/alibi", changelog: nil, issues: "https://example.com/issues"), config.links
    assert_nil load("links {}\npackages {}\n").packages&.rubygems
  end

  def test_refuses_a_license_link_or_package_it_cannot_take
    assert_refusals(
      %(license "Apache 2.0"\n) => /fledge\.kdl: license must be an SPDX license expression/,
      %(links { home "https://example.com" }\n) => /fledge\.kdl: links: home is not a node links takes/,
      %(links { source "example.com" }\n) => /fledge\.kdl: links: source must be an http or https URL/,
      %(packages { cargo "alibi" }\n) => /fledge\.kdl: packages: cargo is not a node packages takes; it takes rubygems, npm, and pypi/,
      %(packages { npm "alibi" }\n) => /fledge\.kdl: packages: npm lists no platforms; list every platform you publish, such as npm "alibi" \{\n    platforms arm64-darwin x86_64-linux\n\}/,
      %(packages { npm "Alibi" { platforms x86_64-linux } }\n) => /fledge\.kdl: packages: npm is a package's name on npm/,
      %(packages { npm "node_modules" { platforms x86_64-linux } }\n) => /fledge\.kdl: packages: npm is a package's name on npm/,
      %(packages { npm "alibi" { platforms linux-x64 } }\n) => /fledge\.kdl: packages: npm: platforms has "linux-x64", which is not a platform: arm64-darwin,.*; write them as platforms arm64-darwin x86_64-linux\z/,
      %(packages { pypi "alibi-" }\n) => /fledge\.kdl: packages: pypi is a name on PyPI/,
      %(packages { pypi "a li" }\n) => /fledge\.kdl: packages: pypi is a name on PyPI/,
      %(packages { rubygems "-alibi" }\n) => /fledge\.kdl: packages: rubygems is a gem's name/,
      %(packages { rubygems "123" }\n) => /fledge\.kdl: packages: rubygems is a gem's name/,
      %(packages { rubygems "a li" }\n) => /fledge\.kdl: packages: rubygems is a gem's name/
    )
  end

  # Each refusal shows what to write.
  def test_a_link_or_package_written_wrong_is_shown_how_to_write_it
    assert_refusals(
      %(links "https://example.com"\n) => %r{links \{ source "https://example\.com/source" \}},
      %(links { source #true }\n) => %r{source "https://example\.com/source"},
      %(links { issues "example.com" }\n) => %r{"https://example\.com/issues"},
      %(packages "alibi"\n) => /packages \{ rubygems "alibi" \}/,
      %(packages { rubygems #true }\n) => /rubygems "alibi"/,
      %(packages { pypi #true }\n) => /pypi "alibi"/,
      %(homepage #true\n) => %r{homepage "https://example\.com/cool-app"},
      %(license #true\n) => /license "MIT"/
    )
  end

  def test_reads_a_name
    assert_equal "CoolApp", load("name CoolApp\n").name
    assert_equal "Cool App", load(%(name "Cool App"\n)).name
  end

  def test_reads_the_platforms_that_install_scripts_are_for
    asked = load("install-scripts {\n platforms arm64-darwin x86_64-linux\n platforms x86_64-linux\n}\n").install_scripts

    assert_equal %w[arm64-darwin x86_64-linux], asked&.platforms
    assert_refusals(
      "install-scripts\n" => /install-scripts lists no platforms; list every platform you publish, such as install-scripts \{\n    platforms arm64-darwin x86_64-linux\n\}/,
      "install-scripts x86_64-linux\n" => /install-scripts takes no value; write its nodes in braces, such as install-scripts \{/,
      "install-scripts { releases x }\n" => /releases/,
      "install-scripts { platforms linux }\n" => /install-scripts: platforms has "linux", which is not a platform: arm64-darwin,/
    )
  end

  # npm keeps these two names for itself, and no name that only starts
  # with one.
  def test_reads_a_name_that_starts_as_one_npm_keeps
    %w[node_modules_of favicon.icons].each do |name|
      assert_equal name, load("packages { npm \"#{name}\" { platforms x86_64-linux } }\n").packages&.npm&.name
    end
  end

  def test_reads_an_apps_identity
    config = load(<<~KDL)
      name "Hello Window"
      kind windowed
      identifier "com.example.Hello-Window"
      version "1.10"
      icon "art/icon"
      publisher "Example, Inc."
      copyright "© 2026 Example, Inc."
    KDL
    assert_equal Fledge::Config.new(name: "Hello Window", kind: "windowed", identifier: "com.example.Hello-Window", version: "1.10", build: nil,
      icon: "art/icon", publisher: "Example, Inc.", copyright: "© 2026 Example, Inc.", description: nil, long_description: nil, homepage: nil, license_file: nil, installers: nil, programs: nil, ios: nil, android: nil, linux: nil, macos: nil, windows: nil,
      file_associations: nil, build_tools: nil, ship_ignored: nil, accept_additional_license_obligations: nil, license: nil, links: nil, packages: nil, install_scripts: nil, ruby: nil), config
    assert_equal "console", load("kind console\n").kind
    assert_equal "0.1.0.pre.2", load(%(version "0.1.0.pre.2"\n)).version
  end

  # The build number, which every system with one reads.
  def test_reads_a_build_number
    assert_equal ["1.2.417", "417", nil], [%(build "1.2.417"\n), %(build "417"\n), "name A\n"].map { |text| load(text).build }
  end

  # The libraries from the developer's computer that a macOS app ships,
  # by the file names its gems' compiled files give them, once each, from
  # every libraries node in the obligations node.
  def test_reads_the_libraries_a_mac_app_ships
    config = load(%(accept-additional-license-obligations {\n    libraries "libSDL3.0.dylib" "libc++.1.dylib"\n    libraries "libSDL3.0.dylib"\n}\n))
    assert_equal ["libSDL3.0.dylib", "libc++.1.dylib"], config.accept_additional_license_obligations.libraries
    assert_equal ["libSDL3.0.dylib", "libc++.1.dylib"], config.shipped_libraries("darwin")
    assert_empty config.shipped_libraries("linux")
    assert_empty load(%(accept-additional-license-obligations {\n    opt-in-components\n}\n)).shipped_libraries("darwin")
    assert_empty load("name A\n").shipped_libraries("darwin")
  end

  # Every choice is its own, and none implies another.
  def test_each_choice_is_made_by_writing_it_and_none_implies_another
    config = load("accept-additional-license-obligations {\n    libraries \"libz.1.dylib\"\n    visual-c-runtime\n}\n")
    assert_equal [false, "local", ["libz.1.dylib"]], [config.opt_in_components?, config.visual_c_runtime, config.shipped_libraries("darwin")]
    assert_equal [true, nil], [load("accept-additional-license-obligations { opt-in-components }\n").opt_in_components?, load("name A\n").visual_c_runtime]
    assert_equal "central", load("windows {\n    visual-c-runtime central\n}\n").visual_c_runtime
  end

  def test_refuses_what_the_obligations_node_cannot_take
    assert_refusals({
      "accept-additional-license-obligations\n" => /\Afledge\.kdl: accept-additional-license-obligations takes at least one choice: opt-in-components, libraries, and visual-c-runtime; to opt in, write accept-additional-license-obligations \{ opt-in-components \}\z/,
      "accept-additional-license-obligations {\n}\n" => /takes at least one choice/,
      "accept-additional-license-obligations {\n    copyleft #true\n}\n" => /\Afledge\.kdl: accept-additional-license-obligations: copyleft is not a node accept-additional-license-obligations takes; it takes opt-in-components, libraries, and visual-c-runtime\z/,
      "accept-additional-license-obligations {\n    opt-in-components #true\n}\n" => /: opt-in-components takes no value, such as opt-in-components\z/,
      "accept-additional-license-obligations {\n    libraries 3\n}\n" => /: libraries takes strings, such as libraries "libSDL3\.0\.dylib", not 3\z/,
      "accept-additional-license-obligations {\n    libraries \"/opt/homebrew/lib/libSDL3.0.dylib\"\n}\n" => %r{: libraries has "/opt/homebrew/lib/libSDL3\.0\.dylib", which is not a macOS library's name as compiled files give it, with no folder; write them as libraries "libSDL3\.0\.dylib"\z},
      "accept-additional-license-obligations {\n    libraries \"vcruntime140.dll\"\n}\n" => /: libraries has "vcruntime140\.dll", a Windows DLL, and libraries takes macOS's alone\. .*visual-c-runtime/,
      "accept-additional-license-obligations {\n    libraries \"libz.so.1\"\n}\n" => /: libraries has "libz\.so\.1", a Linux shared library, and libraries takes macOS's alone\. .*linux \{ system-libraries "libz\.so\.1" \}\z/,
      "accept-additional-license-obligations {\n    visual-c-runtime local\n}\n" => /: visual-c-runtime takes no value, such as visual-c-runtime\z/,
      "accept-additional-license-obligations {\n    visual-c-runtime\n}\nwindows {\n    visual-c-runtime central\n}\n" => /\Afledge\.kdl: windows: visual-c-runtime is written beside visual-c-runtime in accept-additional-license-obligations.*Write only one of them\z/,
    })
  end

  # The older forms are refused with the lines to write instead.
  def test_refuses_the_older_forms_and_says_what_to_write_instead
    assert_refusals({
      "accept-additional-license-obligations #true\n" => /\Afledge\.kdl: accept-additional-license-obligations takes its choices in braces and not a value; to opt in, write accept-additional-license-obligations \{ opt-in-components \}\z/,
      "macos {\n    carried-libraries \"libSDL3.0.dylib\" \"libz.1.dylib\"\n}\n" =>
        /\Afledge\.kdl: macos: carried-libraries was replaced by accept-additional-license-obligations, .*Write accept-additional-license-obligations \{ libraries "libSDL3\.0\.dylib" "libz\.1\.dylib" \} at the top level of the file, and delete this line\z/,
      "windows {\n    visual-c-runtime local\n}\n" =>
        /\Afledge\.kdl: windows: visual-c-runtime local was replaced by accept-additional-license-obligations, .*write accept-additional-license-obligations \{ visual-c-runtime \} at the top level of the file, and delete this line\z/,
    })
  end

  # What an app says about itself: a line, paragraphs, and a web page,
  # which a program of several takes from the project.
  def test_reads_what_an_app_says_about_itself
    config = load("description \"Keeps notes\"\nlong-description \"\"\"\n    Notes.\n\n    More.\n    \"\"\"\nhomepage \"https://example.com/notes\"\nprogram \"a.rb\"\n")
    assert_equal ["Keeps notes", "Notes.\n\nMore.", "https://example.com/notes"], [config.description, config.long_description, config.homepage]
    program = config.for_program(config.programs.to_a.first)
    assert_equal ["Keeps notes", "https://example.com/notes"], [program.description, program.homepage]
  end

  # A windowed app lists the installers it wants, once each, on one
  # installers node or several, or none with a node of no values; with no
  # such node it gets every one.
  def test_reads_the_installers_a_windowed_app_wants
    assert_equal %w[dmg appimage deb], load("kind windowed\ninstallers dmg appimage dmg deb\n").installers
    assert_equal %w[dmg appimage deb], load("kind windowed\ninstallers dmg\ninstallers appimage\ninstallers deb\n").installers
    assert_equal [], load("kind windowed\ninstallers\n").installers
    assert_equal [], load("installers\n").installers
    assert_nil load("kind windowed\n").installers
  end

  # A console app can have a .deb and an .rpm, which put its commands on
  # PATH, and no other installer.
  def test_reads_the_packages_a_console_app_wants
    assert_equal %w[deb rpm], load("installers deb rpm\n").installers
    assert_equal %w[deb], load("installers deb deb\n").installers
    assert_equal %w[deb], load("kind console\ninstallers deb\n").installers
    assert_equal %w[deb], load("installers deb\nprogram a\nprogram b\n").installers
  end

  # An MSIX package's name and publisher are Partner Center's for the
  # Store, or the signing certificate's subject; msix asks for the
  # publisher, and the name defaults to the identifier.
  def test_reads_the_package_identity_of_an_msix
    config = load(<<~KDL)
      kind windowed
      identifier "com.example.Hello"
      installers nsis msix
      windows {
          msix name="12345Example.Hello" publisher="CN=1A2B3C4D-5E6F-7A8B-9C0D-1E2F3A4B5C6D"
      }
    KDL

    assert_equal %w[nsis msix], config.installers
    assert_equal Fledge::Config::Windows.new(msix_name: "12345Example.Hello", msix_publisher: "CN=1A2B3C4D-5E6F-7A8B-9C0D-1E2F3A4B5C6D",
      msix_dependencies: [], msix_allow_unsigned: true, visual_c_runtime: nil), config.windows
    refute load("windows {\n    msix allow-unsigned=#false\n}\n").windows.msix_allow_unsigned
    assert load("windows {\n    msix allow-unsigned=#true\n}\n").windows.msix_allow_unsigned
    assert_nil load(%(windows {\n    msix publisher="CN=Example, O=Example, C=US"\n}\n)).windows.msix_name
    assert_equal "central", load("windows {\n    visual-c-runtime central\n}\n").windows.visual_c_runtime
    assert_equal [nil, true], [load("windows {\n}\n").windows.msix_publisher, load("windows {\n}\n").windows.msix_allow_unsigned]
    assert_nil load("kind windowed\n").windows
  end

  # A package that needs a framework package, such as Microsoft's Windows
  # App Runtime, names it as a PackageDependency does: its name, its
  # publisher, and the oldest version that serves.
  def test_reads_the_framework_packages_an_msix_depends_on
    config = load(<<~KDL)
      windows {
          msix publisher="CN=Example" {
              dependency "Microsoft.WindowsAppRuntime.2" \\
                  publisher="CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US" \\
                  min-version="2.7.0.0"
              dependency "Example.Framework" publisher="CN=Example" min-version="1.0.0.0"
          }
      }
    KDL

    assert_equal [
      Fledge::Config::Windows::Dependency.new(name: "Microsoft.WindowsAppRuntime.2",
        publisher: "CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US", min_version: "2.7.0.0"),
      Fledge::Config::Windows::Dependency.new(name: "Example.Framework", publisher: "CN=Example", min_version: "1.0.0.0"),
    ], config.windows.msix_dependencies
    assert_equal [], load(%(windows {\n    msix publisher="CN=Example"\n}\n)).windows.msix_dependencies
  end

  # Fledge takes no position on an app's gems' licenses (2026-10-28), so
  # the entries that corrected a gem's license or said what its compiled
  # code holds are gone, and fail like any other node Fledge does not
  # know.
  def test_refuses_what_it_cannot_use
    known = "It knows name, kind, identifier, version, build, icon, publisher, copyright, description, long-description, homepage, license, links, license-file, installers, packages, install-scripts, program, ios, android, linux, macos, windows, file-association, build-tools, ruby, ship-ignored, and accept-additional-license-obligations."
    assert_refusals(
      "name [\n" => /\Afledge\.kdl: this is not KDL 2: Failed to parse KDL document\z/,
      "nmae x\n" => /\Afledge\.kdl: nmae is not a node Fledge knows\. #{known}\z/,
      "name x\nlicenses {\n    gem MIT\n}\n" => /\Afledge\.kdl: licenses is not a node Fledge knows\. #{known}\z/,
      "long_description x\n" => /\Afledge\.kdl: long_description is not a node Fledge knows\./,
      "name 3\n" => /\Afledge\.kdl: name takes a string, such as name "Cool App", not 3\z/,
      "name \"  \"\n" => /\Afledge\.kdl: name takes a string, such as name "Cool App", not "  "\z/,
      "name\n" => /\Afledge\.kdl: name takes one value, such as name "Cool App", not 0\z/,
      "name a b\n" => /\Afledge\.kdl: name takes one value, such as name "Cool App", not 2\z/,
      "name a\nname b\n" => /\Afledge\.kdl: name is given twice, and takes one value\z/,
      "name a x=1\n" => /\Afledge\.kdl: name takes no property x=\z/,
      "name a {\n    b\n}\n" => /\Afledge\.kdl: name: b has no place here; name takes no nodes in braces\z/,
      "kind gui\n" => /\Afledge\.kdl: kind must be console or windowed, not gui\z/,
      "kind #true\n" => /\Afledge\.kdl: kind takes a string, such as kind windowed, not #true\z/,
      "identifier MyCoolApp\n" => /\Afledge\.kdl: identifier must be reverse-DNS, such as "com\.example\.CoolApp": .* not MyCoolApp\z/,
      "identifier \"com.example.my_app\"\n" => /: identifier must be reverse-DNS.* not com\.example\.my_app\z/,
      "identifier \"com.#{'a' * 130}\"\n" => /: identifier must be reverse-DNS.*in at most 128 characters/,
      "version 1.2\n" => /\Afledge\.kdl: version takes a string; quote it, as in version "1\.2"\z/,
      "version 3\n" => /\Afledge\.kdl: version takes a string; quote it, as in version "3"\z/,
      "version v1\n" => /\Afledge\.kdl: version must be a version that begins with a number, such as "1\.2\.3", not "v1"\z/,
      "version #null\n" => /\Afledge\.kdl: version takes a string, such as version "1\.2\.3", not #null\z/,
      "icon 3\n" => %r{\Afledge\.kdl: icon takes a string, such as icon "icons/app", not 3\z},
      "icon \"art/icon.png\"\n" => %r{\Afledge\.kdl: icon names the icon's files without an extension, such as icon "art/icon" for art/icon\.icns, \.ico, and -16\.png to -512\.png\z},
      "icon \"../art/icon\"\n" => %r{\Afledge\.kdl: icon must name the icon's files in the project, with / between folders, such as icon "icons/app", not "\.\./art/icon"\z},
      "icon \"/art/icon\"\n" => %r{\Afledge\.kdl: icon must name the icon's files in the project, with / between folders, such as icon "icons/app", not "/art/icon"\z},
      "icon \"art\\u{0}icon\"\n" => /\Afledge\.kdl: icon names the icon's files, and a file's path holds no NUL character, not "art\\u0000icon"\z/,
      "license-file \"LICENSE\\u{0}.txt\"\n" => %r{\Afledge\.kdl: license-file must name a file in the project, with / between folders, such as license-file "LICENSE\.txt", not "LICENSE\\u0000\.txt"\z},
      "publisher #false\n" => /: publisher takes a string/,
      "copyright #true\n" => /: copyright takes a string/,
      "description \"One.\\nTwo.\"\n" => /\Afledge\.kdl: description must be one line; put the rest in long-description\z/,
      "long-description 1\n" => /: long-description takes a string/,
      "license-file \"../LICENSE\"\n" => %r{\Afledge\.kdl: license-file must name a file in the project, with / between folders, such as license-file "LICENSE\.txt", not "\.\./LICENSE"\z},
      "linux {\n    deb-changelog \"/CHANGELOG\"\n}\n" => %r{\Afledge\.kdl: linux: deb-changelog must name a file in the project, with / between folders, such as deb-changelog "CHANGELOG\.md", not "/CHANGELOG"\z},
      "linux {\n    changelog CHANGELOG\n}\n" => /\Afledge\.kdl: linux: changelog is not a node linux takes; it takes system-libraries, system-typelibs, deb-depends, deb-changelog, and rpm-depends\z/,
      "build 42\n" => /\Afledge\.kdl: build takes a string; quote it, as in build "42"\z/,
      "build \"1.2.3.4\"\n" => /\Afledge\.kdl: build must be one to three whole numbers between periods, such as "417" or "1\.2\.417", not "1\.2\.3\.4"\z/,
      "build \"1.0b2\"\n" => /: build must be one to three whole numbers between periods/,
      "build \"42\"\nbuild \"43\"\n" => /\Afledge\.kdl: build is given twice, and takes one value\z/,
      "macos {\n    build \"1.2.417\"\n}\n" => /\Afledge\.kdl: macos was replaced by build, .* Write build "1\.2\.417" at the top level of the file, and delete the macos node\z/,
      "macos {\n    build 42\n}\n" => /\Afledge\.kdl: macos was replaced by build, .* Write build "417" at the top level/,
      "macos {\n    build \"3\"\n    minimum-version \"27.0\"\n}\n" =>
        /\Afledge\.kdl: macos was replaced by build, .* Write build "3" at the top level of the file, and delete build from the macos node\z/,
      "homepage example.com\n" => %r{\Afledge\.kdl: homepage must be an http or https URL with no spaces, such as "https://example\.com/cool-app", not "example\.com"\z},
      "homepage \"https://example.com/a b\"\n" => /: homepage must be an http or https URL/,
      "kind windowed\ninstallers 3\n" => /\Afledge\.kdl: installers takes strings, such as installers dmg nsis appimage deb, not 3\z/,
      "kind windowed\ninstallers msi\n" => /\Afledge\.kdl: installers has msi, which Fledge does not build\. It builds dmg, nsis, appimage, deb, rpm, msix\.\z/,
      "installers dmg\n" => /\Afledge\.kdl: installers has dmg, which only a windowed app gets; a console app can ask for deb and rpm alone, so take out dmg\z/,
      "installers dmg deb nsis appimage msix\n" => /\Afledge\.kdl: installers has dmg, nsis, appimage, msix, which only a windowed app gets; a console app can ask for deb and rpm alone, so take out dmg, nsis, appimage, msix\z/,
      "kind windowed\ninstallers msix\n" => %r{\Afledge\.kdl: installers has msix, which needs the package's publisher, as windows \{ msix publisher="CN=Example" \}: Partner Center's Package/Identity/Publisher for the Microsoft Store, or the subject of the certificate you sign with\z},
      "kind windowed\ninstallers msix\nwindows {\n}\n" => %r{\Afledge\.kdl: installers has msix, which needs the package's publisher, as windows \{ msix publisher="CN=Example" \}: Partner Center's Package/Identity/Publisher for the Microsoft Store, or the subject of the certificate you sign with\z},
      "windows \"CN=Example\"\n" => /\Afledge\.kdl: windows takes no value; write its nodes in braces, such as windows \{ visual-c-runtime central \}\z/,
      "windows {\n    publisher CN=Example\n}\n" => /\Afledge\.kdl: windows: publisher is not a node windows takes; it takes visual-c-runtime and msix\z/,
      "windows {\n    visual-c-runtime #true\n}\n" => /\Afledge\.kdl: windows: visual-c-runtime takes a string, such as visual-c-runtime central, not #true\z/,
      "windows {\n    visual-c-runtime app\n}\n" => /: visual-c-runtime must be central, for computers that have the Visual C\+\+ Redistributable, not "app"; to copy Microsoft's DLLs from this computer into the app, write accept-additional-license-obligations \{ visual-c-runtime \}\z/,
      "windows {\n    msix allow-unsigned=\"no thanks\"\n}\n" => /\Afledge\.kdl: windows: msix allow-unsigned= takes #true or #false, such as allow-unsigned=#true, not "no thanks"\z/,
      "windows {\n    msix 1 2 publisher=\"CN=Example\"\n}\n" => /\Afledge\.kdl: windows: msix takes no value; write its properties and nodes after it, such as msix publisher="CN=Example"\z/,
      "windows {\n    msix nmae=x\n}\n" => /\Afledge\.kdl: windows: msix takes no property nmae=; it takes name=, publisher=, and allow-unsigned=\z/,
      "windows {\n    msix {\n        dependecy x\n    }\n}\n" => /\Afledge\.kdl: windows: msix: dependecy is not a node msix takes; it takes dependency\z/,
      "windows {\n    msix name=ab\n}\n" => %r{\Afledge\.kdl: windows: msix name= must be 3 to 50 letters, digits, periods, and hyphens, as an MSIX package's name is, such as Partner Center's Package/Identity/Name, not "ab"\z},
      "windows {\n    msix name=My_App\n}\n" => %r{\Afledge\.kdl: windows: msix name= must be 3 to 50 letters, digits, periods, and hyphens, as an MSIX package's name is, such as Partner Center's Package/Identity/Name, not "My_App"\z},
      "windows {\n    msix name=#{'a' * 51}\n}\n" => %r{\Afledge\.kdl: windows: msix name= must be 3 to 50 letters, digits, periods, and hyphens, as an MSIX package's name is, such as Partner Center's Package/Identity/Name, not "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"\z},
      "windows {\n    msix publisher=Example\n}\n" => %r{\Afledge\.kdl: windows: msix publisher= must be a distinguished name, such as "CN=Example": Partner Center's Package/Identity/Publisher, or the subject of the certificate you sign with, not "Example"\z},
      "windows {\n    msix publisher=3\n}\n" => /\Afledge\.kdl: windows: msix publisher= takes a string, such as publisher="CN=Example", not 3\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=\"CN=Example\"\n    }\n}\n" =>
        /\Afledge\.kdl: windows: msix: dependency "Example\.Framework" min-version= must be four whole numbers between periods, each at most 65535, such as "2\.7\.0\.0", not #null\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" min-version=\"1.0.0.0\"\n    }\n}\n" =>
        /\Afledge\.kdl: windows: msix: dependency "Example\.Framework" publisher= must be the distinguished name the dependency package's Identity has, such as dependency "Microsoft\.WindowsAppRuntime\.2" publisher="CN=Microsoft Corporation, \.\.\." min-version="2\.7\.0\.0", not #null\z/,
      "windows {\n    msix {\n        dependency publisher=\"CN=Example\" min-version=\"1.0.0.0\"\n    }\n}\n" => /\Afledge\.kdl: windows: msix: a dependency node with no package takes one value, such as dependency "Microsoft\.WindowsAppRuntime\.2" publisher="CN=Microsoft Corporation, \.\.\." min-version="2\.7\.0\.0", not 0\z/,
      "windows {\n    msix {\n        dependency ab publisher=\"CN=Example\" min-version=\"1.0.0.0\"\n    }\n}\n" =>
        /\Afledge\.kdl: windows: msix: dependency "ab" takes the name of the dependency package's Identity: 3 to 50 letters, digits, periods, and hyphens, such as dependency "Microsoft\.WindowsAppRuntime\.2" publisher="CN=Microsoft Corporation, \.\.\." min-version="2\.7\.0\.0", not "ab"\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=Example min-version=\"1.0.0.0\"\n    }\n}\n" => /\Afledge\.kdl: windows: msix: dependency "Example\.Framework" publisher= must be the distinguished name the dependency package's Identity has, such as dependency "Microsoft\.WindowsAppRuntime\.2" publisher="CN=Microsoft Corporation, \.\.\." min-version="2\.7\.0\.0", not "Example"\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=\"CN=Example\" min-version=\"1.0\"\n    }\n}\n" => /\Afledge\.kdl: windows: msix: dependency "Example\.Framework" min-version= must be four whole numbers between periods, each at most 65535, such as "2\.7\.0\.0", not "1\.0"\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=\"CN=Example\" min-version=\"1.0.0.65536\"\n    }\n}\n" => /\Afledge\.kdl: windows: msix: dependency "Example\.Framework" min-version= must be four whole numbers between periods, each at most 65535, such as "2\.7\.0\.0", not "1\.0\.0\.65536"\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=\"CN=Example\" min-version=\"1.0.0.0\" optional=#true\n    }\n}\n" =>
        /\Afledge\.kdl: windows: msix: dependency "Example\.Framework" takes no property optional=; it takes publisher= and min-version=\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=\"CN=Example\" min-version=\"1.0.0.0\"\n        dependency \"Example.Framework\" publisher=\"CN=Example\" min-version=\"2.0.0.0\"\n    }\n}\n" =>
        /\Afledge\.kdl: windows: msix lists the dependency Example\.Framework twice, which a package manifest does not allow\z/,
    )
  end

  # Each program node gives its path, name, kind, identifier, and icon, in
  # order; a name defaults to the path's file name without its extension.
  def test_reads_a_projects_programs
    config = load(<<~KDL)
      name MyGame
      version "1.0.0"
      installers dmg
      program "gui/main.rb" name=MyGame kind=windowed identifier="com.example.MyGame" icon="icons/deck"
      program "bin/cli"
      program "bin/tui.rb" name="my-game-tui"
    KDL

    program = Fledge::Config::Program
    assert_equal [
      program.new(path: "gui/main.rb", name: "MyGame", kind: "windowed", identifier: "com.example.MyGame", icon: "icons/deck"),
      program.new(path: "bin/cli", name: "cli", kind: nil, identifier: nil, icon: nil),
      program.new(path: "bin/tui.rb", name: "my-game-tui", kind: nil, identifier: nil, icon: nil),
    ], config.programs
    assert_equal [true, false, false], config.programs.to_a.map(&:windowed?)
    assert_equal %w[MyGame 1.0.0], [config.name, config.version]
    assert_equal ["dmg"], config.installers
  end

  # A windowed program with no name has none in fledge.kdl's reading:
  # Fledge::App gives it the project's, which only it knows.
  def test_a_windowed_program_with_no_name_is_left_for_the_project_to_name
    config = load(%(program "gui/main.rb" kind=windowed identifier="com.example.W"\nprogram "bin/cli"\n))

    assert_equal [nil, "cli"], config.programs.to_a.map(&:name)
    assert_nil config.for_program(config.programs.to_a.first).name
  end

  def test_reads_the_release_of_the_rubies_that_the_apps_are_built_on
    assert_equal Fledge::RubyChoice.new(repository: "outfit-rb/builds-dev", release: "1.0.1"), load(%(ruby "outfit-rb/builds-dev" release="1.0.1"\n)).ruby
    assert_nil load("name A\n").ruby
  end

  # A release is written as its number alone, and each refusal has the line
  # to write.
  def test_refuses_a_ruby_that_is_no_release_of_outfits
    builds = 'ruby "outfit-rb/builds" release="1.0.2"'
    one = "one that https://github.com/outfit-rb/builds/releases lists"
    assert_refusals(
      %(ruby "outfit-rb/builds" release="v1.0.1"\n) => %r{\Afledge\.kdl: ruby release= must be a release's number alone, #{one}, as in ruby "outfit-rb/builds" release="1\.0\.1", not "v1\.0\.1"\z},
      %(ruby "outfit-rb/builds" release="latest"\n) => /\Afledge\.kdl: ruby release= must be a release's number alone, #{one}, as in #{builds}, not "latest"\z/,
      %(ruby "outfit-rb/builds" release="1.0.2\\n"\n) => /\Afledge\.kdl: ruby release= must be a release's number alone, #{one}, as in #{builds}, not "1\.0\.2\\n"\z/,
      %(ruby "outfit-rb/builds-dev" release="1.0"\n) => %r{lists, as in ruby "outfit-rb/builds-dev" release="1\.0\.2", not "1\.0"\z},
      %(ruby "outfit-rb/builds" release=1.0\n) => /\Afledge\.kdl: ruby release= takes a string, such as #{builds}, not 1\.0\z/,
      %(ruby "outfit-rb/builds"\n) => %r{\Afledge\.kdl: ruby needs release=, the number of a release that https://github\.com/outfit-rb/builds/releases lists, as in #{builds}\z},
      %(ruby "outfit-rb/builds" version="1.0.2"\n) => /\Afledge\.kdl: ruby takes no property version=; it takes release=\z/,
      %(ruby "1.0.2"\n) => %r{\Afledge\.kdl: ruby takes one of Outfit's repositories, outfit-rb/builds or outfit-rb/builds-dev, as in #{builds}, not "1\.0\.2"\z},
      "ruby release=\"1.0.2\"\n" => /\Afledge\.kdl: ruby takes one value, such as #{builds}, not 0\z/,
      "#{builds}\n#{builds}\n" => /\Afledge\.kdl: ruby is given twice, and takes one value\z/,
    )
  end

  # A program's configuration is the project's with the program's own
  # name, kind, identifier, and icon.
  def test_a_programs_configuration_is_the_projects_with_its_own_identity
    config = load(%(version "2.0"\npublisher Me\nprogram "w.rb" name=W kind=windowed identifier="com.example.W" icon=art\n))

    assert_equal Fledge::Config.new(name: "W", kind: "windowed", identifier: "com.example.W", version: "2.0", build: nil, icon: "art",
      publisher: "Me", copyright: nil, description: nil, long_description: nil, homepage: nil, license_file: nil, installers: nil, programs: nil, ios: nil, android: nil, linux: nil, macos: nil, windows: nil,
      file_associations: nil, build_tools: nil, ship_ignored: nil, accept_additional_license_obligations: nil, license: nil, links: nil, packages: nil, install_scripts: nil, ruby: nil), config.for_program(config.programs.to_a.first)
  end

  # A refusal names the node by its path, and by its first value where
  # its name comes more than once under one parent, so that the second of
  # two says which of them it means, with no line to count down to.
  def test_names_a_refused_node_by_its_path_and_by_what_identifies_it_where_its_name_repeats
    windowed = "kind windowed\nidentifier \"com.example.A\"\n"
    assert_refusals(
      # program, by its entry; with none, by its lack of one
      "program \"bin/one\"\nprogram \"bin/two\" paht=x\n" => %r{\Afledge\.kdl: program "bin/two" takes no property paht=; },
      "program \"bin/one\" paht=x\nprogram \"bin/two\"\n" => %r{\Afledge\.kdl: program "bin/one" takes no property paht=; },
      "program \"bin/one\"\nprogram name=two\n" => %r{\Afledge\.kdl: a program node with no entry takes one value, such as program "bin/cli", not 0\z},
      "program \"bin/one\"\nprogram 3\n" => /\Afledge\.kdl: program 3 takes the program's file in the project/,
      # file-association, by its name, and a node in its braces by that and its own name
      "#{windowed}file-association Text {\n    extensions txt\n}\nfile-association Image kind=x\n" => /\Afledge\.kdl: file-association "Image" takes no property kind=; /,
      "#{windowed}file-association Text {\n    extensions txt\n}\nfile-association Image {\n    extensions \".png\"\n}\n" =>
        /\Afledge\.kdl: file-association "Image": extensions has "\.png", which is not an extension without the dot; /,
      "#{windowed}file-association Text {\n    extensions txt\n}\nfile-association {\n    extensions md\n}\n" => /\Afledge\.kdl: a file-association node with no name takes one value, /,
      "#{windowed}file-association {\n    extensions md\n    mime-types text\n}\n" => /\Afledge\.kdl: a file-association node with no name takes one value, /,
      # dependency, by its package, in the nodes that hold it
      "windows {\n    msix {\n        dependency \"A.One\" publisher=\"CN=Example\" min-version=\"1.0.0.0\"\n        dependency \"A.Two\" publisher=\"CN=Example\" min-version=\"1.0\"\n    }\n}\n" =>
        /\Afledge\.kdl: windows: msix: dependency "A\.Two" min-version= must be four whole numbers /,
      "windows {\n    msix {\n        dependency \"A.One\" publisher=\"CN=Example\" min-version=\"1.0.0.0\"\n        dependency publisher=\"CN=Example\" min-version=\"1.0.0.0\"\n    }\n}\n" =>
        /\Afledge\.kdl: windows: msix: a dependency node with no package takes one value, /,
      # a node that comes once is named by its path alone
      "linux {\n    deb-changelog 3\n}\n" => /\Afledge\.kdl: linux: deb-changelog takes a string, /,
      # a node that comes twice, by its name
      "installers dmg\ninstallers 3\n" => /\Afledge\.kdl: installers takes strings, /,
      "name a\nname b\n" => /\Afledge\.kdl: name is given twice, and takes one value\z/
    )
  end

  def test_refuses_programs_it_cannot_ship
    assert_refusals(
      "program\n" => %r{\Afledge\.kdl: a program node with no entry takes one value, such as program "bin/cli", not 0\z},
      "program a b\n" => %r{\Afledge\.kdl: program "a" takes one value, such as program "bin/cli", not 2\z},
      "program name=cli\n" => %r{\Afledge\.kdl: a program node with no entry takes one value, such as program "bin/cli", not 0\z},
      "program a\nprogram 3\n" => %r{\Afledge\.kdl: program 3 takes the program's file in the project, such as program "bin/cli", not 3\z},
      "program \"../elsewhere/cli\"\n" => %r{\Afledge\.kdl: program "\.\./elsewhere/cli" must name a file in the project, with / between folders, such as program "bin/cli"\z},
      "program \"/usr/bin/cli\"\n" => %r{\Afledge\.kdl: program "/usr/bin/cli" must name a file in the project, with / between folders, such as program "bin/cli"\z},
      "program \"bin\\\\cli\"\n" => %r{\Afledge\.kdl: program "bin\\\\cli" must name a file in the project, with / between folders, such as program "bin/cli"\z},
      "program \"bin/cli \"\n" => %r{\Afledge\.kdl: program "bin/cli " must name a file in the project, with / between folders, such as program "bin/cli"\z},
      "program \"bin\\u{0}cli\"\n" => %r{\Afledge\.kdl: program "bin\\u0000cli" must name a file in the project, with / between folders, such as program "bin/cli"\z},
      "program \"bin/cli\" icon=\"../art\"\n" => %r{\Afledge\.kdl: program "bin/cli" icon= must name the icon's files in the project, with / between folders, such as icon="icons/app", not "\.\./art"\z},
      "program \"bin/cli\" icon=\"art\\u{0}icon\"\n" => %r{\Afledge\.kdl: program "bin/cli" icon= names the icon's files, and a file's path holds no NUL character, not "art\\u0000icon"\z},
      "program \"bin/cli\" paht=x\n" => %r{\Afledge\.kdl: program "bin/cli" takes no property paht=; it takes name=, kind=, identifier=, and icon=\z},
      "program \"bin/cli\" {\n    name x\n}\n" => %r{\Afledge\.kdl: program "bin/cli": name has no place here; program takes no nodes in braces\z},
      "program \"bin/cli\" kind=gui\n" => %r{\Afledge\.kdl: program "bin/cli" kind= must be console or windowed, not gui\z},
      "program \"bin/cli\" name=3\n" => %r{\Afledge\.kdl: program "bin/cli" name= takes a string, such as name="cool", not 3\z},
      "program \"bin/cli\" identifier=cli\n" => %r{\Afledge\.kdl: program "bin/cli" identifier= must be reverse-DNS, such as "com\.example\.CoolApp": letters, digits, and hyphens, in two or more parts between dots, in at most 128 characters, not cli\z},
      "program \"bin/cli\" icon=\"cli.png\"\n" => %r{\Afledge\.kdl: program "bin/cli" icon= names the icon's files without an extension, such as icon="cli" for cli\.icns, \.ico, and -16\.png to -512\.png\z},
      "program \"a/cli\"\nprogram \"b/CLI.rb\"\n" => %r{\Afledge\.kdl: a/cli and b/CLI\.rb are both named cli; give each its own\z},
      "program a identifier=\"com.example.A\"\nprogram b identifier=\"com.example.a\"\n" =>
        /\Afledge\.kdl: a and b are both identified as com\.example\.A; give each its own\z/,
      "program a kind=windowed identifier=\"com.example.A\"\nprogram b kind=windowed identifier=\"com.example.B\"\n" =>
        /\Afledge\.kdl: a and b are both windowed, and a project has one windowed program; build another on its own, with fledge build b\z/,
      "program a\nkind windowed\n" => /\Afledge\.kdl: kind belongs to each program, since the project has program nodes; write it as kind= on the program it describes\z/,
      "identifier \"com.example.A\"\nprogram a\n" => /\Afledge\.kdl: identifier belongs to each program, since the project has program nodes; write it as identifier= on the program it describes\z/,
      "icon art\nprogram a\n" => /\Afledge\.kdl: icon belongs to each program, since the project has program nodes; write it as icon= on the program it describes\z/,
      "installers dmg\nprogram a\n" => /\Afledge\.kdl: installers has dmg, which only a windowed app gets; a console app can ask for deb and rpm alone, so take out dmg\z/,
    )
  end

  # A windowed program among them is what installers are for.
  def test_installers_need_a_windowed_program
    assert_equal ["dmg"], load(%(installers dmg\nprogram a\nprogram b kind=windowed identifier="com.example.B"\n)).installers
  end

  # ios and android each name the folder of host files that fledge ios
  # project or fledge android project copies over the project it writes.
  # The folder is checked when that phone's project is built, so a
  # desktop build never needs it.
  def test_reads_each_phones_host
    config = load(%(ios {\n    host "host/ios"\n}\nandroid {\n    host "host/android"\n}\n))

    assert_equal Fledge::Config::Phone.new(host: "host/ios", host_gem: nil, host_libraries: []), config.ios
    assert_equal Fledge::Config::Phone.new(host: "host/android", host_gem: nil, host_libraries: []), config.android
    assert_equal [nil, nil], [load("ios {\n}\n").ios&.host, load("name a\n").android]
    assert_equal "missing", load("ios {\n    host missing\n}\n").ios&.host, "the folder is a phone build's to check"
    assert_equal config.ios, config.for_program(program).ios
  end

  # With gem=, the folder is in a gem the app locks, which is a phone
  # build's to find too.
  def test_reads_the_gem_a_phones_host_is_in
    config = load(%(ios {\n    host "phone/ios" gem="cool_views"\n}\nandroid {\n    host "host/android"\n}\n))

    assert_equal [["phone/ios", "cool_views"], ["host/android", nil]], [config.ios, config.android].map { |phone| [phone&.host, phone&.host_gem] }
  end

  def test_refuses_a_host_it_cannot_take_from_a_gem
    assert_refusals(
      "ios {\n    host gem=\"cool_views\"\n}\n" => %r{\Afledge\.kdl: ios: host takes one value, such as host "phone/ios" gem="cool_views", not 0\z},
      "ios {\n    host gem=\"cool_views\" path=\"phone/ios\"\n}\n" => /\Afledge\.kdl: ios: host takes no property path=; it takes gem=\z/,
      "android {\n    host \"../android\" gem=\"cool_views\"\n}\n" =>
        %r{\Afledge\.kdl: android: host must name a folder in the gem, with / between folders, such as host "phone/android" gem="cool_views", not "\.\./android"\z},
      "ios {\n    host \"/phone/ios\" gem=\"cool_views\"\n}\n" => %r{: host must name a folder in the gem, .*, not "/phone/ios"\z},
      "ios {\n    host \"phone/ios\" gem=\"cool_views 1.2\"\n}\n" =>
        /\Afledge\.kdl: ios: host gem= must be the name of a gem the app locks, such as gem="cool_views", not "cool_views 1\.2"\z/,
      "ios {\n    host \"phone/ios\" gem=\"../cool_views\"\n}\n" => %r{: host gem= must be the name of a gem the app locks, .*, not "\.\./cool_views"\z},
      "ios {\n    host \"phone/ios\" gem=#true\n}\n" => /: host gem= takes a string, such as gem="cool_views", not #true\z/,
    )
  end

  def test_refuses_a_host_it_cannot_copy
    assert_refusals(
      "ios \"host/ios\"\n" => %r{\Afledge\.kdl: ios takes no value; write its nodes in braces, such as ios \{ host "host/ios" \}\z},
      "android host\n" => %r{\Afledge\.kdl: android takes no value; write its nodes in braces, such as android \{ host "host/android" \}\z},
      "ios {\n    hots \"host/ios\"\n}\n" => /\Afledge\.kdl: ios: hots is not a node ios takes; it takes host\z/,
      "ios {\n    host-libraries \"libSDL3.so\"\n}\n" => /\Afledge\.kdl: ios: host-libraries is not a node ios takes; it takes host\z/,
      "android {\n    hots \"host/android\"\n}\n" => /\Afledge\.kdl: android: hots is not a node android takes; it takes host and host-libraries\z/,
      "ios {\n    host 3\n}\n" => %r{\Afledge\.kdl: ios: host takes a string, such as host "host/ios", not 3\z},
      "android {\n    host \"../shared/android\"\n}\n" =>
        %r{\Afledge\.kdl: android: host must name a folder in the project, with / between folders, such as host "host/android", not "\.\./shared/android"\z},
      "ios {\n    host \"/Users/me/host\"\n}\n" => %r{\Afledge\.kdl: ios: host must name a folder in the project, with / between folders, such as host "host/ios", not "/Users/me/host"\z},
      "ios {\n    host \".\"\n}\n" => %r{\Afledge\.kdl: ios: host must name a folder in the project, with / between folders, such as host "host/ios", not "\."\z},
      "ios {\n    host \"host/\"\n}\n" => %r{\Afledge\.kdl: ios: host must name a folder in the project, with / between folders, such as host "host/ios", not "host/"\z},
    )
  end

  # android names, once each, the native libraries the app's
  # host adds to the APK through its own Gradle dependencies, each a
  # name Android's package installer extracts, lib*.so.
  def test_reads_the_libraries_an_android_host_adds
    config = load(%(android {\n    host-libraries "libSDL3.so" "libc++_shared.so" "libSDL3.so"\n}\n))

    assert_equal Fledge::Config::Phone.new(host: nil, host_gem: nil, host_libraries: %w[libSDL3.so libc++_shared.so]), config.android
    assert_equal [], load(%(android {\n    host "host/android"\n}\n)).android&.host_libraries
    assert_equal [], load("android {\n    host-libraries\n}\n").android&.host_libraries
  end

  def test_refuses_a_host_library_android_would_not_extract
    assert_refusals(
      "android {\n    host-libraries 3\n}\n" => /\Afledge\.kdl: android: host-libraries takes strings, such as host-libraries "libSDL3\.so", not 3\z/,
      "android {\n    host-libraries \"libc.so.6\"\n}\n" =>
        /\Afledge\.kdl: android: host-libraries has "libc\.so\.6", which is not a name Android extracts from an APK: name a library lib\*\.so, with no folder; write them as host-libraries "libSDL3\.so"\z/,
      "android {\n    host-libraries \"SDL3.so\"\n}\n" => /: host-libraries has "SDL3\.so", which is not a name Android extracts/,
      "android {\n    host-libraries \"lib/x86_64/libSDL3.so\"\n}\n" => %r{: host-libraries has "lib/x86_64/libSDL3\.so", which is not},
    )
  end

  # The libraries a project's gems load from the Linux distribution, by the
  # names their compiled files give them, once each.
  def test_reads_the_system_libraries_a_projects_gems_load_on_linux
    config = load(%(linux {\n    system-libraries "libwebkit2gtk-4.1.so.0" "libgtk-3.so.0" "libwebkit2gtk-4.1.so.0"\n}\n))

    assert_equal Fledge::Config::Linux.new(system_libraries: %w[libwebkit2gtk-4.1.so.0 libgtk-3.so.0], system_typelibs: [], deb_depends: [], deb_changelog: nil, rpm_depends: []), config.linux
    assert_equal [], load("linux {\n    system-libraries\n}\n").linux&.system_libraries
    assert_equal [], load("linux {\n}\n").linux&.system_libraries
    assert_nil load("name a\n").linux
    assert_equal %w[libc.musl-x86_64.so.1 libstdc++.so.6 libfoo.so],
      load(%(linux {\n    system-libraries "libc.musl-x86_64.so.1" "libstdc++.so.6" "libfoo.so"\n}\n)).linux&.system_libraries
    assert_equal "CHANGELOG.md", load(%(linux {\n    deb-changelog "CHANGELOG.md"\n}\n)).linux&.deb_changelog
    assert_equal config.linux, config.for_program(program).linux
    listed = %w[libwebkit2gtk-4.1.so.0 libgtk-3.so.0]
    assert_equal [listed, listed, [], []], %w[linux linux-musl darwin windows].map { |system| config.system_libraries(system) }
    assert_equal [], Fledge::Config.none.system_libraries("linux")
  end

  # A library that every Linux with glibc has is listed for musl's sake, so
  # only an app for musl asks its distribution for it.
  def test_a_listed_library_that_every_glibc_linux_has_is_asked_of_musl_alone
    config = load(%(linux {\n    system-libraries "libgcc_s.so.1" "libgtk-3.so.0" "libz.so.1"\n}\n))

    assert_equal %w[libgtk-3.so.0], config.system_libraries("linux")
    assert_equal %w[libgcc_s.so.1 libgtk-3.so.0 libz.so.1], config.system_libraries("linux-musl")
  end

  # ADR 111: a project opts in once, for every platform, and #false is no
  # way to say it hasn't: a project that hasn't opted in writes nothing.
  def test_a_project_opts_in_for_every_platform_with_one_node
    assert load("accept-additional-license-obligations { opt-in-components }\n").opt_in_components?
    refute load("linux {\n    system-libraries \"libgtk-3.so.0\"\n}\n").opt_in_components?
    refute load(nil).opt_in_components?
    assert load("accept-additional-license-obligations { opt-in-components }\n").accept_additional_license_obligations
    assert_nil load("name x\n").accept_additional_license_obligations
  end

  def test_refuses_an_opt_in_given_twice
    assert_refusals({
      "accept-additional-license-obligations { opt-in-components }\naccept-additional-license-obligations { opt-in-components }\n" =>
        /\Afledge\.kdl: accept-additional-license-obligations is given twice, and takes one value\z/,
    })
  end

  # The node that chose one system's runtime is refused wherever it is
  # written, whatever its value, with the line to write instead.
  def test_refuses_the_opt_in_runtime_node_and_says_what_to_write_instead
    instead = "copyleft-runtime was replaced by accept-additional-license-obligations, which opts in every platform of the project. " \
      "To opt in, write accept-additional-license-obligations { opt-in-components } at the top level of the file. Either way, delete this line"
    %w[#true #false 1].each do |value|
      refusals = { "copyleft-runtime #{value}\n" => "fledge.kdl: #{instead}" }
      %w[linux windows macos ios android].each do |system|
        refusals["#{system} {\n    copyleft-runtime #{value}\n}\n"] = "fledge.kdl: #{system}: #{instead}"
      end
      assert_refusals(refusals.transform_values { |message| /\A#{Regexp.escape(message)}\z/ })
    end
  end

  # The relationships a .deb's Depends gains for what the app's Ruby
  # opens by itself, as Debian Policy 7.1 writes them,
  # once each, on Linux only.
  def test_reads_the_deb_dependencies_a_projects_ruby_needs_on_linux
    config = load(%(linux {\n    deb-depends "libgtk-4-1" "libadwaita-1-0 (>= 1.4)" "libfoo1t64 | libfoo1" "libgtk-4-1" "libc6:any (>> 2.30)"\n}\n))

    assert_equal ["libgtk-4-1", "libadwaita-1-0 (>= 1.4)", "libfoo1t64 | libfoo1", "libc6:any (>> 2.30)"], config.linux&.deb_depends
    assert_equal [], load("linux {\n    deb-depends\n}\n").linux&.deb_depends
    assert_equal [], load(%(linux {\n    system-libraries "libgtk-4.so.1"\n}\n)).linux&.deb_depends
    assert_equal [config.linux.deb_depends, [], []], %w[linux darwin windows].map { |os| config.deb_depends(os) }
    assert_equal [], Fledge::Config.none.deb_depends("linux")
  end

  # What an .rpm requires for the same, by the names of Fedora's packages, as
  # rpm writes a package and its version.
  def test_reads_the_rpm_dependencies_a_projects_ruby_needs_on_linux
    config = load(%(linux {\n    rpm-depends "gtk4" "libadwaita >= 1.4" "(libsoup3 or libsoup)" "gtk4" "libgtk-4.so.1()(64bit)" "webkit2gtk4.1"\n}\n))

    assert_equal ["gtk4", "libadwaita >= 1.4", "(libsoup3 or libsoup)", "libgtk-4.so.1()(64bit)", "webkit2gtk4.1"], config.linux&.rpm_depends
    assert_equal [], load("linux {\n    deb-depends \"libgtk-4-1\"\n}\n").linux&.rpm_depends
    assert_equal [config.linux.rpm_depends, [], []], %w[linux darwin windows].map { |os| config.rpm_depends(os) }
    assert_equal [], Fledge::Config.none.rpm_depends("linux")
  end

  def test_refuses_an_rpm_dependency_that_is_not_a_package
    soname = /\Afledge\.kdl: linux: rpm-depends has "libgtk-4\.so\.1", which is a library's soname and not a package: name the package that provides it, such as "gtk4" for libgtk-4\.so\.1\z/
    form = /, which is not a package and, if it has one, its version: name it as Fedora's packages do, such as "gtk4 >= 4\.6" or "\(libsoup3 or libsoup\)"\z/
    refused = ["gtk4 (>= 4.6)", "gtk4>=4.6", "gtk4, pango", "gtk4 | gtk3", "gtk4 or gtk3", "(gtk4)", "gtk4 >=", " gtk4", "", "-gtk4", "/usr/bin/env", "(gtk4 or libgtk-3.so.0)"]
    assert_refusals(refused.to_h { |value| ["linux {\n    rpm-depends \"#{value}\"\n}\n", form] }
      .merge("linux {\n    rpm-depends \"libgtk-4.so.1\"\n}\n" => soname, "linux {\n    rpm-depends 3\n}\n" => /: rpm-depends takes strings, such as rpm-depends "gtk4", not 3\z/))
  end

  # The GObject introspection data a project's gems load from the Linux
  # distribution by name while the app runs, each as libgirepository
  # names a typelib, its namespace and version, once each.
  def test_reads_the_system_typelibs_a_projects_gems_load_on_linux
    config = load(%(linux {\n    system-typelibs "Gtk-4.0" "GdkPixbuf-2.0" "cairo-1.0" "HarfBuzz-0.0" "Gtk-4.0"\n}\n))

    assert_equal Fledge::Config::Linux.new(system_libraries: [], system_typelibs: %w[Gtk-4.0 GdkPixbuf-2.0 cairo-1.0 HarfBuzz-0.0], deb_depends: [], deb_changelog: nil, rpm_depends: []),
      config.linux
    assert_equal [], load("linux {\n    system-typelibs\n}\n").linux&.system_typelibs
    assert_equal [%w[Gtk-4.0 GdkPixbuf-2.0 cairo-1.0 HarfBuzz-0.0], [], []], %w[linux darwin windows].map { |os| config.system_typelibs(os) }
    assert_equal [], Fledge::Config.none.system_typelibs("linux")
  end

  def test_refuses_a_system_typelib_that_is_not_a_namespace_and_its_version
    assert_refusals(
      "linux {\n    system-typelibs 4\n}\n" => /\Afledge\.kdl: linux: system-typelibs takes strings, such as system-typelibs "Gtk-4\.0", not 4\z/,
      "linux {\n    system-typelibs Gtk\n}\n" =>
        /\Afledge\.kdl: linux: system-typelibs has "Gtk", which is not a namespace and its version, as its typelib file is named less \.typelib; write them as system-typelibs "Gtk-4\.0"\z/,
      "linux {\n    system-typelibs \"Gtk-4.0.typelib\"\n}\n" => /: system-typelibs has "Gtk-4\.0\.typelib", which is not a namespace and its version/,
      "linux {\n    system-typelibs \"/usr/lib/girepository-1.0/Gtk-4.0\"\n}\n" => /: system-typelibs has ".+", which is not a namespace/,
      "linux {\n    system-typelibs \"Gtk-4\"\n}\n" => /: system-typelibs has "Gtk-4", which is not a namespace/,
      "linux {\n    system-typelibs \"gir1.2-gtk-4.0\"\n}\n" => /: system-typelibs has "gir1\.2-gtk-4\.0", which is not a namespace/,
      "linux {\n    system-typelibs \"Gtk-4.0 \"\n}\n" => /: system-typelibs has "Gtk-4\.0 ", which is not a namespace/,
    )
  end

  def test_refuses_a_deb_dependency_that_is_not_a_relationship
    assert_refusals(
      "linux {\n    deb-depends 4\n}\n" => /\Afledge\.kdl: linux: deb-depends takes strings, such as deb-depends "libgtk-4-1", not 4\z/,
      "linux {\n    deb-depends \"libgtk-4.so.1\"\n}\n" =>
        /\Afledge\.kdl: linux: deb-depends has "libgtk-4\.so\.1", which is a library's soname and not a package: name the package that provides it, such as "libgtk-4-1" for libgtk-4\.so\.1\z/,
      "linux {\n    deb-depends \"libfoo1 | libfoo.so.1\"\n}\n" => /: deb-depends has "libfoo1 \| libfoo\.so\.1", which is a library's soname/,
      "linux {\n    deb-depends \"\"\n}\n" => /: deb-depends has "", which is not a package and, if it has one, its version/,
      "linux {\n    deb-depends LibGTK\n}\n" =>
        /: deb-depends has "LibGTK", which is not a package and, if it has one, its version: name it as Debian Policy 7\.1 does, such as "libgtk-4-1 \(>= 4\.6\)" or "libfoo1t64 \| libfoo1"\z/,
      "linux {\n    deb-depends a\n}\n" => /: deb-depends has "a"/,
      "linux {\n    deb-depends \"libgtk-4-1, libadwaita-1-0\"\n}\n" => /: deb-depends has "libgtk-4-1, libadwaita-1-0"/,
      "linux {\n    deb-depends \"libgtk-4-1 (>= )\"\n}\n" => /: deb-depends has "libgtk-4-1 \(>= \)"/,
      "linux {\n    deb-depends \"libgtk-4-1 (> 4)\"\n}\n" => /: deb-depends has "libgtk-4-1 \(> 4\)"/,
      "linux {\n    deb-depends \"libgtk-4-1 |\"\n}\n" => /: deb-depends has "libgtk-4-1 \|"/,
      "linux {\n    deb-depends \"libgtk-4-1\\n\"\n}\n" => /: deb-depends has "libgtk-4-1\\n"/,
    )
  end

  def test_refuses_a_system_library_that_is_not_a_librarys_name
    assert_refusals(
      "linux \"libpng16.so.16\"\n" => /\Afledge\.kdl: linux takes no value; write its nodes in braces, such as linux \{ system-libraries "libgtk-3\.so\.0" \}\z/,
      "linux {\n    libraries \"libpng16.so.16\"\n}\n" => /\Afledge\.kdl: linux: libraries is not a node linux takes; it takes system-libraries, system-typelibs, deb-depends, deb-changelog, and rpm-depends\z/,
      "linux {\n    system-libraries 3\n}\n" => /\Afledge\.kdl: linux: system-libraries takes strings/,
      "linux {\n    system-libraries \"/usr/lib/libpng16.so.16\"\n}\n" =>
        %r{\Afledge\.kdl: linux: system-libraries has "/usr/lib/libpng16\.so\.16", which is not a library's name as compiled files give it, with no folder; write them as system-libraries "libgtk-3\.so\.0"\z},
      "linux {\n    system-libraries libpng16\n}\n" => /: system-libraries has "libpng16", which is not a library's name/,
      "linux {\n    system-libraries \"libpng16-16t64\"\n}\n" => /: system-libraries has "libpng16-16t64", which is not a library's name/,
      "linux {\n    system-libraries \"libpng16.so.16 \"\n}\n" => /: system-libraries has "libpng16\.so\.16 ", which is not a library's name/,
    )
  end

  # The files and folders a windowed app opens: a viewer of
  # each unless it says editor, each list once each, and the list kept
  # for each program, where the windowed one declares it.
  def test_reads_the_files_and_folders_a_windowed_app_opens
    config = load(<<~KDL)
      kind windowed
      identifier "com.example.A"
      file-association "Project folder" folders=#true
      file-association "Project archive" role=editor {
          extensions zip ZIP
          extensions zip
          mime-types "application/zip"
          content-types "public.zip-archive"
      }
      file-association "Lota game" defines-type=#true {
          extensions lota
          mime-types "application/x-lota-game"
      }
    KDL

    association = Fledge::Config::FileAssociation
    assert_equal [
      association.new(name: "Project folder", role: "viewer", extensions: [], mime_types: [], content_types: [], folders: true, defines_type: false),
      association.new(name: "Project archive", role: "editor", extensions: %w[zip ZIP], mime_types: ["application/zip"],
        content_types: ["public.zip-archive"], folders: false, defines_type: false),
      association.new(name: "Lota game", role: "viewer", extensions: ["lota"], mime_types: ["application/x-lota-game"],
        content_types: [], folders: false, defines_type: true),
    ], config.file_associations
    assert_equal config.file_associations, config.for_program(program).file_associations
    assert_nil load("kind windowed\nidentifier \"com.example.A\"\n").file_associations
    windowed = %(program a kind=windowed identifier="com.example.A"\nprogram b\n)
    assert_equal 1, load(%(#{windowed}file-association Text {\n    mime-types "text/plain"\n}\n)).file_associations&.size
  end

  def test_refuses_file_associations_it_cannot_declare
    windowed = "kind windowed\nidentifier \"com.example.A\"\n"
    assert_refusals(
      "file-association Text {\n    extensions txt\n}\n" =>
        /\Afledge\.kdl: file-association "Text" is for a windowed app only, since only a windowed app opens files and folders a person gives it; leave it out, or make the app windowed\z/,
      "#{windowed}file-association {\n    extensions txt\n}\n" => /\Afledge\.kdl: a file-association node with no name takes one value, such as file-association "Project folder" folders=#true, not 0\z/,
      "#{windowed}file-association Text {\n    extension txt\n}\n" =>
        /\Afledge\.kdl: file-association "Text": extension is not a node file-association takes; it takes extensions, mime-types, and content-types\z/,
      "#{windowed}file-association Text kind=x\n" => /\Afledge\.kdl: file-association "Text" takes no property kind=; it takes role=, folders=, and defines-type=\z/,
      "#{windowed}file-association \" \" {\n    extensions txt\n}\n" => /\Afledge\.kdl: file-association " " takes the kind of document a person sees, such as file-association "Project folder" folders=#true, not " "\z/,
      "#{windowed}file-association Text role=owner {\n    extensions txt\n}\n" => /\Afledge\.kdl: file-association "Text" role= must be viewer or editor, not owner\z/,
      "#{windowed}file-association Text {\n    extensions \".txt\"\n}\n" =>
        /\Afledge\.kdl: file-association "Text": extensions has "\.txt", which is not an extension without the dot; write them as extensions zip txt\z/,
      "#{windowed}file-association Text {\n    extensions \"tar.gz\"\n}\n" => /: extensions has "tar\.gz", which is not an extension/,
      "#{windowed}file-association Text {\n    mime-types text\n}\n" => %r{\Afledge\.kdl: file-association "Text": mime-types has "text", which is not a MIME type; write them as mime-types "application/zip"\z},
      "#{windowed}file-association Text {\n    content-types text\n}\n" => /: content-types has "text", which is not a uniform type identifier; write them as content-types "public\.zip-archive"\z/,
      "#{windowed}file-association Text folders=\"yes please\"\n" => /\Afledge\.kdl: file-association "Text" folders= takes #true or #false, such as folders=#true, not "yes please"\z/,
      "#{windowed}file-association Text\n" =>
        /\Afledge\.kdl: file-association "Text" has nothing to open: give it extensions, mime-types, or content-types in its braces, or folders=#true\z/,
      "#{windowed}file-association Text folders=#false {\n    extensions\n}\n" => /\Afledge\.kdl: file-association "Text" has nothing to open: give it extensions, mime-types, or content-types in its braces, or folders=#true\z/,
      "#{windowed}file-association Text {\n    extensions txt\n}\nfile-association Both folders=#true {\n    extensions txt\n}\n" =>
        /\Afledge\.kdl: file-association "Both" has folders=#true and files; give the files a file-association of their own\z/,
      "#{windowed}file-association Game defines-type=\"yes please\" {\n    extensions game\n    mime-types \"application/x-game\"\n}\n" =>
        /\Afledge\.kdl: file-association "Game" defines-type= takes #true or #false, such as defines-type=#true, not "yes please"\z/,
      "#{windowed}file-association Game defines-type=#true {\n    mime-types \"application/x-game\"\n}\n" =>
        %r{\Afledge\.kdl: file-association "Game" defines a type, so give it the extensions its files end in and its one MIME type, such as extensions game and mime-types "application/x-game" in its braces\z},
      "#{windowed}file-association Game defines-type=#true {\n    extensions game\n}\n" => %r{\Afledge\.kdl: file-association "Game" defines a type, so give it the extensions its files end in and its one MIME type, such as extensions game and mime-types "application/x-game" in its braces\z},
      "#{windowed}file-association Game defines-type=#true {\n    extensions game\n    mime-types \"application/x-game\" \"application/x-game2\"\n}\n" =>
        %r{\Afledge\.kdl: file-association "Game" defines a type, so give it the extensions its files end in and its one MIME type, such as extensions game and mime-types "application/x-game" in its braces\z},
      "#{windowed}file-association Folder folders=#true defines-type=#true\n" => %r{\Afledge\.kdl: file-association "Folder" defines a type, so give it the extensions its files end in and its one MIME type, such as extensions game and mime-types "application/x-game" in its braces\z},
    )
  end

  # build-tools: whether the app carries Fledge, for any kind of app.
  def test_reads_whether_the_app_carries_its_build_tools
    assert_equal [true, false, nil], ["build-tools #true\n", "build-tools #false\n", "name a\n"].map { |kdl| load(kdl).build_tools }
    assert_refusals("build-tools nsis\n" => /\Afledge\.kdl: build-tools takes #true or #false, such as build-tools #true, not "nsis"\z/)
  end

  # ship-ignored: the files and folders that ship though git ignores them.
  def test_reads_what_ships_though_git_ignores_it
    assert_equal %w[public/assets lib/version.txt], load("ship-ignored \"public/assets\"\nship-ignored \"lib/version.txt\" \"public/assets\"\n").ship_ignored
    assert_equal [[], nil], ["ship-ignored\n", "name a\n"].map { |kdl| load(kdl).ship_ignored }
    refusals = ["/assets", "../assets", "public/assets/", "public\\\\assets", "", " a"].to_h do |path|
      ["ship-ignored \"a\" \"#{path}\"\n", %r{\Afledge\.kdl: ship-ignored must name files and folders in the project, with / between folders, such as ship-ignored "public/assets" "lib/version\.txt", not ".*"\z}]
    end
    assert_refusals("ship-ignored #true\n" => %r{\Afledge\.kdl: ship-ignored takes strings, such as ship-ignored "public/assets" "lib/version\.txt", not #true\z}, **refusals)
  end

  # A fledge.yml, the YAML file Fledge read before, is refused, alone or
  # beside a fledge.kdl, so that what it says is not quietly ignored.
  def test_refuses_a_fledge_yml
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "fledge.yml"), "name: Old\n")
      message = "#{File.join(dir, 'fledge.yml')}: Fledge reads fledge.kdl, a KDL 2 document, and not this file; write what it says as " \
        "fledge.kdl's nodes, which https://github.com/setdef/Fledge/blob/trunk/docs/reference/fledge-kdl.md lists, and delete it"
      assert_equal message, assert_raises(Fledge::Error) { Fledge::Config.load(dir) }.message
      File.write(File.join(dir, "fledge.kdl"), "name New\n")
      assert_equal message, assert_raises(Fledge::Error) { Fledge::Config.load(dir) }.message
    end
  end

  # A Mac app may need a newer macOS than Fledge's runtime does, never an
  # older one.
  def test_reads_the_oldest_macos_a_mac_app_runs_on
    ["26.0", "26.0.1", "27.2"].each do |version|
      assert_equal version, load("macos { minimum-version \"#{version}\" }\n").macos&.minimum_version
    end
    assert_nil load("macos {}\n").macos&.minimum_version
    assert_nil load(nil).macos
  end

  def test_reads_the_file_of_a_mac_apps_entitlements
    assert_equal "mac/app.entitlements", load("macos { entitlements \"mac/app.entitlements\" }\n").macos&.entitlements
    assert_nil load("macos {}\n").macos&.entitlements
    [%("../app.entitlements"), %("/app.entitlements")].each do |path|
      error = assert_raises(Fledge::Error) { load("macos { entitlements #{path} }\n") }
      assert_includes error.message, "macos: entitlements must name a file in the project, with / between folders, such as entitlements \"app.entitlements\""
    end
  end

  def test_reads_the_file_of_a_mac_apps_info_plist_keys
    assert_equal "mac/Info.plist", load("macos { info-plist \"mac/Info.plist\" }\n").macos&.info_plist
    assert_nil load("macos {}\n").macos&.info_plist
    error = assert_raises(Fledge::Error) { load("macos { info-plist \"../Info.plist\" }\n") }
    assert_includes error.message, "macos: info-plist must name a file in the project, with / between folders, such as info-plist \"Info.plist\""
  end

  def test_refuses_a_minimum_macos_it_cannot_take
    assert_refusals(
      %(macos { minimum-version "25.7" }\n) =>
        /fledge\.kdl: macos: minimum-version must be 26\.0, the oldest macOS Fledge's runtime runs on, or newer, not "25\.7"/,
      %(macos { minimum-version "27" }\n) => /fledge\.kdl: macos: minimum-version must be a macOS version, such as "27\.0", not "27"/,
      %(macos { minimum-version "27.0-beta" }\n) => /fledge\.kdl: macos: minimum-version must be a macOS version/,
      %(macos { minimum-version "27.00" }\n) => /fledge\.kdl: macos: minimum-version must be a macOS version/,
      %(macos { minimum-version "027.0" }\n) => /fledge\.kdl: macos: minimum-version must be a macOS version/,
      %(macos { minimum-version "27.0.1.2" }\n) => /fledge\.kdl: macos: minimum-version must be a macOS version/,
      %(macos { minimum-version " 27.0" }\n) => /fledge\.kdl: macos: minimum-version must be a macOS version/,
      %(macos { minimum-version 27.0 }\n) => /fledge\.kdl: macos: minimum-version takes a string, such as minimum-version "27\.0", not 27\.0/,
      %(macos "27.0"\n) => /fledge\.kdl: macos takes no value; write its nodes in braces, such as macos \{ minimum-version "27\.0" \}/,
      %(macos { entitlement "x" }\n) => /fledge\.kdl: macos: entitlement is not a node macos takes; it takes minimum-version, entitlements, and info-plist/,
    )
  end
end
