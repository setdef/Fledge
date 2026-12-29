# frozen_string_literal: true

require "json"
require_relative "../entry"
require_relative "layout"
require_relative "origin"
require_relative "record"

module Fledge
  class VendoredGems
    # Where an app has the compiled files of one of its gems, and what they
    # were compiled from (Origin), for the Fledge in the app to use them
    # again: a file of JSON for each gem, in Fledge's folder there.
    #
    # It has only paths, and the app the files, since macOS and Windows sign
    # the files where they are, after this is written, and a second copy in an
    # archive would be code that nobody signed.
    #
    # Whoever can change the app can change such a file, so #record takes only
    # what is in the app, and what a build leaves (Layout).
    class Manifest < Data.define(:origin, :folder, :gem_dir, :extension_dir, :built, :extensions) # :nodoc:
      # The Manifest of +compiled+, a Fledge::CompiledGem of the origin
      # +origin+, in an app whose gem folder is +gem_dir+ and which has files at
      # +paths+: a gem from a folder has nothing in the gem folder.
      def self.of(compiled, origin:, gem_dir:, paths:)
        folder = Pathname(compiled.installed_path(gem_dir)).cleanpath.to_s
        extension_dir = compiled.extension_dir
        held = -> (entries, at) { entries.map(&:path).select { |path| paths.include?("#{at}/#{path}") } }
        new(origin:, folder:, gem_dir:, extension_dir:, built: held.call(compiled.built, folder),
          extensions: held.call(compiled.extensions, "#{gem_dir}/#{extension_dir}"))
      end

      # The Manifest that +text+ holds. Raises Record::Unusable for text that no
      # Fledge writes.
      def self.read(text)
        said = JSON.parse(text)
        new(origin: Origin.from(said.fetch("origin")), folder: path(said["folder"]), gem_dir: path(said["gem_dir"]), extension_dir: path(said["extension_dir"]),
          built: said.fetch("built").map { |each| path(each) }, extensions: said.fetch("extensions").map { |each| path(each) })
      rescue JSON::ParserError, KeyError, TypeError, ArgumentError, NoMethodError
        raise Record::Unusable, "is damaged"
      end

      private_class_method def self.path(said) # :nodoc:
        raise TypeError, "not a path in an app" unless said.is_a?(String) && Entry.safe_path?(said)

        said
      end

      # The text that ::read reads.
      def to_s
        "#{JSON.pretty_generate(to_h.merge(origin: origin.to_h))}\n"
      end

      # The Record of the gem, with the bytes that the app at +app+ has. Raises
      # Record::Unusable when the app lacks a file, or has one that leads out
      # of it.
      def record(app)
        entries = {
          Layout::FOLDER => [Entry.directory(extension_dir)],
          "built" => held(app, folder, built),
          "extensions" => held(app, "#{gem_dir}/#{extension_dir}", extensions),
        }
        Layout.check(origin.platform, {}, entries)
        Record.new(origin:, libraries: {}, entries:)
      rescue Record::Unusable
        raise
      rescue Error
        raise Record::Unusable, "is damaged"
      end

      private def held(app, folder, paths)
        paths.each do |path|
          at = "#{folder}/#{path}"
          full = File.join(app, at)
          raise Record::Unusable, "lacks #{path}, which a build left there" unless File.exist?(full) || File.symlink?(full)
          raise Record::Unusable, "has a link out of the app, #{path}" if Entry.leads_out?(app, at)
        end
        Entry.at(File.join(app, folder), paths).uniq(&:path).select { |entry| paths.include?(entry.path) }
      end
    end
  end
end
