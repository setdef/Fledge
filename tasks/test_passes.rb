# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "open3"
require_relative "skip_line"
require_relative "source_digest"
require_relative "used_code"

# The test files of a tier that passed on this computer, each with what
# its run used, so that the check before a push (tasks/check.rake) runs
# only the files whose inputs changed since they passed, as a build tool
# reruns a step only when its inputs change. A file's record holds:
#
# - for each Ruby file of the repository that the test's processes loaded
#   (tasks/used_code.rb), the digest of its outline and of each method the
#   test ran (tasks/source_digest.rb), and git's object ID of each one
#   they read as text;
# - how many tests the file has, and how many of them skipped, for each
#   message, so that the check can say what only CI runs for a file it
#   doesn't run again (SkipLine);
# - one digest of every other file the check reads, the rest;
# - the digest of what the run had besides the repository's files: the
#   runtimes, the Ruby, PATH, and the FLEDGE_ variables
#   (TestPasses.environment).
#
# A Ruby file that some record shows a test loading is code, which a test
# uses only by loading it, so a test that didn't load it leaves it out of
# its rest. A test whose processes listed a folder that can hold code
# keeps every file in its rest, since a file added there changes what
# it finds. Any other file is
# data, which any test may read in any way, and is in every test's rest.
# A tier can hold to every file, code included, a test that listed a
# folder of code or started a process about the repository, which may
# have read any file in a way no record shows.
class TestPasses
  # Where the records of the integration tests' passes are, relative to
  # the repository.
  INTEGRATION = File.join("tmp", "integration-passes.json")
  # Where the records of the unit tests' passes are.
  UNIT = File.join("tmp", "unit-passes.json")

  # The digest of what a run has besides the repository's files: each
  # runtime archive in the folder +runtimes+ by name, size, and time, the
  # Ruby that runs the check, and, of the variables +env+, PATH, which
  # finds every other tool, and each whose name starts with FLEDGE_, such
  # as the FLEDGE_REQUIRE_* variables, which make a test that would skip
  # fail.
  def self.environment(runtimes, env = ENV)
    archives = runtimes ? Dir.children(runtimes).sort.map { |name| [name, File.size(File.join(runtimes, name)), File.mtime(File.join(runtimes, name)).to_f] } : []
    variables = env.to_h.select { |name, _| name.start_with?("FLEDGE_") }.sort
    Digest::SHA256.hexdigest(JSON.generate([archives, RbConfig.ruby, RUBY_DESCRIPTION, env.fetch("PATH", ""), variables]))
  end

  # The records in +store+ (such as INTEGRATION) of the repository at
  # +root+, for a run with the digest +environment+ (.environment), where
  # +ignored+ answers whether no test of the tier reads a path
  # (FastCheck.unread?), and +whole+ whether a test that listed a folder
  # of code or started a process about the repository keeps every file in
  # its rest.
  def initialize(root:, store:, environment:, ignored: -> (_) { false }, whole: false)
    @root = root
    @environment = environment
    @ignored = ignored
    @whole = whole
    @store = File.join(root, store)
  end

  # Whether +test+, a test file, has to run: it has no
  # record, its record lacks the skips (an earlier check wrote it), or an
  # input differs from its record's.
  def runs?(test)
    record = records[test]
    return true unless record && record["environment"] == @environment && record.key?("skips")

    record["code"].any? { |path, used| changed?(path, used) } ||
      record["text"].any? { |path, id| current[path] != id } || rest(record) != record["rest"]
  end

  # The test files whose record still holds.
  def reused(tests) = tests.reject { |test| runs?(test) }

  # The lines (SkipLine) for the skips that the passes of +tests+ had, as
  # the check prints them for a file it runs.
  def skipped(tests)
    tests.flat_map do |test|
      record = records.fetch(test)
      record["skips"].map { |message, count| SkipLine.new(file: test, skipped: count, tests: record["tests"], message:).to_s }
    end
  end

  # Reads what the processes of a run wrote into +folder+
  # (tasks/used_code.rb) and records each test file that passed whole,
  # if the files are what they were in +before+ (#files, taken before
  # the run): a file edited during the run makes the run's use of code
  # say nothing about the file's text now.
  def record(folder, before:)
    return false unless files == before

    @current = before
    used = Use.new(folder)
    passed = used.passed.to_h { |test| [test, entry(used, test, before)] }
    records.merge!(passed)
    @code_of_every_record = @rests = nil
    passed.each_value { |entry| entry["rest"] = rest(entry) }
    FileUtils.mkdir_p(File.dirname(@store))
    File.write("#{@store}.new", JSON.generate(records))
    File.rename("#{@store}.new", @store)
    true
  end

  # Each file of the repository that git tracks or would track, but for
  # those no test of the tier reads, by its path, with git's object ID of
  # its content now.
  def files
    paths = git("ls-files", "-z", "--cached", "--others", "--exclude-standard").split("\0").uniq
    paths = paths.reject { |path| @ignored.call(path) }.select { |path| File.file?(File.join(@root, path)) && !File.symlink?(File.join(@root, path)) }
    paths.zip(git("hash-object", "--no-filters", "--stdin-paths", stdin: paths.join("\n")).split).to_h
  end

  # What the processes of one run used, by test file, from the files
  # tasks/used_code.rb wrote.
  class Use
    # The use the files in +folder+ hold.
    def initialize(folder)
      # A file can define several classes of tests, each noted apart.
      @counts = {}
      @results = Hash.new { |hash, key| hash[key] = [] }
      @skips = Hash.new { |hash, key| hash[key] = Hash.new(0) }
      @runners = Hash.new { |hash, key| hash[key] = [] }
      @parts = []
      Dir.glob("*.txt", base: folder).sort.each do |name|
        lines = File.read(File.join(folder, name)).lines(chomp: true)
        name.end_with?("-notes.txt") ? note(name[/\A\d+/], lines) : part(lines)
      end
    end

    # The test files whose every test ran and passed or skipped.
    def passed
      @counts.select { |test, count| @results[test].size == count && @results[test].all?("passed") }.keys.sort
    end

    # How many tests +test+, a test file, has.
    def tests(test) = @counts.fetch(test, 0)

    # How many tests of +test+ skipped for each message.
    def skips(test) = @skips[test].dup

    # The folders of the repository that a process of +test+ listed ("" for
    # the repository's own).
    def listed(test) = parts(test).flat_map { |part| part[:lists] }.uniq.sort

    # Whether a process of +test+ started a process in the repository, or
    # named a path in it to one.
    def starts?(test) = parts(test).any? { |part| part[:starts] }

    # The Ruby files of the repository that a process of +test+ read as
    # text.
    def read(test) = parts(test).flat_map { |part| part[:read] }.uniq.sort

    # What the processes of +test+ ran: each Ruby file they loaded, with
    # the line and column of each method they ran in it.
    def code(test)
      parts(test).each_with_object({}) do |part, code|
        part[:load].each { |path| code[path] ||= [] }
        part[:ran].each { |line, column, path| (code[path] ||= []) << [line, column] }
      end
    end

    # What +test+'s processes wrote (#own), and what a process wrote that
    # started outside every test of every process that ran tests, which
    # may have been any test's.
    private def parts(test) = own(test) + shared

    # What +test+'s processes wrote, and what the process that ran its
    # tests wrote outside any test, such as loading the test files.
    private def own(test)
      @parts.select { |part| part[:test] == test || (part[:test].empty? && @runners[test].include?(part[:pid])) }
    end

    private def shared
      @shared ||= @runners.values.flatten.to_set.then { |runners| @parts.select { |part| part[:test].empty? && !runners.include?(part[:pid]) } }
    end

    private def part(lines)
      part = { pid: lines[0].delete_prefix("pid "), test: lines[1].delete_prefix("test").strip, lists: [], starts: lines.include?("starts"), read: [], load: [], ran: [] }
      lines.drop(2).each do |line|
        kind, rest = line.split(" ", 2)
        part[:load] << rest if kind == "load"
        part[:read] << rest if kind == "read"
        part[:lists] << rest.to_s if kind == "lists"
        part[:ran] << rest.split(" ", 3).then { |number, column, path| [Integer(number), Integer(column), path] } if kind == "ran"
      end
      @parts << part
    end

    private def note(pid, lines)
      lines.each do |line|
        kind, word, test = line.split(" ", 3)
        case kind
        when "tests" then @counts[test] = @counts.fetch(test, 0) + Integer(word)
        when "skipped" then skip(*JSON.parse(line.split(" ", 2).last))
        when "result"
          @results[test] << word
          @runners[test] |= [pid]
        end
      end
    end

    private def skip(file, message)
      @skips[file][message] += 1
    end
  end

  private def entry(used, test, before)
    text = used.read(test).to_h { |path| [path, before[path]] }
    {
      "environment" => @environment,
      "lists" => used.listed(test).any? { |folder| code_in?(folder, before) },
      "starts" => used.starts?(test),
      "code" => code(used.code(test)),
      "text" => text,
      "tests" => used.tests(test),
      "skips" => used.skips(test).to_a,
    }
  end

  private def records
    @records ||= File.file?(@store) ? JSON.parse(File.read(@store)) : {}
  rescue JSON::ParserError
    @records = {}
  end

  # The digests of the code +used+ (Use#code) loaded and ran, by path.
  private def code(used)
    used.to_h do |path, ran|
      digest = digest(path)
      [path, { "outline" => digest&.outline, "methods" => ran.filter_map { |at| digest&.methods&.[](at) }.uniq.sort }]
    end
  end

  private def changed?(path, used)
    digest = digest(path)
    return true unless digest

    digest.outline != used["outline"] || !(used["methods"] - digest.methods.values).empty?
  end

  private def digest(path)
    (@digests ||= {})[path] ||= begin
      file = File.join(@root, path)
      SourceDigest.new(File.read(file)) if File.file?(file)
    end
  end

  # The digest of every file but the code and text +record+ lists, and,
  # unless the record's test lists folders of code, the code any record
  # lists; or of every file, when the record's test may have read what no
  # record shows (#unseen?). Most records leave out the same files, so
  # each set of files left out is digested once.
  private def rest(record)
    left_out = unseen?(record) ? [] : [record["lists"] ? record["code"].keys : code_of_every_record, record["text"].keys]
    (@rests ||= {})[left_out] ||= Digest::SHA256.hexdigest(JSON.generate(current.except(*left_out.flatten).sort))
  end

  # Whether +folder+, a folder of the repository ("" for its own), holds a
  # Ruby file among +files+ (#files); a listing of any other can't have
  # found code.
  private def code_in?(folder, files) = files.each_key.any? { |path| UsedCode.code?(path) && (folder.empty? || path.start_with?("#{folder}/")) }

  private def unseen?(record) = @whole && (record["lists"] || record["starts"])

  private def code_of_every_record = @code_of_every_record ||= records.values.flat_map { |entry| entry["code"].keys }.uniq

  private def current = @current ||= files

  private def git(*arguments, stdin: nil)
    out, error, status = Open3.capture3("git", *arguments, chdir: @root, stdin_data: stdin.to_s)
    raise "git #{arguments.first} failed: #{error}" unless status.success?

    out
  end
end
