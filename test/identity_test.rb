# frozen_string_literal: true

require_relative "test_helper"

class IdentityTest < Minitest::Test
  def config(**values)
    Fledge::Config.none.with(**values)
  end

  def gemspec(homepage: nil)
    Gem::Specification.new do |spec|
      spec.name = "my_cool_app"
      spec.version = "0.4.1"
      spec.authors = ["Ada", "Grace"]
      spec.homepage = homepage
    end
  end

  def test_the_gemspec_gives_the_description_homepage_license_and_links_unless_fledge_kdl_does
    spec = gemspec(homepage: "https://example.com")
    spec.summary = "Checks\n  alibis"
    spec.licenses = ["MIT", "Apache-2.0", "Nonstandard"]
    spec.metadata = {
"source_code_uri" => "https://github.com/example/alibi",
"changelog_uri" => "https://example.com/changes",
"bug_tracker_uri" => "https://example.com/issues",
}

    identity = Fledge::Identity.from(config:, gemspec: spec, name: "Alibi", root: "/x")

    assert_equal ["Checks alibis", "https://example.com", "MIT OR Apache-2.0"], [identity.description, identity.homepage, identity.license]
    assert_equal Fledge::Config::Links.new(source: "https://github.com/example/alibi", changelog: "https://example.com/changes",
      issues: "https://example.com/issues"), identity.links

    given = Fledge::Config::Links.new(source: nil, changelog: "https://example.org/log", issues: nil)
    configured = Fledge::Identity.from(config: config(description: "Mine", homepage: "https://example.org", license: "Zlib", links: given),
      gemspec: spec, name: "Alibi", root: "/x")

    assert_equal ["Mine", "https://example.org", "Zlib"], [configured.description, configured.homepage, configured.license]
    assert_equal ["https://github.com/example/alibi", "https://example.org/log"], [configured.links.source, configured.links.changelog]
  end

  def test_a_gemspecs_unwritten_or_unreadable_values_give_nothing
    spec = gemspec(homepage: "TODO: Put your gem's website here.")
    spec.summary = "TODO: Write a short summary."
    spec.licenses = ["Nonstandard", "Apache 2.0"]
    spec.metadata = { "source_code_uri" => "somewhere" }

    identity = Fledge::Identity.from(config:, gemspec: spec, name: "Alibi", root: "/x")

    assert_equal [nil, nil, nil, nil], [identity.description, identity.homepage, identity.license, identity.links.source]
  end

  def test_a_gemspecs_summary_that_only_speaks_of_a_todo_is_the_description
    spec = gemspec
    spec.summary = "Keeps your TODO list"

    assert_equal "Keeps your TODO list", Fledge::Identity.from(config:, gemspec: spec, name: "A", root: "/x").description
  end

  def test_a_gemspecs_one_license_is_the_license_as_written
    spec = gemspec
    spec.licenses = ["MIT AND Zlib"]

    assert_equal "MIT AND Zlib", Fledge::Identity.from(config:, gemspec: spec, name: "A", root: "/x").license
  end

  def test_alternatives_that_join_parts_are_kept_apart
    spec = gemspec
    spec.licenses = ["MIT AND Zlib", "Apache-2.0"]

    assert_equal "(MIT AND Zlib) OR Apache-2.0", Fledge::Identity.from(config:, gemspec: spec, name: "A", root: "/x").license
  end

  def test_a_project_with_nothing_to_say_is_a_console_app_at_version_0_0_0
    identity = Fledge::Identity.from(config:, gemspec: nil, name: "Hello", root: "/x/hello")
    assert_equal Fledge::Identity.new(name: "Hello", kind: "console", identifier: nil, version: "0.0.0", publisher: nil,
      copyright: nil, icon: nil, description: nil, long_description: nil, homepage: nil, file_associations: []), identity
    refute_predicate identity, :windowed?
  end

  def test_the_gemspec_gives_the_version_and_publisher_unless_fledge_kdl_does
    from_gemspec = Fledge::Identity.from(config:, gemspec:, name: "MyCoolApp", root: "/x")
    assert_equal ["0.4.1", "Ada, Grace"], [from_gemspec.version, from_gemspec.publisher]

    configured = Fledge::Identity.from(config: config(version: "2.0", publisher: "Example, Inc.", copyright: "© Example"),
      gemspec:, name: "MyCoolApp", root: "/x")
    assert_equal ["2.0", "Example, Inc.", "© Example"], [configured.version, configured.publisher, configured.copyright]
  end

  # The build number the app's macOS build writes in place of one made
  # from its version.
  def test_the_build_number_is_the_projects_when_it_gives_one
    assert_equal ["1.2.417", nil], [config(build: "1.2.417"), config].map { |each| Fledge::Identity.from(config: each, gemspec: nil, name: "Hello", root: "/x").build }
  end

  # Tauri, Briefcase, and Flatpak require an identifier; a windowed app
  # does too, and the message suggests Flathub's for a GitHub project.
  def test_a_windowed_app_needs_an_identifier
    error = assert_raises(Fledge::Error) { Fledge::Identity.from(config: config(kind: "windowed"), gemspec: nil, name: "Hello Window", root: "/x") }
    assert_equal "/x/fledge.kdl: a windowed app needs an identifier, which macOS and Windows know it by: a reverse-DNS name " \
      "of a domain you control, such as identifier \"com.example.HelloWindow\"", error.message

    error = assert_raises(Fledge::Error) do
      Fledge::Identity.from(config: config(kind: "windowed"), gemspec: gemspec(homepage: "https://github.com/setdef/my_cool_app"),
        name: "MyCoolApp", root: "/x")
    end
    assert_match(/such as identifier "io\.github\.setdef\.MyCoolApp"\z/, error.message)

    windowed = Fledge::Identity.from(config: config(kind: "windowed", identifier: "com.example.Hi"), gemspec: nil, name: "Hi", root: "/x")
    assert_predicate windowed, :windowed?
  end

  # Android, iOS, and a Linux desktop entry each refuse what another takes
  # (Android no hyphen, iOS no underscore, freedesktop no digit first), so
  # the suggestion holds only what all take: ASCII letters and digits in
  # each element, a letter first.
  def test_the_suggestion_holds_only_what_every_system_takes
    {
      ["Hello World", nil] => "com.example.HelloWorld",
      ["my-app", nil] => "com.example.myapp",
      ["my_app", nil] => "com.example.myapp",
      ["Café Ünï", nil] => "com.example.CafeUni",
      ["2048", nil] => "com.example.App2048",
      ["!!!", nil] => "com.example.MyCoolApp",
      ["MyApp", "my-org"] => "io.github.myorg.MyApp",
      ["my-app", "my-org"] => "io.github.myorg.myapp",
      ["MyApp", "1password"] => "com.example.MyApp",
      ["MyApp", "-"] => "com.example.MyApp",
    }.each do |(name, owner), suggestion|
      homepage = owner && "https://github.com/#{owner}/my_cool_app"
      error = assert_raises(Fledge::Error) do
        Fledge::Identity.from(config: config(kind: "windowed"), gemspec: gemspec(homepage:), name:, root: "/x")
      end
      assert_match(/such as identifier #{Regexp.escape(suggestion.inspect)}\z/, error.message, "name #{name.inspect}, owner #{owner.inspect}")
    end
  end

  # The icon names its files without an extension, from the project's
  # root, as Briefcase's does; each platform's build takes its own file,
  # and one that is missing says how to make it.
  def test_the_icon_names_each_systems_file_from_the_projects_root
    Dir.mktmpdir do |dir|
      FakeRuntime.icons(File.join(dir, "art").tap { |art| FileUtils.mkdir_p(art) })
      icon = Fledge::Identity.from(config: config(icon: "art/icon"), gemspec: nil, name: "Hi", root: dir).icon
      assert_equal File.join(dir, "art/icon.icns"), icon.file("icns")
      assert_equal File.join(dir, "art/icon.ico"), icon.file("ico")
      assert_equal File.join(dir, "art/icon-512.png"), icon.png(512)

      missing = Fledge::Identity.from(config: config(icon: "missing"), gemspec: nil, name: "Hi", root: dir).icon
      error = assert_raises(Fledge::Error) { missing.file("icns") }
      assert_equal "the icon missing.icns does not exist. fledge.kdl's icon names the icon's files without an extension, as Briefcase's " \
        "does. Make it from PNGs with iconutil -c icns, as a Mac app's icon is made.", error.message
      assert_includes assert_raises(Fledge::Error) { missing.png(16) }.message, "Linux apps take a PNG of at least one of the sizes -16, -32, -64,"
    end
  end

  # Linux takes the PNGs a project has, of the six sizes, by their file
  # names, and refuses an icon with none as a missing -16 is refused.
  def test_linux_takes_the_sizes_there_are
    Dir.mktmpdir do |dir|
      [32, 128, 256].each { |size| File.write(File.join(dir, "art-#{size}.png"), "#{size}\n") }
      File.write(File.join(dir, "art-48.png"), "not one of the six\n")
      icon = Fledge::Icon.new(base: File.join(dir, "art"), name: "art")
      assert_equal({ 32 => File.join(dir, "art-32.png"), 128 => File.join(dir, "art-128.png"), 256 => File.join(dir, "art-256.png") }, icon.linux)
      assert_equal [16, 64, 512], icon.linux_missing

      none = Fledge::Icon.new(base: File.join(dir, "none"), name: "none")
      error = assert_raises(Fledge::Error) { none.linux }
      assert_equal "the icon none-16.png does not exist. fledge.kdl's icon names the icon's files without an extension, as Briefcase's does. " \
        "Linux apps take a PNG of at least one of the sizes -16, -32, -64, -128, -256, -512, and ship each there is.", error.message
    end
  end
end
