# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# Each Linux leg of ci.yml installs test/fixtures/windowed_app's .deb with
# apt in fresh Debian and Ubuntu containers, and each Windows leg its MSIX
# packages with Windows' installer, then runs the app and removes it,
# when the plan calls for it (tasks/ci_plan.rb, deb-install and
# msix-install), and records the pass so that a later run reuses it.
class WorkflowInstallersTest < Minitest::Test
  STEPS = YAML.load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true).dig("jobs", "check", "steps")

  def due(kind) = STEPS.select { |step| step["if"].to_s.include?("'#{kind}-{0}'") }

  def test_a_linux_leg_installs_the_deb_with_apt_in_debian_and_in_ubuntu
    run = due("deb-install").map { |step| step["run"].to_s }.join("\n")

    assert_includes run, "deliver-deb.sh"
    assert_includes run, 'install_deb "$DEBIAN_TRIXIE_SLIM" debian-trixie-desktop-tools'
    assert_includes run, 'install_deb "$UBUNTU_NOBLE" ubuntu-noble-desktop-tools'
  end

  # The checks of the desktop entry and the MIME database need
  # desktop-file-utils and shared-mime-info, which neither image has
  # (issue 343): the runner downloads the files runtime/sources.yml pins
  # for the image, and the container, which has no network, reads them
  # from the download cache and installs them first.
  def test_the_tools_of_the_desktop_checks_come_from_pinned_files_in_the_download_cache
    run = due("deb-install").map { |step| step["run"].to_s }.find { |text| text.include?("deliver-deb.sh") }
    sets = YAML.safe_load_file(File.expand_path("../runtime/sources.yml", __dir__))

    assert_includes run, "deb-packages.rb"
    assert_includes run, "/cache/fledge/downloads:ro"
    { "ubuntu-noble-desktop-tools" => "kept", "debian-trixie-desktop-tools" => "kept-pool" }.each do |name, kept|
      set = sets.fetch(name)

      assert_match(%r{\Ahttps://}, set.fetch(kept), name)
      { "x86_64-linux" => "amd64", "aarch64-linux" => "arm64" }.each do |platform, architecture|
        packages = set.fetch("packages").fetch(platform)

        assert_includes packages.keys.map { |path| File.basename(path).split("_").first }, "shared-mime-info", name
        assert_includes packages.keys.map { |path| File.basename(path).split("_").first }, "desktop-file-utils", name
        packages.each do |path, sha256|
          assert_match(%r{\Apool/main/[\w+.-]+/[\w+.-]+/[\w+.~-]+_[\w+.~-]+_#{architecture}\.deb\z}, path)
          assert_match(/\A\h{64}\z/, sha256, path)
        end
        assert_match(%r{\Ahttps://}, set.fetch("archives").fetch(platform))
      end
    end
  end

  # No automated check reaches the internet (issue 307, requirement 30):
  # apt installs the package from its file alone, in containers with no
  # network, and fetches no list or package.
  def test_the_deb_install_reaches_no_network
    run = due("deb-install").map { |step| step["run"].to_s }.find { |text| text.include?("deliver-deb.sh") }

    assert_includes run, "docker run --rm --network none "
    refute_match(/apt-update|apt-get update/, run)
  end

  # The check of an app whose gem links the distribution's libpng starts
  # with no libpng in the image, and has no network, so apt takes libpng
  # from the files runtime/sources.yml pins for the image (issue 343).
  def test_the_system_library_check_installs_each_images_pinned_libpng_with_no_network
    step = STEPS.find { |candidate| candidate["name"].to_s.start_with?("Run System Library without libpng") }
    run = step.fetch("run")
    sets = YAML.safe_load_file(File.expand_path("../runtime/sources.yml", __dir__))

    assert_includes step.fetch("if"), "'system-library-install-{0}'"
    assert_includes run, "docker run --rm --network none "
    assert_includes run, 'install_system_library "$DEBIAN_TRIXIE_SLIM" debian-trixie-libpng'
    assert_includes run, 'install_system_library "$UBUNTU_NOBLE" ubuntu-noble-libpng'
    %w[debian-trixie-libpng ubuntu-noble-libpng].each do |name|
      sets.fetch(name).fetch("packages").each_value do |packages|
        assert_equal ["libpng16-16t64"], packages.keys.map { |path| File.basename(path).split("_").first }
      end
    end
  end

  # The build of windowed_app writes its AppImage beside the .deb, with
  # mksquashfs, which the runner gets only from that step.
  def test_the_runner_gets_mksquashfs_when_the_deb_install_is_due
    tools = STEPS.find { |step| step["name"].to_s.start_with?("Install mksquashfs") }

    assert_includes tools.fetch("if"), "'deb-install-{0}'"
  end

  def test_a_windows_leg_installs_the_msix_packages_as_an_administrator
    run = due("msix-install").map { |step| step["run"].to_s }.join("\n")

    assert_includes run, "check-msix.ps1"
    assert_includes run, "-Install"
  end

  # The check proves that Windows refuses the signed package until its
  # certificate is trusted, which a step that trusts the tests' own
  # certificate of the same subject before it could hide.
  def test_the_msix_install_comes_before_any_step_that_trusts_a_test_certificate
    install = STEPS.index { |step| step["if"].to_s.include?("'msix-install-{0}'") }
    trusting = STEPS.index { |step| step["run"].to_s.include?("make-test-identity.ps1") }

    assert_operator install, :<, trusting
  end

  def test_each_package_install_records_its_pass
    %w[deb-install system-library-install msix-install].each do |kind|
      recorded = STEPS.select { |step| step["uses"] == "./.github/actions/passed" }.map { |step| step.dig("with", "marker").to_s }

      assert_includes recorded, "${{ steps.plan.outputs[format('#{kind}-{0}-marker', matrix.platform)] }}", kind
    end
  end
end
