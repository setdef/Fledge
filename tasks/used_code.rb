# frozen_string_literal: true

# Records which of the repository's Ruby files a process loads, which of
# their methods run, which it reads as text, whether it lists a folder
# that can hold one, and whether it starts a process in the repository or
# names a path in it to one, for the check before a push
# (tasks/test_passes.rb). The check's steps of tests load it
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

  # The variables that start the record of what the repository at +root+
  # holds, into the folder +folder+, in every Ruby a step of the check
  # starts: the step's first Ruby is the +runner+, which starts the tests
  # and records nothing, unless the runner is given ("none" names no
  # process).
  def self.environment(folder, runner: nil, root: File.expand_path("..", __dir__))
    {
      OUT => folder,
      ROOT => root,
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

  # File.new, File.open, and Kernel#open, which open a file without
  # IO's methods above.
  module Opens
    def initialize(path, *, **, &)
      UsedCode.read(path)
      super
    end
  end

  # A module of the methods +names+, each of which notes the process it
  # starts (.started), private as Kernel's are when +hidden+.
  def self.starts(names, hidden: false)
    Module.new do
      names.each do |name|
        define_method(name) do |*arguments, **options, &block|
          UsedCode.started(arguments, options)
          super(*arguments, **options, &block)
        end
        private(name) if hidden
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
    # The repository's path, ending where a name can't go on, so that a
    # folder beside it whose name starts with its name isn't in it.
    @named = /#{Regexp.escape(ENV.fetch(ROOT).chomp('/'))}(?![\w.+@~-])/
    @out = ENV.fetch(OUT)
    @count = 0
    @read = {}
    @lists = {}
    @starts = false
    IO.singleton_class.prepend(Reads)
    File.prepend(Opens)
    Dir.singleton_class.prepend(Lists)
    # Open3, system, and backquotes start a process through these. exec is
    # left out: it replaces this process without running at_exit, so a note
    # of it would never be written.
    Kernel.prepend(starts(%i[spawn system `], hidden: true))
    Kernel.singleton_class.prepend(starts(%i[spawn system `]))
    Process.singleton_class.prepend(starts(%i[spawn]))
    IO.singleton_class.prepend(starts(%i[popen]))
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
    @lists.each_key { |folder| lines << "lists #{folder}" }
    lines << "starts" if @starts
    @read.each_key { |path| lines << "read #{path}" }
    Coverage.result(stop: false, clear: true).each do |path, coverage|
      next unless (relative = inside(path))

      lines << "load #{relative}"
      coverage.fetch(:methods, {}).each { |(_, _, line, column), count| lines << "ran #{line} #{column} #{relative}" if count.positive? }
    end
    @read = {}
    @lists = {}
    @starts = false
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
  # that folder is the repository's and can hold a Ruby file of it.
  def self.list(pattern, base)
    return unless pattern.is_a?(String) || pattern.respond_to?(:to_path)

    folder = File.expand_path(pattern.to_s[/\A[^*?\[{]*/].sub(%r{[^/]*\z}, ""), base || Dir.pwd)
    relative = inside(File.join(folder, ""))&.chomp("/")
    @lists[relative] = true if relative && !relative.match?(DATA) && !setup?
  end

  # Notes a process started with +arguments+ and +options+, as
  # Process.spawn takes them, when its working folder, one of its
  # arguments, or a variable given it names a path in the repository:
  # git, a shell, or tar there reads files that no record shows.
  def self.started(arguments, options)
    return if recorded?(arguments, options) || setup?

    given = [*arguments, options].flatten.flat_map { |part| part.is_a?(Hash) ? part.values : [part] }.flatten
    folder = [*arguments, options].grep(Hash).filter_map { |hash| hash[:chdir] }.last || Dir.pwd
    @starts = true if [File.expand_path(folder.to_s), *given].any? { |word| (word.is_a?(String) || word.respond_to?(:to_path)) && word.to_s.match?(@named) }
  end

  # Whether Bundler is setting up this process (bundler/setup, which
  # RUBYOPT loads in every process bundle exec starts). It reads Gemfile,
  # Gemfile.lock, and fledge.gemspec, which lists the gem's files with
  # git, and it finds the gemspecs and the folders of manual pages by
  # their names. Those files are in every test's rest
  # (tasks/test_passes.rb), and the paths it finds are too, so what it
  # lists or starts counts for no test.
  private_class_method def self.setup? = caller_locations.any? { |location| location.path.end_with?("/bundler/setup.rb") }

  # Whether +relative+, a path in the repository, is a Ruby file of it.
  def self.code?(relative) = (relative.end_with?(".rb") || relative == "exe/fledge") && !relative.match?(DATA)

  # Whether a process started with +arguments+ and +options+ is the Ruby
  # the record is for, with the record's variables, which writes down what
  # it does itself, under the test that started it.
  private_class_method def self.recorded?(arguments, options)
    words = arguments.flatten
    given = words.first.is_a?(Hash) ? words.shift : {}
    kept = [*words.grep(Hash), options].none? { |hash| hash[:unsetenv_others] } && (given.keys & [OUT, ROOT, RUBY, TEST, RUNNER, "RUBYOPT"]).empty?
    kept && words.first == ENV[RUBY] && ENV.fetch("RUBYOPT", "").include?("-r#{File.expand_path(__FILE__)}")
  end

  private_class_method def self.inside(path)
    path.delete_prefix(@root) if path.start_with?(@root)
  end
end

UsedCode.start
