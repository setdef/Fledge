# frozen_string_literal: true

require "open3"

# Which of the repository's files the integration tests read, found from
# their code. The search starts at the code that every integration test
# runs (the tests, test/support/, test/test_helper.rb, lib/, and exe/). It
# follows each string in a file that holds the path of another tracked
# file (a require_relative, a path such as "../../tasks/pin_hold" or
# ".github/scripts/pin-watch.sh", or the name of a script that File.join
# assembles from parts) to that file, and on through that file's strings.
# A path counts as read when the search reaches it as a file, or when a
# string outside a comment, in a file the search reaches, holds it.
#
# That finds too much: a string that holds README.md in a fixture
# repository counts as a read of the repository's README.md. It finds too
# little where code builds a path from pieces that no string holds, as
# Dir.glob over the repository's root would; no integration test does.
class IntegrationReads
  # The files whose strings are searched.
  CODE = %r{\.(?:rb|rake|sh|ps1|gemspec)\z|\A(?:exe/|bin/|Rakefile\z|Gemfile\z|Steepfile\z)}
  # The files read as data, which name other files of the repository
  # (runtime/upstreams.yml lists the documents a pin's version is
  # written in), and so are searched too.
  DATA = /\.(?:ya?ml|toml|kdl|json)\z/
  # Where the search starts.
  SEEDS = %r{\A(?:test/(?:integration|support)/|lib/|exe/|test/test_helper\.rb\z)}
  # Where a file's name alone, quoted, reaches the file: a script a test
  # runs is found by "mise-install.sh" in File.join(ROOT, ".github",
  # "scripts", "mise-install.sh").
  SCRIPTS = %r{\A(?:tasks/|\.github/scripts/|runtime/|bin/)}

  # The search of the repository at +root+ (files git tracks), leaving out
  # the files in +apart+, which say what the check leaves unrun.
  def initialize(root:, apart: [])
    @root = root
    @apart = apart
    @tracked = nil
    @reached = nil
    @texts = {}
  end

  # The reads of +path+ (a file, or a folder with a trailing slash): the
  # path itself when the search reaches it, and "file:line: text" for each
  # line outside a comment that holds it.
  def readers(path)
    named = reached.select { |file| path.end_with?("/") ? file.start_with?(path) : file == path }
    named + reached.flat_map { |file| naming(file, path) }
  end

  private def reached
    @reached ||= begin
      found = Set.new(tracked.select { |file| file.match?(SEEDS) && file.match?(CODE) && !@apart.include?(file) })
      queue = found.to_a
      until queue.empty?
        file = queue.shift
        strings(file).flat_map { |string| files_named(file, string) }.each { |other| queue << other if found.add?(other) }
      end
      found
    end
  end

  private def naming(file, path)
    last = Regexp.escape(File.basename(path))
    lines(file).filter_map do |line, number|
      "#{file}:#{number}: #{line.strip}" if line.include?(path) || line.match?(/["']#{last}["']/)
    end
  end

  # The tracked files that +string+, in +file+, holds the path of.
  private def files_named(file, string)
    from_here = Pathname.new(File.join(File.dirname(file), string)).cleanpath.to_s
    stem = string.sub(%r{\A(?:\.\./)+}, "")
    candidates = [from_here, stem, string].flat_map { |name| [name, "#{name}.rb", "#{name}.rake"] }
    named = candidates.select { |name| tracked_set.include?(name) }
    named += scripts.fetch(string, []) if string.match?(/\A[\w.-]+\z/)
    named.select { |name| (name.match?(CODE) || name.match?(DATA)) && !@apart.include?(name) }
  end

  private def scripts
    @scripts ||= tracked.select { |file| file.match?(SCRIPTS) }.group_by { |file| File.basename(file) }
  end

  private def strings(file)
    lines(file).flat_map { |line, _number| line.scan(/["']([^"'\n]+)["']/).flatten }
  end

  # Each line of +file+ that is not a comment, with its number.
  private def lines(file)
    @texts[file] ||= File.binread(File.join(@root, file)).force_encoding(Encoding::UTF_8).scrub.lines.each_with_index
      .map { |line, index| [line, index + 1] }.reject { |line, _number| line.lstrip.start_with?("#") }
  end

  private def tracked
    @tracked ||= begin
      out, status = Open3.capture2("git", "ls-files", "-z", chdir: @root)
      raise "git ls-files failed in #{@root}" unless status.success?

      out.split("\0")
    end
  end

  private def tracked_set = @tracked_set ||= Set.new(tracked)
end
