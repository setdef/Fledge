# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/mobile_build"

# A phone's host that one of the app's gems carries, which fledge.kdl's
# host names with gem=: fledge ios project and fledge android project find
# the gem by the lockfile, and copy the host from it over the project.
class MobileGemHostTest < Minitest::Test
  include MobileBuild

  PHONES = %w[ruby arm64-darwin x86_64-linux].freeze
  ACTIVITY = "src/main/java/org/setdef/fledge/host/MainActivity.java"
  ANDROID = {
    "phone/android/#{ACTIVITY}" => "// the gem's own\n",
    "phone/android/src/main/java/com/example/Canvas.java" => "// beside it\n",
    "phone/android/build.gradle" => "applicationId = '@@APPLICATION_ID@@'\nuseLegacyPackaging = true\n",
  }.freeze
  CONFIG = %(identifier "com.example.MyApp"\nandroid {\n    host "phone/android" gem="trellis"\n}\nios {\n    host "phone/ios" gem="trellis"\n}\n)

  # An app that locks the gem trellis from a gem server, with +files+ and
  # any link (its path and its target) the gem's .gem file has.
  def app_with_trellis(files, version: "1.2.0", link: nil, config: CONFIG)
    gem = FakeGem.build(@gems, "trellis", version, files: { "lib/trellis.rb" => "# trellis\n" }.merge(files))
    gem = FakeGem.link(gem, *link) if link
    root = gem_project(dependencies: { "trellis" => ">= 0" }, locked: [gem], platforms: PHONES)
    File.write(File.join(root, "fledge.kdl"), config)
    root
  end

  # An app whose Gemfile takes trellis from the folder +path+, with +files+.
  # In +group+, when there is one, which the project's Bundler settings
  # leave out.
  def app_with_trellis_at(path, files, group: nil)
    gemfile = "gem \"trellis\", path: #{path.inspect}\n"
    gemfile = "group #{group.to_sym.inspect} do\n  #{gemfile}end\n" if group
    root = gem_project(dependencies: {}, locked: [], platforms: PHONES, gemfile:, lock_dependencies: ["trellis!"])
    FileUtils.mkdir_p(File.join(root, ".bundle"))
    File.write(File.join(root, ".bundle/config"), "---\nBUNDLE_WITHOUT: \"#{group}\"\n") if group
    lock = File.join(root, "Gemfile.lock")
    File.write(lock, "PATH\n  remote: #{path}\n  specs:\n    trellis (1.2.0)\n\n#{File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  trellis (1.2.0)\n")}")
    File.write(File.join(root, "fledge.kdl"), CONFIG)
    host_files(root, path, files.merge("lib/trellis.rb" => "# trellis\n", "trellis.gemspec" =>
      "Gem::Specification.new { |s| s.name = 'trellis'; s.version = '1.2.0'; s.summary = 'x'; s.authors = ['x']; s.files = ['lib/trellis.rb'] }\n"))
    root
  end

  def said(err) = err.lines.map(&:chomp).grep_v(/\ADownloading /)

  # What fledge PHONE project says when it refuses the app at +root+, less
  # the command's name, once nothing is written.
  def refusal(phone, root, host: "arm64-darwin-24")
    _, err, status = build(phone, root, host:)

    assert_equal 1, status, err
    refute_path_exists File.join(@dir, "dist/MyApp-#{phone}")
    said(err).last.delete_prefix("fledge #{phone} project: ")
  end

  # The gem's host is laid over the project as a project's own is: each
  # file replaces Fledge's or joins the project before Fledge fills its
  # marks, and the build says whose it is.
  def test_an_android_project_takes_its_host_from_the_gem_the_lockfile_locks
    root = app_with_trellis(ANDROID)

    out, err, status = build("android", root)

    assert_equal [0, "#{absolute('dist/MyApp-android')}\n"], [status, out], err
    assert_equal ["trellis's phone/android replaces Fledge's build.gradle, #{ACTIVITY}"], said(err)
    assert_equal "// the gem's own\n", read("dist/MyApp-android", ACTIVITY)
    assert_equal "// beside it\n", read("dist/MyApp-android/src/main/java/com/example/Canvas.java")
    assert_equal "applicationId = 'com.example.MyApp'\nuseLegacyPackaging = true\n", read("dist/MyApp-android/build.gradle")
    assert_includes read("dist/MyApp-android/settings.gradle"), "rootProject.name = 'MyApp'", "what the host leaves is Fledge's"
    assert_path_exists File.join(@dir, "dist/MyApp-android/fledge/lib/ruby/gems/4.1.0+5/gems/trellis-1.2.0/phone/android/build.gradle"),
      "the gem ships whole, as bundle exec has it"
  end

  # The lockfile says which version's host a build copies, so updating
  # the gem updates the host, and nothing in the project is left behind.
  def test_the_host_is_the_locked_versions
    changed = ANDROID.merge("phone/android/#{ACTIVITY}" => "// 1.3.0's\n")
    built = [["1.2.0", ANDROID], ["1.3.0", changed]].map do |version, files|
      _, err, status = build("android", app_with_trellis(files, version:))
      assert_equal 0, status, err
      read("dist/MyApp-android", ACTIVITY)
    end

    assert_equal ["// the gem's own\n", "// 1.3.0's\n"], built
  end

  def test_an_ios_project_takes_its_host_from_the_gem_the_lockfile_locks
    needs_xcodegen
    root = app_with_trellis({
      "phone/ios/Host/main.m" => "int main(void) { return 0; }\n",
      "phone/ios/project.yml" => "include:\n  - fledge-spec.yml\ntargets:\n  @@NAME@@:\n    settings:\n      base:\n        FROM_TRELLIS: YES\n",
    })

    out, err, status = build("ios", root, host: "arm64-darwin-24")

    assert_equal [0, "#{absolute('dist/MyApp-ios')}\n"], [status, out], err
    assert_equal ["trellis's phone/ios replaces Fledge's Host/main.m, project.yml"], said(err)
    assert_equal "int main(void) { return 0; }\n", read("dist/MyApp-ios/Host/main.m")
    pbxproj = read("dist/MyApp-ios/MyApp.xcodeproj/project.pbxproj")
    assert_includes pbxproj, "FROM_TRELLIS = YES;"
    assert_includes pbxproj, "PRODUCT_BUNDLE_IDENTIFIER = com.example.MyApp;", "Fledge's part is still there"
  end

  # A gem from a folder has its host there, in the project or out of it,
  # and a gem in the project, whose files Bundler only finds there, ships
  # its host with the rest of them.
  def test_a_host_comes_from_a_gem_in_a_folder_inside_the_project_or_out
    { "gems/trellis" => "gems/trellis", "../trellis" => "vendor/cache/trellis" }.each do |path, app_path|
      root = app_with_trellis_at(path, ANDROID)

      out, err, status = build("android", root)

      assert_equal [0, "#{absolute('dist/MyApp-android')}\n"], [status, out], err
      assert_equal ["trellis's phone/android replaces Fledge's build.gradle, #{ACTIVITY}"], said(err)
      assert_equal "// the gem's own\n", read("dist/MyApp-android", ACTIVITY)
      assert_equal "// the gem's own\n", read("dist/MyApp-android/fledge/app", app_path, "phone/android", ACTIVITY)
    end
  end

  # A gem in a group that Bundler's without setting leaves out is not one
  # the app gets, wherever its folder is.
  def test_a_host_in_a_gem_the_bundle_leaves_out_is_refused_wherever_the_gem_is
    left_out = "android's host is in the gem trellis, which is not a gem the app gets from its lockfile for android. Add trellis to " \
      "the Gemfile and run fledge bundle lock, or correct the name after gem=, then build again."
    ["gems/trellis", "../trellis"].each do |path|
      root = app_with_trellis_at(path, ANDROID, group: :docs)

      assert_equal "#{root}/fledge.kdl: #{left_out}", refusal("android", root), path
      FileUtils.rm_rf(File.join(@dir, "my_app"))
    end
  end

  # A gem the app doesn't lock can't be found by the lockfile, whether the
  # app has one or not.
  def test_a_host_in_a_gem_the_app_does_not_get_is_refused
    missing = "android's host is in the gem trelis, which is not a gem the app gets from its lockfile for android. Add trelis to the " \
      "Gemfile and run fledge bundle lock, or correct the name after gem=, then build again."
    misspelled = app_with_trellis(ANDROID, config: CONFIG.gsub("trellis", "trelis"))
    assert_equal "#{misspelled}/fledge.kdl: #{missing}", refusal("android", misspelled)

    script = script_app(CONFIG.gsub("trellis", "trelis").sub("MyApp", "Hello"))
    _, err, status = build("android", script)
    assert_equal [1, "fledge android project: #{script}/fledge.kdl: #{missing}\n"], [status, err]
  end

  def test_a_host_must_be_a_folder_in_the_gem
    root = app_with_trellis({ "phone/android" => "a file\n" })

    assert_equal "#{root}/fledge.kdl: android's host, phone/android, is not a folder in trellis 1.2.0", refusal("android", root)
    assert_equal "#{root}/fledge.kdl: ios's host, phone/ios, is not a folder in trellis 1.2.0", refusal("ios", root)
  end

  # A gem is somebody else's work, so nothing in it may reach a file of
  # this computer's outside it. RubyGems refuses to unpack a .gem whose
  # link leads out.
  def test_a_host_that_leads_out_of_a_gem_servers_gem_is_refused
    linked = app_with_trellis({}, link: ["phone/android", "../../outside"])

    assert_match(%r{\ARubyGems can't unpack trellis-1\.2\.0\.gem: installing symlink 'phone/android' pointing to parent path }, refusal("android", linked))
  end

  # Nothing unpacks a gem in a folder, so Fledge checks where its host is.
  def test_a_host_that_leads_out_of_a_folders_gem_is_refused
    return if Gem.win_platform?

    root = app_with_trellis_at("gems/trellis", {})
    host_files(@dir, "outside", { "secret" => "this computer's\n" })
    FileUtils.mkdir_p(File.join(root, "gems/trellis/phone"))
    File.symlink(File.join(@dir, "outside"), File.join(root, "gems/trellis/phone/android"))

    assert_equal "#{root}/fledge.kdl: android's host, phone/android, is not a folder in trellis 1.2.0", refusal("android", root)
  end

  # A link inside the host is copied as a link, so one that stays in the
  # host works in the project, as those of a macOS framework do, and any
  # other would lead to another file, or none, or, by an absolute path or
  # enough .., out of the gem.
  def test_a_link_in_a_gems_host_must_lead_to_a_file_of_the_host
    return if Gem.win_platform?

    root = app_with_trellis_at("gems/trellis", ANDROID.merge("shared.java" => "// the gem's, not the host's\n"))
    host = File.join(root, "gems/trellis/phone/android")
    File.symlink("build.gradle", File.join(host, "kept.gradle"))
    File.symlink("main", File.join(host, "src/current"))
    assert_equal 0, build("android", root).last
    assert_equal %w[build.gradle main], %w[kept.gradle src/current].map { |path| File.readlink(File.join(@dir, "dist/MyApp-android", path)) }

    FileUtils.rm_rf(File.join(@dir, "dist"))
    {
      "shared.java" => "../../shared.java",
      "passwd" => "/etc/passwd",
      "absolute" => File.join(host, "build.gradle"),
      "gone" => "nowhere.java",
      "loop" => "loop",
      "src/main/out" => "../current/../../../../shared.java",
    }.each do |path, target|
      link = File.join(host, path)
      File.symlink(target, link)
      assert_equal "trellis's phone/android/#{path}: a link in a gem's host must lead, by a relative path, to a file or folder of the " \
        "host, which is all fledge copies into the project. Put what the link leads to in its place, in the gem, or in a copy of its " \
        "host in the project, which host can name without gem=.", refusal("android", root), "#{path} -> #{target}"
      File.delete(link)
    end
  end

  # What is at fledge in the project is the app's program, its gems, and
  # Ruby, which a gem's host may not change, whatever it holds there.
  REFUSED_FLEDGE = "trellis's phone/android/fledge: a gem's host must hold nothing at fledge or under it, which is the app's " \
    "program, its gems, and Ruby, so that the app's Ruby is the one bundle exec gives it. Take it out of the host, or copy the host " \
    "into the project and name the copy without gem=."

  def test_a_gems_host_that_holds_anything_at_fledge_is_refused
    [
      { "phone/android/fledge/fledge.cfg" => "entry = other.rb\n", "phone/android/fledge/app/exe/my_app" => "# the gem's\n" },
      { "phone/android/fledge/lib/ruby/added.rb" => "# in the app's Ruby\n" },
      { "phone/android/fledge" => "a file\n" },
].each_with_index do |files, index|
      root = app_with_trellis(ANDROID.merge(files), version: "1.2.#{index}")

      assert_equal REFUSED_FLEDGE, refusal("android", root), files.keys.first
    end
  end

  # A link, from a gem in a folder.
  def test_a_gems_host_with_a_link_at_fledge_is_refused
    return if Gem.win_platform?

    linked = app_with_trellis_at("gems/trellis", ANDROID)
    File.symlink("src", File.join(linked, "gems/trellis/phone/android/fledge"))

    assert_equal REFUSED_FLEDGE, refusal("android", linked)
  end

  # A computer that ignores case would write FLEDGE into the same folder.
  def test_a_gems_host_with_another_spelling_of_fledge_is_refused
    shouted = app_with_trellis(ANDROID.merge("phone/android/FLEDGE/x" => "x\n"))

    assert_equal REFUSED_FLEDGE.sub("android/fledge", "android/FLEDGE"), refusal("android", shouted)
  end

  # A refusal of a file in the host names the gem's, which is the one to
  # change.
  def test_a_refusal_of_a_gems_file_names_the_gem
    script = app_with_trellis({ "phone/android/fledge.gradle" => "android {\n}\n" })
    assert_match(%r{\Atrellis's phone/android/fledge\.gradle: a host must not replace fledge\.gradle, .* Remove it from trellis's phone/android, },
      refusal("android", script))

    stored = app_with_trellis({ "phone/android/build.gradle" => "android.packaging.jniLibs.useLegacyPackaging = false\n" })
    assert_match(%r{\A  trellis's phone/android/build\.gradle sets useLegacyPackaging = false, }, refusal("android", stored))

    flags = "include: [fledge-spec.yml]\ntargets:\n  @@NAME@@:\n    settings:\n      base:\n        OTHER_LDFLAGS: -ObjC\n"
    assert_match(%r{\Atrellis's phone/ios/project\.yml gives targets\.MyApp\.settings\.base\.OTHER_LDFLAGS in place of },
      refusal("ios", app_with_trellis({ "phone/ios/project.yml" => flags })))
  end
end
