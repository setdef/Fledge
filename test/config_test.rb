# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "test_helper"

class ConfigTest < Minitest::Test
  def load(kdl)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "fledge.kdl"), kdl) if kdl
      Fledge::Config.load(dir)
    end
  end

  # Each document's refusal, as the message after the file's name and
  # the line of what it refuses.
  def assert_refusals(refusals)
    refusals.each do |kdl, message|
      error = assert_raises(Fledge::Error, kdl) { load(kdl) }
      assert_match message, error.message.sub(/\A.*fledge\.kdl/, "fledge.kdl"), kdl
    end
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

  def test_reads_a_name
    assert_equal "CoolApp", load("name CoolApp\n").name
    assert_equal "Cool App", load(%(name "Cool App"\n)).name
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
    assert_equal Fledge::Config.new(name: "Hello Window", kind: "windowed", identifier: "com.example.Hello-Window", version: "1.10",
      icon: "art/icon", publisher: "Example, Inc.", copyright: "© 2026 Example, Inc.", description: nil, long_description: nil, homepage: nil, license_file: nil, installers: nil, programs: nil, ios: nil, android: nil, linux: nil, macos: nil, windows: nil,
      file_associations: nil, build_tools: nil), config
    assert_equal "console", load("kind console\n").kind
    assert_equal "0.1.0.pre.2", load(%(version "0.1.0.pre.2"\n)).version
  end

  # A macOS build number, held for CFBundleVersion.
  def test_reads_a_macos_build_number
    assert_equal "1.2.417", load(%(macos {\n    build "1.2.417"\n}\n)).macos&.build
    assert_nil load("macos {\n}\n").macos&.build
    assert_nil load("name A\n").macos
  end

  # The libraries from the developer's computer that a macOS app carries,
  # by the file names its gems' compiled files give them, once each, from
  # every carried-libraries node.
  def test_reads_the_libraries_a_mac_app_carries
    config = load(%(macos {\n    carried-libraries "libSDL3.0.dylib" "libc++.1.dylib"\n    carried-libraries "libSDL3.0.dylib"\n}\n))
    assert_equal ["libSDL3.0.dylib", "libc++.1.dylib"], config.macos&.carried_libraries
    assert_equal ["libSDL3.0.dylib", "libc++.1.dylib"], config.carried_libraries("darwin")
    assert_empty config.carried_libraries("linux")
    assert_empty load(%(macos {\n    build "4"\n}\n)).carried_libraries("darwin")
    assert_empty load("name A\n").carried_libraries("darwin")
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
    assert_equal "local", load("windows {\n    visual-c-runtime local\n}\n").windows.visual_c_runtime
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
    known = "It knows name, kind, identifier, version, icon, publisher, copyright, description, long-description, homepage, license-file, installers, program, ios, android, linux, macos, windows, file-association, and build-tools."
    assert_refusals(
      "name [\n" => /\Afledge\.kdl:1: this is not KDL 2: /,
      "nmae x\n" => /\Afledge\.kdl:1: Fledge does not know the node nmae\. #{known}\z/,
      "name x\nlicenses {\n    gem MIT\n}\n" => /\Afledge\.kdl:2: Fledge does not know the node licenses\. #{known}\z/,
      "long_description x\n" => /\Afledge\.kdl:1: Fledge does not know the node long_description\./,
      "name 3\n" => /\Afledge\.kdl:1: name takes a string, such as name "Cool App", not 3\z/,
      "name \"  \"\n" => /\Afledge\.kdl:1: name takes a string, such as name "Cool App", not "  "\z/,
      "name\n" => /\Afledge\.kdl:1: name takes one value, such as name "Cool App", not 0\z/,
      "name a b\n" => /\Afledge\.kdl:1: name takes one value, such as name "Cool App", not 2\z/,
      "name a\nname b\n" => /\Afledge\.kdl:2: name is given twice, and takes one value; the first is on line 1\z/,
      "name a x=1\n" => /\Afledge\.kdl:1: name takes no property x=\z/,
      "name a {\n    b\n}\n" => /\Afledge\.kdl:2: name takes no nodes in braces, and has b\z/,
      "kind gui\n" => /\Afledge\.kdl:1: kind must be console or windowed, not gui\z/,
      "kind #true\n" => /\Afledge\.kdl:1: kind takes a string, such as kind windowed, not #true\z/,
      "identifier MyCoolApp\n" => /\Afledge\.kdl:1: identifier must be reverse-DNS, such as "com\.example\.CoolApp": .* not MyCoolApp\z/,
      "identifier \"com.example.my_app\"\n" => /: identifier must be reverse-DNS.* not com\.example\.my_app\z/,
      "identifier \"com.#{'a' * 130}\"\n" => /: identifier must be reverse-DNS.*in at most 128 characters/,
      "version 1.2\n" => /\Afledge\.kdl:1: version takes a string; quote it, as in version "1\.2"\z/,
      "version 3\n" => /\Afledge\.kdl:1: version takes a string; quote it, as in version "3"\z/,
      "version v1\n" => /\Afledge\.kdl:1: version must be a version that begins with a number, such as "1\.2\.3", not "v1"\z/,
      "version #null\n" => /\Afledge\.kdl:1: version takes a string, such as version "1\.2\.3", not #null\z/,
      "icon 3\n" => %r{\Afledge\.kdl:1: icon takes a string, such as icon "icons/app", not 3\z},
      "icon \"art/icon.png\"\n" => %r{\Afledge\.kdl:1: icon names the icon's files without an extension, such as icon "art/icon" for art/icon\.icns, \.ico, and -16\.png to -512\.png\z},
      "publisher #false\n" => /: publisher takes a string/,
      "copyright #true\n" => /: copyright takes a string/,
      "description \"One.\\nTwo.\"\n" => /\Afledge\.kdl:1: description must be one line; put the rest in long-description\z/,
      "long-description 1\n" => /: long-description takes a string/,
      "license-file \"../LICENSE\"\n" => %r{\Afledge\.kdl:1: "\.\./LICENSE" must name a file in the project, with / between folders, such as license-file "LICENSE\.txt"\z},
      "linux {\n    deb-changelog \"/CHANGELOG\"\n}\n" => %r{\Afledge\.kdl:2: "/CHANGELOG" must name a file in the project, with / between folders, such as deb-changelog "CHANGELOG\.md"\z},
      "linux {\n    changelog CHANGELOG\n}\n" => /\Afledge\.kdl:2: linux takes no node changelog; it takes system-libraries, system-typelibs, deb-depends, and deb-changelog\z/,
      "macos \"42\"\n" => /\Afledge\.kdl:1: macos takes no value; write its nodes in braces, such as macos \{ build "42" \}\z/,
      "macos x=1\n" => /\Afledge\.kdl:1: macos takes no property x=\z/,
      "macos {\n    bulid \"42\"\n}\n" => /\Afledge\.kdl:2: macos takes no node bulid; it takes build and carried-libraries\z/,
      "macos {\n}\nmacos {\n}\n" => /\Afledge\.kdl:3: macos is given twice, and takes one value; the first is on line 1\z/,
      "macos {\n    carried-libraries 3\n}\n" => /\Afledge\.kdl:2: carried-libraries takes strings, such as carried-libraries "libSDL3\.0\.dylib", not 3\z/,
      "macos {\n    carried-libraries \"/opt/homebrew/lib/libSDL3.0.dylib\"\n}\n" =>
        %r{\Afledge\.kdl:2: carried-libraries has "/opt/homebrew/lib/libSDL3\.0\.dylib", which is not a library's name as compiled files give it, with no folder; write them as carried-libraries "libSDL3\.0\.dylib"\z},
      "macos {\n    carried-libraries \"SDL3.framework\"\n}\n" => /: carried-libraries has "SDL3\.framework", which is not a library's name/,
      "macos {\n    build 42\n}\n" => /\Afledge\.kdl:2: build takes a string; quote it, as in build "42"\z/,
      "macos {\n    build \"1.2.3.4\"\n}\n" => /\Afledge\.kdl:2: build must be one to three whole numbers between periods, as Apple's CFBundleVersion is, .* not "1\.2\.3\.4"\z/,
      "macos {\n    build \"1.0b2\"\n}\n" => /: build must be one to three whole numbers between periods/,
      "homepage example.com\n" => %r{\Afledge\.kdl:1: homepage must be an http or https URL with no spaces, such as "https://example\.com/cool-app", not "example\.com"\z},
      "homepage \"https://example.com/a b\"\n" => /: homepage must be an http or https URL/,
      "kind windowed\ninstallers 3\n" => /\Afledge\.kdl:2: installers takes strings, such as installers dmg nsis appimage deb, not 3\z/,
      "kind windowed\ninstallers msi\n" => /\Afledge\.kdl:2: installers has msi, which Fledge does not build\. It builds dmg, nsis, appimage, deb, msix\.\z/,
      "installers dmg\n" => /\Afledge\.kdl:1: only a windowed app has installers; a console app ships as its archive/,
      "kind windowed\ninstallers msix\n" => /\Afledge\.kdl:2: an msix installer needs the package's publisher, as windows \{ msix publisher="CN=Example" \}: Partner Center's .* sign with\z/,
      "kind windowed\ninstallers msix\nwindows {\n}\n" => /: an msix installer needs the package's publisher/,
      "windows \"CN=Example\"\n" => /\Afledge\.kdl:1: windows takes no value; write its nodes in braces, such as windows \{ visual-c-runtime central \}\z/,
      "windows {\n    publisher CN=Example\n}\n" => /\Afledge\.kdl:2: windows takes no node publisher; it takes visual-c-runtime and msix\z/,
      "windows {\n    visual-c-runtime #true\n}\n" => /\Afledge\.kdl:2: visual-c-runtime takes a string, such as visual-c-runtime central, not #true\z/,
      "windows {\n    visual-c-runtime app\n}\n" => /\Afledge\.kdl:2: visual-c-runtime must be local, to copy Microsoft's Visual C\+\+ runtime from this computer into the app, or central, for computers that have the Visual C\+\+ Redistributable, not "app"\z/,
      "windows {\n    msix allow-unsigned=\"no thanks\"\n}\n" => /\Afledge\.kdl:2: allow-unsigned= takes #true or #false, such as allow-unsigned=#true, not "no thanks"\z/,
      "windows {\n    msix nmae=x\n}\n" => /\Afledge\.kdl:2: msix takes no property nmae=; it takes name=, publisher=, and allow-unsigned=\z/,
      "windows {\n    msix {\n        dependecy x\n    }\n}\n" => /\Afledge\.kdl:3: msix takes no node dependecy; it takes dependency\z/,
      "windows {\n    msix name=ab\n}\n" => /\Afledge\.kdl:2: msix's name= must be 3 to 50 letters, digits, periods, and hyphens, .* not "ab"\z/,
      "windows {\n    msix name=My_App\n}\n" => /: msix's name= must be 3 to 50/,
      "windows {\n    msix name=#{'a' * 51}\n}\n" => /: msix's name= must be 3 to 50/,
      "windows {\n    msix publisher=Example\n}\n" => /\Afledge\.kdl:2: msix's publisher= must be a distinguished name, such as "CN=Example": .* not "Example"\z/,
      "windows {\n    msix publisher=3\n}\n" => /\Afledge\.kdl:2: publisher= takes a string, such as publisher="CN=Example", not 3\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=\"CN=Example\"\n    }\n}\n" =>
        /\Afledge\.kdl:3: dependency's min-version= must be four whole numbers between periods, each at most 65535, such as "2\.7\.0\.0", not #null\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" min-version=\"1.0.0.0\"\n    }\n}\n" =>
        /\Afledge\.kdl:3: dependency's publisher= must be the distinguished name the dependency package's Identity has, .* not #null\z/,
      "windows {\n    msix {\n        dependency publisher=\"CN=Example\" min-version=\"1.0.0.0\"\n    }\n}\n" => /\Afledge\.kdl:3: dependency takes one value, such as dependency /,
      "windows {\n    msix {\n        dependency ab publisher=\"CN=Example\" min-version=\"1.0.0.0\"\n    }\n}\n" =>
        /\Afledge\.kdl:3: dependency takes the name of the dependency package's Identity: 3 to 50 letters, digits, periods, and hyphens, .* not "ab"\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=Example min-version=\"1.0.0.0\"\n    }\n}\n" => /: dependency's publisher= must be the distinguished name .* not "Example"\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=\"CN=Example\" min-version=\"1.0\"\n    }\n}\n" => /: dependency's min-version= must be four whole numbers .* not "1\.0"\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=\"CN=Example\" min-version=\"1.0.0.65536\"\n    }\n}\n" => /: dependency's min-version= must be four whole numbers/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=\"CN=Example\" min-version=\"1.0.0.0\" optional=#true\n    }\n}\n" =>
        /\Afledge\.kdl:3: dependency takes no property optional=; it takes publisher= and min-version=\z/,
      "windows {\n    msix {\n        dependency \"Example.Framework\" publisher=\"CN=Example\" min-version=\"1.0.0.0\"\n        dependency \"Example.Framework\" publisher=\"CN=Example\" min-version=\"2.0.0.0\"\n    }\n}\n" =>
        /\Afledge\.kdl:2: msix lists the dependency Example\.Framework twice, which a package manifest does not allow\z/,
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

  # A program's configuration is the project's with the program's own
  # name, kind, identifier, and icon.
  def test_a_programs_configuration_is_the_projects_with_its_own_identity
    config = load(%(version "2.0"\npublisher Me\nprogram "w.rb" name=W kind=windowed identifier="com.example.W" icon=art\n))

    assert_equal Fledge::Config.new(name: "W", kind: "windowed", identifier: "com.example.W", version: "2.0", icon: "art",
      publisher: "Me", copyright: nil, description: nil, long_description: nil, homepage: nil, license_file: nil, installers: nil, programs: nil, ios: nil, android: nil, linux: nil, macos: nil, windows: nil,
      file_associations: nil, build_tools: nil), config.for_program(config.programs.to_a.first)
  end

  def test_refuses_programs_it_cannot_ship
    assert_refusals(
      "program\n" => %r{\Afledge\.kdl:1: program takes one value, such as program "bin/cli", not 0\z},
      "program a b\n" => /\Afledge\.kdl:1: program takes one value/,
      "program name=cli\n" => /\Afledge\.kdl:1: program takes one value/,
      "program a\nprogram 3\n" => %r{\Afledge\.kdl:2: program takes the program's file in the project, such as program "bin/cli", not 3\z},
      "program \"../elsewhere/cli\"\n" => %r{\Afledge\.kdl:1: program's path, "\.\./elsewhere/cli", must name a file in the project},
      "program \"/usr/bin/cli\"\n" => %r{: program's path, "/usr/bin/cli", must name a file in the project},
      "program \"bin\\\\cli\"\n" => /: program's path, .* must name a file in the project/,
      "program \"bin/cli \"\n" => /: program's path, .* must name a file in the project/,
      "program \"bin/cli\" paht=x\n" => /\Afledge\.kdl:1: program takes no property paht=; it takes name=, kind=, identifier=, and icon=\z/,
      "program \"bin/cli\" {\n    name x\n}\n" => /\Afledge\.kdl:2: program takes no nodes in braces, and has name\z/,
      "program \"bin/cli\" kind=gui\n" => /\Afledge\.kdl:1: kind= must be console or windowed, not gui\z/,
      "program \"bin/cli\" name=3\n" => /\Afledge\.kdl:1: name= takes a string, such as name="cool", not 3\z/,
      "program \"bin/cli\" identifier=cli\n" => /\Afledge\.kdl:1: identifier= must be reverse-DNS/,
      "program \"bin/cli\" icon=\"cli.png\"\n" => /\Afledge\.kdl:1: icon= names the icon's files without an extension, such as icon="cli" for cli\.icns/,
      "program \"a/cli\"\nprogram \"b/CLI.rb\"\n" => %r{\Afledge\.kdl: a/cli and b/CLI\.rb are both named cli; give each its own\z},
      "program a identifier=\"com.example.A\"\nprogram b identifier=\"com.example.a\"\n" =>
        /\Afledge\.kdl: a and b are both identified as com\.example\.A; give each its own\z/,
      "program a kind=windowed identifier=\"com.example.A\"\nprogram b kind=windowed identifier=\"com.example.B\"\n" =>
        /\Afledge\.kdl: a and b are both windowed, and a project has one windowed program; build another on its own, with fledge build b\z/,
      "program a\nkind windowed\n" => /\Afledge\.kdl:2: with program nodes, kind belongs to each program; write it as kind= on the program it describes\z/,
      "identifier \"com.example.A\"\nprogram a\n" => /\Afledge\.kdl:1: with program nodes, identifier belongs to each program/,
      "icon art\nprogram a\n" => /: with program nodes, icon belongs to each program/,
      "installers dmg\nprogram a\n" => /\Afledge\.kdl:1: only a windowed app has installers/,
    )
  end

  # A windowed program among them is what installers are for.
  def test_installers_need_a_windowed_program
    assert_equal ["dmg"], load(%(installers dmg\nprogram a\nprogram b kind=windowed identifier="com.example.B"\n)).installers
  end

  # ios and android each name the folder of the project's own host files, which
  # fledge ios project or fledge android project copies over the project it
  # writes. The folder is checked when that phone's project is built, so
  # a desktop build never needs it.
  def test_reads_each_phones_host
    config = load(%(ios {\n    host "host/ios"\n}\nandroid {\n    host "host/android"\n}\n))

    assert_equal [Fledge::Config::Phone.new(host: "host/ios", host_libraries: []), Fledge::Config::Phone.new(host: "host/android", host_libraries: [])],
      [config.ios, config.android]
    assert_equal [nil, nil], [load("ios {\n}\n").ios&.host, load("name a\n").android]
    assert_equal "missing", load("ios {\n    host missing\n}\n").ios&.host, "the folder is a phone build's to check"
    assert_equal config.ios, config.for_program(program).ios
  end

  def test_refuses_a_host_it_cannot_copy
    assert_refusals(
      "ios \"host/ios\"\n" => %r{\Afledge\.kdl:1: ios takes no value; write its nodes in braces, such as ios \{ host "host/ios" \}\z},
      "android host\n" => %r{\Afledge\.kdl:1: android takes no value; write its nodes in braces, such as android \{ host "host/android" \}\z},
      "ios {\n    hots \"host/ios\"\n}\n" => /\Afledge\.kdl:2: ios takes no node hots; it takes host\z/,
      "ios {\n    host-libraries \"libSDL3.so\"\n}\n" => /\Afledge\.kdl:2: ios takes no node host-libraries; it takes host\z/,
      "android {\n    hots \"host/android\"\n}\n" => /\Afledge\.kdl:2: android takes no node hots; it takes host and host-libraries\z/,
      "ios {\n    host 3\n}\n" => %r{\Afledge\.kdl:2: host takes a string, such as host "host/ios", not 3\z},
      "android {\n    host \"../shared/android\"\n}\n" =>
        %r{\Afledge\.kdl:2: android's host, "\.\./shared/android", must name a folder in the project, with / between folders, such as host "host/android"\z},
      "ios {\n    host \"/Users/me/host\"\n}\n" => %r{: ios's host, "/Users/me/host", must name a folder in the project},
      "ios {\n    host \".\"\n}\n" => /: ios's host, "\.", must name a folder in the project/,
      "ios {\n    host \"host/\"\n}\n" => %r{: ios's host, "host/", must name a folder in the project},
    )
  end

  # android names, once each, the native libraries the app's
  # host adds to the APK through its own Gradle dependencies, each a
  # name Android's package installer extracts, lib*.so.
  def test_reads_the_libraries_an_android_host_adds
    config = load(%(android {\n    host-libraries "libSDL3.so" "libc++_shared.so" "libSDL3.so"\n}\n))

    assert_equal Fledge::Config::Phone.new(host: nil, host_libraries: %w[libSDL3.so libc++_shared.so]), config.android
    assert_equal [], load(%(android {\n    host "host/android"\n}\n)).android&.host_libraries
    assert_equal [], load("android {\n    host-libraries\n}\n").android&.host_libraries
  end

  def test_refuses_a_host_library_android_would_not_extract
    assert_refusals(
      "android {\n    host-libraries 3\n}\n" => /\Afledge\.kdl:2: host-libraries takes strings, such as host-libraries "libSDL3\.so", not 3\z/,
      "android {\n    host-libraries \"libc.so.6\"\n}\n" =>
        /\Afledge\.kdl:2: host-libraries has "libc\.so\.6", which is not a name Android extracts from an APK: name a library lib\*\.so, with no folder; write them as host-libraries "libSDL3\.so"\z/,
      "android {\n    host-libraries \"SDL3.so\"\n}\n" => /: host-libraries has "SDL3\.so", which is not a name Android extracts/,
      "android {\n    host-libraries \"lib/x86_64/libSDL3.so\"\n}\n" => %r{: host-libraries has "lib/x86_64/libSDL3\.so", which is not},
    )
  end

  # The libraries a project's gems load from the Linux distribution, by the
  # names their compiled files give them, once each.
  def test_reads_the_system_libraries_a_projects_gems_load_on_linux
    config = load(%(linux {\n    system-libraries "libwebkit2gtk-4.1.so.0" "libgtk-3.so.0" "libwebkit2gtk-4.1.so.0"\n}\n))

    assert_equal Fledge::Config::Linux.new(system_libraries: %w[libwebkit2gtk-4.1.so.0 libgtk-3.so.0], system_typelibs: [], deb_depends: [], deb_changelog: nil), config.linux
    assert_equal [], load("linux {\n    system-libraries\n}\n").linux&.system_libraries
    assert_equal [], load("linux {\n}\n").linux&.system_libraries
    assert_nil load("name a\n").linux
    assert_equal %w[libc.musl-x86_64.so.1 libstdc++.so.6 libfoo.so],
      load(%(linux {\n    system-libraries "libc.musl-x86_64.so.1" "libstdc++.so.6" "libfoo.so"\n}\n)).linux&.system_libraries
    assert_equal "CHANGELOG.md", load(%(linux {\n    deb-changelog "CHANGELOG.md"\n}\n)).linux&.deb_changelog
    assert_equal config.linux, config.for_program(program).linux
    assert_equal [%w[libwebkit2gtk-4.1.so.0 libgtk-3.so.0], [], []], %w[linux darwin windows].map { |os| config.system_libraries(os) }
    assert_equal [], Fledge::Config.none.system_libraries("linux")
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

  # The GObject introspection data a project's gems load from the Linux
  # distribution by name while the app runs, each as libgirepository
  # names a typelib, its namespace and version, once each.
  def test_reads_the_system_typelibs_a_projects_gems_load_on_linux
    config = load(%(linux {\n    system-typelibs "Gtk-4.0" "GdkPixbuf-2.0" "cairo-1.0" "HarfBuzz-0.0" "Gtk-4.0"\n}\n))

    assert_equal Fledge::Config::Linux.new(system_libraries: [], system_typelibs: %w[Gtk-4.0 GdkPixbuf-2.0 cairo-1.0 HarfBuzz-0.0], deb_depends: [], deb_changelog: nil),
      config.linux
    assert_equal [], load("linux {\n    system-typelibs\n}\n").linux&.system_typelibs
    assert_equal [%w[Gtk-4.0 GdkPixbuf-2.0 cairo-1.0 HarfBuzz-0.0], [], []], %w[linux darwin windows].map { |os| config.system_typelibs(os) }
    assert_equal [], Fledge::Config.none.system_typelibs("linux")
  end

  def test_refuses_a_system_typelib_that_is_not_a_namespace_and_its_version
    assert_refusals(
      "linux {\n    system-typelibs 4\n}\n" => /\Afledge\.kdl:2: system-typelibs takes strings, such as system-typelibs "Gtk-4\.0", not 4\z/,
      "linux {\n    system-typelibs Gtk\n}\n" =>
        /\Afledge\.kdl:2: system-typelibs has "Gtk", which is not a namespace and its version, as its typelib file is named less \.typelib; write them as system-typelibs "Gtk-4\.0"\z/,
      "linux {\n    system-typelibs \"Gtk-4.0.typelib\"\n}\n" => /: system-typelibs has "Gtk-4\.0\.typelib", which is not a namespace and its version/,
      "linux {\n    system-typelibs \"/usr/lib/girepository-1.0/Gtk-4.0\"\n}\n" => /: system-typelibs has ".+", which is not a namespace/,
      "linux {\n    system-typelibs \"Gtk-4\"\n}\n" => /: system-typelibs has "Gtk-4", which is not a namespace/,
      "linux {\n    system-typelibs \"gir1.2-gtk-4.0\"\n}\n" => /: system-typelibs has "gir1\.2-gtk-4\.0", which is not a namespace/,
      "linux {\n    system-typelibs \"Gtk-4.0 \"\n}\n" => /: system-typelibs has "Gtk-4\.0 ", which is not a namespace/,
    )
  end

  def test_refuses_a_deb_dependency_that_is_not_a_relationship
    assert_refusals(
      "linux {\n    deb-depends 4\n}\n" => /\Afledge\.kdl:2: deb-depends takes strings, such as deb-depends "libgtk-4-1", not 4\z/,
      "linux {\n    deb-depends \"libgtk-4.so.1\"\n}\n" =>
        /\Afledge\.kdl:2: deb-depends has "libgtk-4\.so\.1", which is a library's soname and not a package: name the package that provides it, such as "libgtk-4-1" for libgtk-4\.so\.1\z/,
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
      "linux \"libpng16.so.16\"\n" => /\Afledge\.kdl:1: linux takes no value; write its nodes in braces, such as linux \{ system-libraries "libgtk-3\.so\.0" \}\z/,
      "linux {\n    libraries \"libpng16.so.16\"\n}\n" => /\Afledge\.kdl:2: linux takes no node libraries; it takes system-libraries, system-typelibs, deb-depends, and deb-changelog\z/,
      "linux {\n    system-libraries 3\n}\n" => /\Afledge\.kdl:2: system-libraries takes strings/,
      "linux {\n    system-libraries \"/usr/lib/libpng16.so.16\"\n}\n" =>
        %r{\Afledge\.kdl:2: system-libraries has "/usr/lib/libpng16\.so\.16", which is not a library's name as compiled files give it, with no folder; write them as system-libraries "libgtk-3\.so\.0"\z},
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
        /\Afledge\.kdl:1: only a windowed app opens files and folders a person gives it; leave out file-association, or make the app windowed\z/,
      "#{windowed}file-association {\n    extensions txt\n}\n" => /\Afledge\.kdl:3: file-association takes one value, such as file-association "Project folder" folders=#true, not 0\z/,
      "#{windowed}file-association Text {\n    extension txt\n}\n" =>
        /\Afledge\.kdl:4: file-association takes no node extension; it takes extensions, mime-types, and content-types\z/,
      "#{windowed}file-association Text kind=x\n" => /\Afledge\.kdl:3: file-association takes no property kind=; it takes role=, folders=, and defines-type=\z/,
      "#{windowed}file-association \" \" {\n    extensions txt\n}\n" => /\Afledge\.kdl:3: file-association takes the kind of document a person sees, .* not " "\z/,
      "#{windowed}file-association Text role=owner {\n    extensions txt\n}\n" => /\Afledge\.kdl:3: role= must be viewer or editor, not owner\z/,
      "#{windowed}file-association Text {\n    extensions \".txt\"\n}\n" =>
        /\Afledge\.kdl:4: extensions has "\.txt", which is not an extension without the dot; write them as extensions zip txt\z/,
      "#{windowed}file-association Text {\n    extensions \"tar.gz\"\n}\n" => /: extensions has "tar\.gz", which is not an extension/,
      "#{windowed}file-association Text {\n    mime-types text\n}\n" => %r{\Afledge\.kdl:4: mime-types has "text", which is not a MIME type; write them as mime-types "application/zip"\z},
      "#{windowed}file-association Text {\n    content-types text\n}\n" => /: content-types has "text", which is not a uniform type identifier; write them as content-types "public\.zip-archive"\z/,
      "#{windowed}file-association Text folders=\"yes please\"\n" => /\Afledge\.kdl:3: folders= takes #true or #false, such as folders=#true, not "yes please"\z/,
      "#{windowed}file-association Text\n" =>
        /\Afledge\.kdl:3: file-association names nothing to open: give it extensions, mime-types, or content-types in its braces, or folders=#true\z/,
      "#{windowed}file-association Text folders=#false {\n    extensions\n}\n" => /: file-association names nothing to open/,
      "#{windowed}file-association Text {\n    extensions txt\n}\nfile-association Both folders=#true {\n    extensions txt\n}\n" =>
        /\Afledge\.kdl:6: file-association is for folders and files; give the files a file-association of their own\z/,
      "#{windowed}file-association Game defines-type=\"yes please\" {\n    extensions game\n    mime-types \"application/x-game\"\n}\n" =>
        /\Afledge\.kdl:3: defines-type= takes #true or #false/,
      "#{windowed}file-association Game defines-type=#true {\n    mime-types \"application/x-game\"\n}\n" =>
        %r{\Afledge\.kdl:3: file-association defines a type, so give it the extensions its files end in and its one MIME type, such as extensions game and mime-types "application/x-game" in its braces\z},
      "#{windowed}file-association Game defines-type=#true {\n    extensions game\n}\n" => /: file-association defines a type, so give it/,
      "#{windowed}file-association Game defines-type=#true {\n    extensions game\n    mime-types \"application/x-game\" \"application/x-game2\"\n}\n" =>
        /: file-association defines a type, so give it/,
      "#{windowed}file-association Folder folders=#true defines-type=#true\n" => /: file-association defines a type, so give it/,
    )
  end

  # build-tools: whether the app carries what fledge build --from needs,
  # for any kind of app.
  def test_reads_whether_the_app_carries_its_build_tools
    assert_equal [true, false, nil], ["build-tools #true\n", "build-tools #false\n", "name a\n"].map { |kdl| load(kdl).build_tools }
    assert_refusals("build-tools rcedit\n" => /\Afledge\.kdl:1: build-tools takes #true or #false, such as build-tools #true, not "rcedit"\z/)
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
end
