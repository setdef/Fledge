# frozen_string_literal: true

require_relative "test_helper"

# Which of an app's gems another needs (Fledge::GemDependencies).
class GemDependenciesTest < Minitest::Test
  Locked = Data.define(:name)
  Package = Data.define(:spec)

  # An app's packages, by gem, whose dependencies are +graph+'s.
  def packages(graph)
    graph.to_h do |name, needs|
      spec = Gem::Specification.new { |each| [each.name = name, each.version = "1", needs.each { |need| each.add_dependency(need) }] }
      [Locked.new(name:), Package.new(spec:)]
    end
  end

  def test_the_gems_needed_at_any_depth_come_once_each
    all = packages("rice" => ["core"], "core" => ["rice"], "other" => [])

    assert_equal %w[rice core], Fledge::GemDependencies.of(%w[rice core], all).keys.map(&:name)
  end

  def test_a_gem_the_app_does_not_have_is_passed_over
    assert_empty Fledge::GemDependencies.of(["rake"], packages("other" => []))
  end

  def test_a_gem_the_packages_lack_is_asked_for_once_and_its_dependencies_followed
    elsewhere = packages("helper" => %w[core gone], "gone" => []).to_h { |gem, package| [gem.name, [gem, package]] }.except("gone")
    asked = []

    found = Fledge::GemDependencies.of(%w[rice helper], packages("rice" => %w[helper gone], "core" => [])) { |name| elsewhere[name].tap { asked << name } }

    assert_equal %w[rice helper core], found.keys.map(&:name)
    assert_equal %w[helper gone], asked
  end
end
