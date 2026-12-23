# frozen_string_literal: true

require "bundler"
require_relative "test_helper"
require_relative "../tasks/gem_notices"

# The licenses Fledge keeps for the gems of its app that hold none
# (tasks/gem_notices.rb).
class GemNoticesTest < Minitest::Test
  Specification = Data.define(:name, :version, :licenses, :homepage, :full_gem_path) do
    def full_name = "#{name}-#{version}"
  end

  # A new gem of Fledge's, or a move of one, that brings no license and
  # has none kept for it would put its code in the app, and in every app
  # built with build-tools, without the notice its license asks for.
  # Bundler is the runtime's, whose notices list it.
  def test_every_gem_of_fledges_app_has_a_license
    gems = Bundler.definition.specs_for([:default]).reject { |gem| gem.name == "bundler" }
    unlicensed = gems.reject { |gem| GemNotices.licensed?(gem) }

    refute_empty gems

    assert_empty unlicensed.map(&:full_name), "Keep its license in #{GemNotices::STORED}/NAME-VERSION/"
  end

  # build-tools puts these gems in the app of a project that chose no
  # opt-in component (Fledge::Assembly::FledgeTool), so each is under a
  # license Outfit rules "both".
  def test_every_gem_of_fledges_app_is_under_a_license_every_app_may_hold
    gems = Bundler.definition.specs_for([:default]).reject { |gem| gem.name == "bundler" }

    assert_empty gems.reject { |gem| Fledge::LicensePolicy.ruling(Fledge::LicensePolicy.gem_license(gem.licenses)) == :both }.map(&:full_name)
  end

  def test_a_gem_with_no_license_in_its_folder_or_kept_for_it_has_none
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "README.md"), "MIT License\n")

      refute GemNotices.licensed?(gem("unkept", dir))
    end
  end

  def test_the_kept_license_goes_into_the_apps_notices
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "notices"))
      File.write(File.join(dir, "NOTICES.txt"), "Notices\n")

      GemNotices.write(dir, gems: [gem("elftools", dir, version: "2.2.0"), gem("unkept", dir)])

      assert_includes File.read(File.join(dir, "notices", "elftools-2.2.0", "LICENSE")), "Copyright (c) 2017"
      assert_equal "Notices\n\nThe gem elftools 2.2.0\n  License: MIT\n  Source: https://example.com/elftools\n" \
        "  The gem's package has no copy of its license.\n  License text: notices/elftools-2.2.0/LICENSE\n",
        File.read(File.join(dir, "NOTICES.txt"))
    end
  end

  private def gem(name, folder, version: "1.0")
    Specification.new(name:, version:, licenses: ["MIT"], homepage: "https://example.com/#{name}", full_gem_path: folder)
  end
end
