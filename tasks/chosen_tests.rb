# frozen_string_literal: true

require_relative "test_tiers"

# The unit test files that the check before a push runs for the files the
# commits change (tasks/fast_check.rb), the same on every system, in the
# order it runs them:
#
# 1. the unit test files changed;
# 2. the ones named for a changed file, as test/sbom_test.rb is for
#    lib/fledge/sbom.rb;
# 3. for a changed file of lib/, those test/misses.yml lists for it, which
#    record the tests that run its code (tasks/misses.rb); and for any
#    other changed file, and a file of lib/ the record lacks, those that
#    require it, or mention its path or that of a Ruby file that does.
#
# Of those it leaves the slow ones to CI: a file whose seconds on any
# system, as test/durations.yml records them, are over SLOW. The same files
# are left out on every system, so a push meets the same check everywhere.
class ChosenTests
  # A unit test file over this many seconds on any system is slow. Every
  # fast file together has to end within the check's limit on x64 Windows,
  # since a change can call for nearly all of them
  # (docs/contributors/design/project-tools.md).
  SLOW = 5
  # The Ruby files outside lib/ whose require_relative is followed to find
  # which tests reach a file.
  SCRIPTS = "{tasks,test,.github/scripts}/**/*.rb"
  # The files of SCRIPTS left out: every test requires test_helper.rb, so
  # following it would choose every test for each file it requires, and the
  # fixtures are data.
  UNFOLLOWED = %r{\Atest/(?:test_helper\.rb\z|fixtures/)}
  # What require_relative is given, in a Ruby file.
  REQUIRED = /^\s*require_relative[ (]+["']([^"']+)["']/

  # The tests of the repository at +root+ that a change to +changed+, paths
  # in it, calls for; +record+ is test/misses.yml (Misses::Record), and
  # +durations+ is test/durations.yml, each file's seconds by platform.
  def initialize(root:, changed:, record:, durations:)
    @root = root
    @changed = changed
    @record = record
    @durations = durations
  end

  # The unit test files to run, relative to the repository, the surest
  # first.
  def files = called_for - slow

  # The slow ones the change calls for, which CI runs.
  def slow = called_for.select { |file| @durations.any? { |_platform, seconds| seconds.fetch(file, 0) > SLOW } }

  private def called_for
    @called_for ||= (@changed & tests) | @changed.flat_map { |path| named_for(path) }.uniq | @changed.flat_map { |path| reaching(path) }.uniq.sort
  end

  private def tests = @tests ||= TestTiers.files(:unit, @root)

  private def named_for(path)
    stem = File.basename(path, ".*")
    ["test/#{stem}_test.rb", "test/#{File.basename(File.dirname(path))}_#{stem}_test.rb"] & tests
  end

  private def reaching(path)
    return [] if tests.include?(path)

    mapped = path.start_with?("lib/") && @record.entries.key?(path)
    mapped ? @record[path].tests & tests : mentioning(path)
  end

  private def mentioning(path)
    reached = requirers(path)
    patterns = reached.map { |each| mention(each) }
    (reached & tests) | tests.select do |test|
      text = text(test)
      patterns.any? { |pattern| pattern.match?(text) }
    end
  end

  # A Ruby file is mentioned with or without its extension, as
  # require_relative writes it.
  private def mention(path)
    name = path.end_with?(".rb") ? "#{Regexp.escape(path.delete_suffix('.rb'))}(?:\\.rb)?" : Regexp.escape(path)
    Regexp.new("#{name}(?![\\w/-])")
  end

  # +path+ and each file of SCRIPTS that requires it, or requires one that
  # does.
  private def requirers(path)
    found = [path]
    found.each { |each| found.concat(required_by.fetch(each, []) - found) }
  end

  private def required_by
    @required_by ||= Dir.glob(SCRIPTS, base: @root).grep_v(UNFOLLOWED).each_with_object({}) do |file, found|
      text(file).scan(REQUIRED) do |(name)|
        target = File.expand_path(name.end_with?(".rb") ? name : "#{name}.rb", File.join(@root, File.dirname(file)))
        (found[target.delete_prefix("#{File.expand_path(@root)}/")] ||= []) << file
      end
    end
  end

  private def text(path) = File.read(File.join(@root, path), encoding: Encoding::UTF_8)
end
