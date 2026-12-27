# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/release_files"
require "open3"
require "tmpdir"
require "yaml"
require "zip"

# The files a release publishes, gathered from one CI run into the
# artifact Cutter's release job publishes (ci.yml's release-files job):
# the runtimes, the licensing page written from those runtimes, each
# desktop platform's Fledge app with its gem, the gem for computers with
# no build, and no example app.
class ReleaseFilesTest < Minitest::Test
  VERSION = "1.2.3"
  ROOT = File.expand_path("..", __dir__)

  def test_the_runtimes_and_the_licensing_page_are_gathered_into_one_folder
    in_folders do |runtimes, page, out|
      gathered = ReleaseFiles.gather(runtimes:, page:, to: out, version: VERSION)

      expected = (RuntimeBuilder.release_assets(version: VERSION) + ["fledge-#{VERSION}-licensing.md"]).sort
      assert_equal expected, gathered
      assert_equal expected, Dir.children(out).sort
      assert_equal "# What Ships\n", File.read(File.join(out, "fledge-#{VERSION}-licensing.md"))
      refute_includes gathered, "SHA256SUMS", "Cutter writes it, and refuses one in the artifact"
      assert_empty gathered.grep(/\.gem\z/)
    end
  end

  def test_runtimes_that_are_not_exactly_the_releases_are_refused_and_nothing_is_gathered
    in_folders do |runtimes, page, out|
      missing = RuntimeBuilder.release_assets(version: VERSION).first
      File.delete(File.join(runtimes, missing))
      File.write(File.join(runtimes, "fledge-runtime-#{VERSION}-x86_64-linux-dev.tar.gz"), "stray")

      error = assert_raises(ReleaseFiles::Mismatch) { ReleaseFiles.gather(runtimes:, page:, to: out, version: VERSION) }
      assert_equal "The runtimes are not the release's (missing: #{missing}; unexpected: " \
        "fledge-runtime-#{VERSION}-x86_64-linux-dev.tar.gz)", error.message
      refute_path_exists out
    end
  end

  # A run of CI uploads each runtime beside its kit, and a release
  # publishes the kit alone, but a kit with no runtime is one whose job
  # uploaded less than it built, and tested none.
  def test_a_kit_without_its_runtime_is_refused_and_no_runtime_is_gathered
    in_folders do |runtimes, page, out|
      runtime = "fledge-runtime-#{VERSION}-x86_64-linux.tar.gz"
      built = File.binread(File.join(runtimes, runtime))
      File.delete(File.join(runtimes, runtime))

      error = assert_raises(ReleaseFiles::Mismatch) { ReleaseFiles.gather(runtimes:, page:, to: out, version: VERSION) }
      assert_equal "The runtimes are not the release's (missing: #{runtime}; unexpected: )", error.message

      File.binwrite(File.join(runtimes, runtime), built)
      gathered = ReleaseFiles.gather(runtimes:, page:, to: out, version: VERSION)
      assert_includes gathered, "fledge-kit-#{VERSION}-x86_64-linux.tar.gz"
      refute_includes gathered, runtime
    end
  end

  def test_given_the_fledge_apps_each_desktop_platforms_archive_and_gem_are_gathered
    in_folders do |runtimes, page, out|
      apps = apps_beside(out)

      gathered = ReleaseFiles.gather(runtimes:, page:, to: out, apps:, version: VERSION)

      expected = %W[
        fledge-aarch64-linux.tar.gz
        fledge-aarch64-linux-musl.tar.gz
        fledge-aarch64-mingw-ucrt.zip
        fledge-arm64-darwin.tar.gz
        fledge-x64-mingw-ucrt.zip
        fledge-x86_64-linux.tar.gz
        fledge-x86_64-linux-musl.tar.gz
        fledge-1.2.3.gem
        fledge-1.2.3-aarch64-linux-gnu.gem
        fledge-1.2.3-aarch64-linux-musl.gem
        fledge-1.2.3-aarch64-mingw-ucrt.gem
        fledge-1.2.3-arm64-darwin.gem
        fledge-1.2.3-x64-mingw-ucrt.gem
        fledge-1.2.3-x86_64-linux-gnu.gem
        fledge-1.2.3-x86_64-linux-musl.gem
]
      assert_equal (RuntimeBuilder.release_assets(version: VERSION) + expected + ["fledge-#{VERSION}-licensing.md"]).sort, gathered
      assert_equal ["fledge/fledge.exe"], ReleaseFiles.zipped(File.join(out, "fledge-x64-mingw-ucrt.zip"))
      assert_equal "fledge-arm64-darwin.tar.gz", File.read(File.join(out, "fledge-arm64-darwin.tar.gz"))
      assert_equal ["fledge-1.2.3.gem"], Dir.glob("*/*", base: apps).map { |path| File.basename(path) }.uniq, "only copies of what is gathered are left"
    end
  end

  def test_apps_that_are_not_one_for_each_desktop_platform_are_refused_and_nothing_is_gathered
    in_folders do |runtimes, page, out|
      apps = apps_beside(out)
      File.delete(File.join(apps, "fledge-app-arm64-darwin", "fledge-arm64-darwin.tar.gz"))

      error = assert_raises(ReleaseFiles::Mismatch) { ReleaseFiles.gather(runtimes:, page:, to: out, apps:, version: VERSION) }
      assert_equal "The Fledge apps are not the release's (missing: fledge-arm64-darwin.tar.gz; unexpected: )", error.message
      refute_path_exists out
    end
  end

  def test_an_app_without_its_gem_is_refused_and_nothing_is_gathered
    in_folders do |runtimes, page, out|
      apps = apps_beside(out)
      File.delete(File.join(apps, "fledge-app-arm64-darwin", "fledge-#{VERSION}-arm64-darwin.gem"))

      error = assert_raises(ReleaseFiles::Mismatch) { ReleaseFiles.gather(runtimes:, page:, to: out, apps:, version: VERSION) }
      assert_equal "The Fledge apps are not the release's (missing: fledge-#{VERSION}-arm64-darwin.gem; unexpected: )", error.message
      refute_path_exists out
    end
  end

  # A person who compares the gem with SHA256SUMS has to have the file that
  # RubyGems.org has, whichever platform's build it is from.
  def test_a_gem_for_computers_with_no_build_that_differs_between_builds_is_refused_and_nothing_is_gathered
    in_folders do |runtimes, page, out|
      apps = apps_beside(out)
      File.write(File.join(apps, "fledge-app-x64-mingw-ucrt", "fledge-#{VERSION}.gem"), "other")

      error = assert_raises(ReleaseFiles::Mismatch) { ReleaseFiles.gather(runtimes:, page:, to: out, apps:, version: VERSION) }
      assert_equal "fledge-#{VERSION}.gem differs between the builds of fledge-app-aarch64-linux-musl and fledge-app-x64-mingw-ucrt", error.message
      refute_path_exists out
    end
  end

  # A runtime's files are in Fledge's app, below a folder of the app's name,
  # and every run gathers the runtimes, so the run of the commit that moves
  # the Ruby fails when that brings a path too long for WinGet.
  def test_a_windows_runtime_with_a_path_too_long_for_winget_is_refused_and_nothing_is_gathered
    %w[aarch64-mingw-ucrt x64-mingw-ucrt].each do |platform|
      room = WingetFolder::ROOM - "fledge-#{platform}/ruby/".size
      { room => true, room + 1 => false }.each do |size, fits|
        in_folders do |runtimes, page, out|
          name = Fledge::Runtimes.file_name(platform, version: VERSION)
          pack(runtimes, name, FakeRuntime.sbom("Fledge" => "MIT"), "ruby/#{'a' * size}", "tools/#{'b' * 110}")

          next assert_includes(ReleaseFiles.gather(runtimes:, page:, to: out, version: VERSION), "fledge-kit-#{VERSION}-#{platform}.tar.gz") if fits

          error = assert_raises(WingetFolder::TooLong) { ReleaseFiles.gather(runtimes:, page:, to: out, version: VERSION) }
          assert_includes error.message, "#{name} has paths over 137 characters"
          assert_equal 1, error.message.scan(/^  138 fledge-/).size
          refute_path_exists out
        end
      end
    end
  end

  def test_a_windows_app_with_a_path_too_long_for_winget_is_refused_and_nothing_is_gathered
    in_folders do |runtimes, page, out|
      long = "fledge-aarch64-mingw-ucrt/app/".ljust(138, "a")
      apps = apps_beside(out, paths: { "fledge-aarch64-mingw-ucrt.zip" => long })

      error = assert_raises(WingetFolder::TooLong) { ReleaseFiles.gather(runtimes:, page:, to: out, apps:, version: VERSION) }

      assert_includes error.message, "fledge-aarch64-mingw-ucrt.zip has paths over 137 characters"
      assert_includes error.message, "  138 #{long}"
      refute_path_exists out
    end
  end

  def test_without_the_apps_no_fledge_app_is_gathered
    in_folders do |runtimes, page, out|
      gathered = ReleaseFiles.gather(runtimes:, page:, to: out, version: VERSION)

      assert_empty gathered.grep(/\Afledge-(?!runtime-|kit-|makensis-|\d)/)
    end
  end

  # The gathering of a release's files holds each default runtime to the
  # rule again, on every platform: for a component Outfit rules "opt-in
  # only", one it has no ruling on, the source of one, and an opt-in runtime
  # under a default one's name.
  def test_a_default_runtime_that_holds_what_only_an_opt_in_app_may_is_refused_and_nothing_is_gathered
    faults = {
      FakeRuntime.sbom("libfuse, which mounts" => "LGPL-2.1-only") => "holds libfuse (LGPL-2.1-only), which Outfit doesn't rule \"both\"",
      FakeRuntime.sbom("odd" => "GPL-2.0-only") => "holds odd (GPL-2.0-only), which Outfit doesn't rule \"both\"",
      FakeRuntime.sbom("NSIS's source code, as its authors released it" => "CPL-1.0") => "holds NSIS's source code (CPL-1.0), which Outfit doesn't rule \"both\"",
      FakeRuntime.sbom({}, "fledge-runtime-x86_64-linux-optin") => "comes from an opt-in runtime",
    }
    default_runtimes.zip(faults.cycle).each do |name, (sbom, fault)|
      in_folders do |runtimes, page, out|
        pack(runtimes, name, sbom)

        error = assert_raises(ReleaseFiles::OptInOnly) { ReleaseFiles.gather(runtimes:, page:, to: out, version: VERSION) }
        assert_equal "#{name} #{fault}, and it is a default runtime, which every app may hold", error.message
        refute_path_exists out
      end
    end
  end

  # ci.yml runs the script with Ruby alone, so it loads what it uses
  # itself: these tests' process has all of Fledge loaded for it.
  def test_the_script_gathers_a_release_in_a_ruby_of_its_own
    in_folders(version: Fledge::VERSION) do |runtimes, page, out|
      output, status = Open3.capture2e(unbundled, RbConfig.ruby, File.expand_path("../tasks/release_files.rb", __dir__), runtimes, page, out)

      assert_predicate status, :success?, output
      assert_includes output.lines(chomp: true), "fledge-#{Fledge::VERSION}-licensing.md"
    end
  end

  private def default_runtimes(version = VERSION)
    [*Fledge::Platform.names, *Fledge::MobilePlatform.names].map { |platform| Fledge::Runtimes.file_name(platform, version:) }
  end

  # installed.yml checks a published release against names it asks the tag's
  # tasks for, so what a gathering leaves has to be those names before a
  # release has it. Cutter adds SHA256SUMS.
  def test_the_check_of_a_published_release_expects_what_is_gathered
    steps = YAML.safe_load_file(File.join(ROOT, ".github/workflows/installed.yml")).dig("jobs", "sums", "steps")
    program = steps.filter_map { |step| step["run"] }.last[%r{ruby -r \./tasks/release_files -e '([^']*)'}, 1]

    in_folders(version: Fledge::VERSION) do |runtimes, page, out|
      gathered = ReleaseFiles.gather(runtimes:, page:, to: out, apps: apps_beside(out, version: Fledge::VERSION))

      expected, status = Open3.capture2(unbundled, RbConfig.ruby, "-r", "./tasks/release_files", "-e", program, chdir: ROOT)

      assert_predicate status, :success?
      assert_equal [*gathered, "SHA256SUMS"].sort, expected.split.sort
    end
  end

  # A workflow starts Ruby with nothing of the bundle, or of a test.
  private def unbundled
    ENV.keys.grep(/\A(RUBY|BUNDLE|GEM_)/).to_h { |name| [name, nil] }
  end

  # Puts in +runtimes+ the archive +name+, of a runtime that holds +sbom+,
  # and an empty file at each of +paths+.
  private def pack(runtimes, name, sbom, *paths)
    FakeRuntime.pack(File.join(runtimes, name), "top", [sbom, *paths.map { |path| Fledge::Entry.file(path, "") }])
  end

  # A folder beside +out+ with a folder for each desktop platform's Fledge
  # app, as ci.yml downloads the artifacts of its legs, each file named as
  # fledge build names it at +version+ and holding its own name, but for a
  # .zip for Windows, which has one file, whose path +paths+ can give by the
  # archive's name.
  private def apps_beside(out, paths: {}, version: VERSION)
    apps = File.join(File.dirname(out), "apps")
    Fledge::Platform.names.map { |name| Fledge::Platform.find(name) }.each do |platform|
      folder = File.join(apps, "fledge-app-#{platform}")
      FileUtils.mkdir_p(folder)
      [FledgeApp.archive(platform), FledgeApp.gem_file(platform, version:), FledgeApp.no_build_gem_file(version:)].each do |name|
        file = File.join(folder, name)
        next File.write(file, name) unless name.end_with?(".zip")

        Zip::OutputStream.open(file) { |zip| zip.put_next_entry(paths.fetch(name, "fledge/fledge.exe")) }
      end
    end
    apps
  end

  # A folder as ci.yml's release-files job downloads it, holding exactly
  # the runtimes a release of VERSION publishes, the licensing page, and
  # the folder to gather into.
  private def in_folders(version: VERSION)
    Dir.mktmpdir do |dir|
      runtimes = File.join(dir, "runtimes")
      FileUtils.mkdir_p(runtimes)
      [*RuntimeBuilder.release_assets(version:), *RuntimeBuilder.runtimes(version:)].each { |name| File.write(File.join(runtimes, name), name) }
      default_runtimes(version).each { |name| pack(runtimes, name, FakeRuntime.sbom("Fledge" => "MIT")) }
      page = File.join(dir, "licensing.md")
      File.write(page, "# What Ships\n")
      yield runtimes, page, File.join(dir, "release")
    end
  end
end
