# frozen_string_literal: true

require_relative "../cache_tag"

module Fledge
  class NativeBuild
    # What Cargo built in a gem's folder for the computer that builds, which it
    # calls the host: the crates' procedural macros, which are shared libraries
    # that rustc loads, their build scripts, and what those two need. They run
    # while the gem compiles, and no app needs them.
    #
    # Cargo writes them where it builds the gem's library. Told of a target, as
    # a build for another platform tells it (<tt>CARGO_BUILD_TARGET</tt>), it
    # has a folder for that target (<tt>target/TRIPLE/release</tt>), and
    # <tt>target/release</tt> is the host's. Told of none, it builds everything
    # in <tt>target/release</tt>, and only a macro or a build script can be told
    # from what is the app's.
    #
    # An instance answers for one gem's folder, or for the files that a project
    # keeps of one.
    class CargoHost # :nodoc:
      # What Cargo notes of rustc, at the top of its target folder, unless
      # +CARGO_CACHE_RUSTC_INFO+ is 0.
      NOTES = ".rustc_info.json"

      # What Cargo's CACHEDIR.TAG says after the signature. Cargo tags a target
      # folder that it makes, and each target's folder in it.
      TAG = "created by cargo"

      # What a build for the host has below a folder of Cargo's, in a profile's
      # (+release+): the folders that Cargo works in, and its locks. A library
      # beside those can be one that the gem's build copied there.
      WORK = %r{\A[^/]+/(?:(?:build|deps|incremental|\.fingerprint)/|\.cargo-)}

      # A build script, and what the linker writes beside it, as Cargo names
      # them: with dashes and underscores up to Cargo 1.99, and with
      # underscores from 1.100.
      SCRIPT = %r{/build/(?:.+/)?build[-_]script[-_][^/]*\z}

      # The symbol by which a procedural macro's library gives rustc its macros,
      # which no other library has.
      MACRO = /rustc_proc_macro_decls_\h+__/n

      # Answers for the files of +folder+, a Fledge::GemFolder.
      def self.in(folder, cross:)
        new(folder.files, cross:) { |path| folder.read(path) }
      end

      # Answers for the files at +paths+, each of which the block reads. +cross+
      # says that the gem is compiled for another platform than the host's.
      def initialize(paths, cross:, &read)
        @paths = paths.to_set
        @cross = cross
        @read = read
      end

      # Whether Cargo built the file at +path+ for the host. A link is never one
      # that it did.
      def built?(path)
        @paths.include?(path) && (in_its_place?(path) || macro?(path))
      end

      # Whether the file at +path+ is where Cargo has what is the host's.
      private def in_its_place?(path)
        folder = targets.find { |each| path.start_with?(each) } or return false
        place = path.delete_prefix(folder)
        place.match?(SCRIPT) || (@cross && place.match?(WORK))
      end

      private def macro?(path)
        path.match?(BuiltFiles::LIBRARY) && @read.call(path).b.match?(MACRO)
      end

      # Cargo's target folders, each with a separator after it. The folder of
      # one target, in one of them, isn't another.
      private def targets
        @targets ||= begin
          folders = @paths.select { |path| mark?(path) }.map { |path| path.delete_suffix(File.basename(path)) }.uniq
          folders.reject { |folder| folders.any? { |other| other != folder && folder.start_with?(other) } }
        end
      end

      private def mark?(path)
        name = File.basename(path)
        name == NOTES || (name == CacheTag::FILE && @read.call(path).b.include?(TAG))
      end
    end
  end
end
