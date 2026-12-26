# frozen_string_literal: true

require_relative "test_helper"

# The release whose output README.md shows, which a reader installs as the
# fledge app.
class ReadmeReleaseTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_each_release_whose_output_the_readme_shows_has_an_app
    first = version("docs/how-to/install-fledge.md", /The first release with an app is (\d+(?:\.\d+)+)/).first
    shown = version("README.md", %r{(?:With Fledge |releases/download/v)(\d+(?:\.\d+)+)}).uniq

    refute_empty shown
    assert_empty shown.select { |release| release < first }.map(&:to_s), "releases older than #{first}, the first with an app"
  end

  private def version(path, pattern)
    File.read(File.join(ROOT, path), encoding: Encoding::UTF_8).scan(pattern).flatten.map { |number| Gem::Version.new(number) }
  end
end
