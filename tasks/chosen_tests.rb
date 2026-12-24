# frozen_string_literal: true

require_relative "test_tiers"

# The unit test files that the check before a push runs for the files the
# commits change (tasks/fast_check.rb), the same on every system, in the
# order it runs them:
#
# 1. the unit test files changed;
# 2. the ones named for a changed file, as test/sbom_test.rb is for
#    lib/fledge/sbom.rb;
# 3. those that list files of the repository, since each holds a rule about
#    a set of them: all of them when a file is added or removed, which may
#    join or leave a set, and those whose set is the test files when a
#    test file changes;
# 4. those that require a changed file, or mention its path or that of a
#    Ruby file that does;
# 5. for a changed Ruby file of lib/, those that name its constant, as
#    Config::Windows is config/windows.rb's; where none does, those that
#    name the constant of a file of lib/ that uses it, and so on.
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
  # The Ruby files of lib/.
  LIB = %r{\Alib/.*\.rb\z}
  # The files of SCRIPTS left out: every test requires test_helper.rb, so
  # following it would choose every test for each file it requires, and the
  # fixtures are data.
  UNFOLLOWED = %r{\Atest/(?:test_helper\.rb\z|fixtures/)}
  # What require_relative is given, in a Ruby file.
  REQUIRED = /^\s*require_relative[ (]+["']([^"']+)["']/
  # A call that lists files, or one into the tasks that list them.
  LISTS = /\bDir(?:\.(?:glob|children|each_child|entries)\b|\[)|\bFind\.find\b|ls-files|\b(?:LintFiles|TestTiers)\./
  # A name a test reaches the repository by. Each test starts in an empty
  # folder (test/test_helper.rb), so it has no relative path to it.
  REPOSITORY = /\bROOT\b|__dir__|\bTEMPLATES\b/
  # The words of a test whose set is the test files.
  TEST_SET = %r{test/\*\*/\*_test\.rb|\bTestTiers\.}

  # The tests of the repository at +root+ that a change to +changed+, paths
  # in it, of which it adds or removes +added_or_removed+, calls for;
  # +durations+ is test/durations.yml, each file's seconds by platform.
  def initialize(root:, changed:, added_or_removed:, durations:)
    @root = root
    @changed = changed
    @added_or_removed = added_or_removed
    @durations = durations
  end

  # The unit test files to run, relative to the repository, the surest
  # first.
  def files = called_for - slow

  # The slow ones the change calls for, which CI runs.
  def slow = called_for.select { |file| @durations.any? { |_platform, seconds| seconds.fetch(file, 0) > SLOW } }

  private def called_for
    @called_for ||= (@changed & tests) | @changed.flat_map { |path| named_for(path) }.uniq | listing |
      @changed.flat_map { |path| reaching(path) }.uniq.sort
  end

  private def listing
    wanted = listed_sets or return []

    tests.select { |test| text(test).then { |text| text.match?(LISTS) && text.match?(REPOSITORY) && text.match?(wanted) } }
  end

  # What a test that lists files says of its set when this change calls
  # for it, or nil when it calls for none.
  private def listed_sets
    return // if @added_or_removed.any?

    TEST_SET if @changed.any? { |path| path.start_with?("test/") && path.end_with?("_test.rb") }
  end

  private def tests = @tests ||= TestTiers.files(:unit, @root)

  private def named_for(path)
    stem = File.basename(path, ".*")
    ["test/#{stem}_test.rb", "test/#{File.basename(File.dirname(path))}_#{stem}_test.rb"] & tests
  end

  private def reaching(path)
    return [] if tests.include?(path)

    mentioning(path) | (path.match?(LIB) ? naming(path) : [])
  end

  # The tests that name the constant of the file of lib/ at +path+, or
  # where none does, of the nearest files of lib/ that use it. Fledge's
  # tests load all of lib/, so they seldom require one file of it.
  private def naming(path)
    seen = files = [path]
    until files.empty?
      named = Regexp.union(files.map { |file| constant(file, 2) })
      found = tests.select { |test| named.match?(text(test)) }
      return found unless found.empty?

      # Code inside the module uses a constant by its last name alone.
      used = Regexp.union(files.map { |file| constant(file, 1) })
      files = (lib - seen).select { |file| used.match?(text(file)) }
      seen += files
    end
    []
  end

  # The last +parts+ names of the constant a file of lib/ is named for,
  # whatever their capitals: mac_signing.rb's is MacSigning, and cli.rb's
  # is CLI.
  private def constant(path, parts)
    names = path.delete_prefix("lib/").delete_suffix(".rb").split("/").last(parts)
    /\b(?=[A-Z])(?i:#{names.map { |name| Regexp.escape(name.delete('_')) }.join('::')})\b/
  end

  private def lib = @lib ||= Dir.glob("lib/**/*.rb", base: @root).sort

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
