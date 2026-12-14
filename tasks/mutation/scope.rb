# frozen_string_literal: true

require_relative "report"

module Mutation
  # Which files of lib/ a run covers, in the repository at +root+: for a
  # push, the files of lib/ that changed and those whose own unit tests
  # changed; or every file; or one part of every file, for a run that
  # splits lib/ over several processes. It reads no more of the repository
  # than the names and sizes of files, so that the plan of a run of CI,
  # which has only Ruby's standard library, can ask it (tasks/ci_plan.rb).
  class Scope
    # A Ruby file of lib/.
    LIBRARY = %r{\Alib/.*\.rb\z}

    # The files a run covers, +dropped+, the files of lib/ that a change
    # deleted, which the record must forget, and whether the files are
    # +whole+, every file of lib/.
    Selection = Data.define(:files, :dropped, :whole) do
      def initialize(files:, dropped:, whole: false) = super

      # Every path the selection names, sorted.
      def paths = (files + dropped).sort
    end

    # A scope over the repository at +root+, whose files of lib/ are
    # +library+ when given, as a list of its tracked files is, and else
    # those the folder holds.
    def initialize(root:, library: nil)
      @root = root
      @library = library&.grep(LIBRARY)&.sort
    end

    # The Selection that +changed+, paths relative to the root, make: each
    # changed Ruby file of lib/, and each file of lib/ that a changed test
    # in test/, not in test/integration, is named for (#owns?).
    def selection(changed)
      touched = changed.select { |path| path.match?(LIBRARY) }
      tests = changed.filter_map { |path| path[%r{\Atest/([^/]+)_test\.rb\z}, 1] }
      owned = library.select { |file| tests.any? { |test| owns?(file, test) } }
      Selection.new(files: (owned + (touched & library)).uniq.sort, dropped: (touched - library).sort)
    end

    # The Selection of the files named, which must all be Ruby files of
    # lib/; one that is no longer there is dropped.
    def named(paths)
      paths.each { |path| raise Error, "#{path} is no Ruby file of lib/" unless path.match?(LIBRARY) }
      Selection.new(files: (paths & library).sort, dropped: (paths - library).sort)
    end

    # The Selection of every Ruby file of lib/.
    def all
      Selection.new(files: library, dropped: [], whole: true)
    end

    # The Selection of part +index+ of +count+ parts of every file of lib/,
    # each file in one part: the largest file first into the part with
    # the fewest bytes so far, since a file's size is near the count of
    # changes to try and the time they take. The parts are the same on
    # every computer for the same files.
    def shard(index, count)
      unless count.positive? && (1..count).cover?(index)
        raise Error, "shard #{index} of #{count} is none of the shards: it takes a number from 1 to the number of shards"
      end

      parts = Array.new(count) { [0, []] }
      library.sort_by { |file| [-File.size(File.join(@root, file)), file] }.each do |file|
        part = parts.min_by(&:first)
        part[0] += File.size(File.join(@root, file))
        part[1] << file
      end
      Selection.new(files: parts.fetch(index - 1).last.sort, dropped: [])
    end

    # Whether the unit test named +test+ (test/NAME_test.rb) is +file+'s
    # own: it is named for the file's path under lib/fledge with its
    # slashes as underscores, or for that and more words after it, or for
    # the file's own name alone, or for the file of a folder that holds
    # it, as bundle_test.rb is for lib/fledge/bundle/selection.rb. Tests of
    # a file under another name are the run of the whole of lib/'s.
    def owns?(file, test)
      stem = path_stem(file)
      names = [stem, File.basename(file, ".rb"), *folders(file).map { |folder| path_stem(folder) }]
      test == stem || test.start_with?("#{stem}_") || names.include?(test)
    end

    # The Ruby files of lib/, sorted.
    private def library
      @library ||= Dir.glob("lib/**/*.rb", base: @root).sort
    end

    # The files that name the folders above +file+ in lib/fledge, such as
    # lib/fledge/bundle.rb for lib/fledge/bundle/selection.rb.
    private def folders(file)
      parts = file.delete_prefix("lib/fledge/").delete_prefix("lib/").split("/")[0...-1]
      (1..(parts.size)).map { |size| "lib/fledge/#{parts.first(size).join('/')}.rb" }
    end

    private def path_stem(file) = file.delete_prefix("lib/fledge/").delete_prefix("lib/").delete_suffix(".rb").tr("/", "_")
  end
end
