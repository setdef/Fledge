# frozen_string_literal: true

# Records which of the repository's Ruby files a process loads, which of
# their methods run, which it reads as text, and whether it lists a folder
# that can hold one, for the check before a push
# (tasks/test_passes.rb). The check's integration steps load it
# into every Ruby they start through RUBYOPT, and every process those
# start inherits RUBYOPT unless it is given another environment, so the
# record covers each fledge build a test runs as well as the test's
# process. It does nothing in a Ruby other than the one the check runs,
# such as a runtime's, which loads none of the repository's code.
#
# Each process writes what it used to a separate file in the folder in
# FLEDGE_USED_CODE, under the test file in FLEDGE_USED_CODE_TEST when the
# use began (tasks/used_code_tests.rb sets it in a test's
# process; a child inherits it).
module UsedCode
  # The variables that turn the record on, name the test file, and name
  # the repository and the Ruby the record is for.
  OUT = "FLEDGE_USED_CODE"
  TEST = "FLEDGE_USED_CODE_TEST"
  ROOT = "FLEDGE_USED_CODE_ROOT"
  RUBY = "FLEDGE_USED_CODE_RUBY"
  # The process that starts the tests, which records nothing (.start).
  RUNNER = "FLEDGE_USED_CODE_RUNNER"

  # The variables that start the record, into the folder +folder+, in
  # every Ruby a step of the check starts: the step's first Ruby is the
  # +runner+, which starts the tests and records nothing, unless the
  # runner is given ("none" names no process).
  def self.environment(folder, runner: nil)
    {
      OUT => folder,
      ROOT => File.expand_path("..", __dir__),
      RUBY => RbConfig.ruby,
      RUNNER => runner,
      # A test that runs such a step runs it inside a test of its own.
      TEST => nil,
      "RUBYOPT" => ["-r#{File.expand_path(__FILE__)}", ENV.fetch("RUBYOPT", nil)].compact.join(" "),
    }
  end

  # The folders whose files are data a test copies, never code it loads.
  DATA = %r{\A(?:test/fixtures|examples|tmp)(?:/|\z)}

  # Every call that reads a file whole or opens it, on IO and so on File.
  module Reads
    %i[read binread readlines foreach open].each do |name|
      define_method(name) do |*arguments, **options, &block|
        UsedCode.read(arguments.first)
        super(*arguments, **options, &block)
      end
    end
  end

  # Every call that lists a folder.
  module Lists
    %i[glob [] children entries each_child foreach].each do |name|
      define_method(name) do |*arguments, **options, &block|
        UsedCode.list(arguments.first, options[:base])
        super(*arguments, **options, &block)
      end
    end
  end

  # Starts the record in this process, when the environment asks for it
  # and this is the Ruby the environment gives.
  def self.start
    return unless ENV.key?(OUT) && defined?(RbConfig) && RbConfig.ruby == ENV[RUBY]
    # The first process, rake, and bundle exec before it in the same
    # process, starts the tests and runs none, so it records nothing:
    # reading tasks/ and listing test/ to find the tests would count for
    # every test.
    return ENV[RUNNER] ||= Process.pid.to_s if [nil, Process.pid.to_s].include?(ENV[RUNNER])

    require "coverage"
    Coverage.start(methods: true)
    @root = File.join(ENV.fetch(ROOT), "")
    @out = ENV.fetch(OUT)
    @count = 0
    @read = {}
    @lists = false
    IO.singleton_class.prepend(Reads)
    Dir.singleton_class.prepend(Lists)
    at_exit { flush }
  rescue RuntimeError
    nil
  end

  # Whether this process records what it uses.
  def self.started? = !@out.nil?

  # Writes what this process used since the last call, under the test
  # file named now, and starts counting again.
  def self.flush
    lines = ["pid #{Process.pid}", "test #{ENV.fetch(TEST, '')}"]
    lines << "lists" if @lists
    @read.each_key { |path| lines << "read #{path}" }
    Coverage.result(stop: false, clear: true).each do |path, coverage|
      next unless (relative = inside(path))

      lines << "load #{relative}"
      coverage.fetch(:methods, {}).each { |(_, _, line, column), count| lines << "ran #{line} #{column} #{relative}" if count.positive? }
    end
    @read = {}
    @lists = false
    File.write(File.join(@out, "#{Process.pid}-#{@count += 1}.txt"), "#{lines.join("\n")}\n")
  end

  # Writes +line+ to this process's notes, for the check to read.
  def self.note(line)
    File.write(File.join(@out, "#{Process.pid}-notes.txt"), "#{line}\n", mode: "a")
  end

  # Notes a read of +path+, when it is a Ruby file of the repository.
  def self.read(path)
    relative = (path.respond_to?(:to_path) || path.is_a?(String)) ? inside(File.expand_path(path)) : nil
    @read[relative] = true if relative && code?(relative)
  end

  # Notes a listing of +pattern+'s folder, under +base+ when given, when
  # that folder can hold a Ruby file of the repository.
  def self.list(pattern, base)
    return unless pattern.is_a?(String) || pattern.respond_to?(:to_path)

    folder = File.expand_path(pattern.to_s[/\A[^*?\[{]*/].sub(%r{[^/]*\z}, ""), base || Dir.pwd)
    relative = inside(File.join(folder, ""))&.chomp("/")
    @lists = true if relative && !relative.match?(DATA)
  end

  private_class_method def self.inside(path)
    path.delete_prefix(@root) if path.start_with?(@root)
  end

  private_class_method def self.code?(relative)
    (relative.end_with?(".rb") || relative == "exe/fledge") && !relative.match?(DATA)
  end
end

UsedCode.start
