# frozen_string_literal: true

require "json"
require_relative "../archive"
require_relative "../error"
require_relative "ruby"

module Fledge
  class RuntimeJoin
    # The file at a kit's top that says which archive of Outfit's the kit
    # was built on, and what fits it to that archive. No runtime holds it.
    MANIFEST = "fledge-kit.json"

    # What a kit says of itself: the folder at its top, which its runtime
    # has too, the archive of Outfit's it was built on and tested with, and
    # what Fledge::RuntimeJoin needs to fit the kit to another.
    class Kit < Data.define(:path, :top, :ruby, :fit)
      # What a person can do about a kit that doesn't fit the archive it was
      # built on, since nothing they chose is at fault.
      FAULT = "This is a fault in Fledge: report it at https://github.com/setdef/Fledge/issues."

      # What fits a kit to the ruby it was built on: the name of the folder
      # that holds that ruby's standard library in lib/ruby, and the path in
      # a runtime of each library of the ruby's that a program of Fledge's
      # loads, by the SPDX identifier the kit's bill of materials gives it.
      class Fit < Data.define(:library, :loads) # :nodoc:
      end

      # What the kit at +path+ says. Raises Fledge::Error when it is no kit.
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::RuntimeJoin::Kit.read("fledge-kit-0.33.0-x86_64-linux.tar.gz").release # => "v0.5.0"
      #--
      # SPDX-SnippetEnd
      #++
      def self.read(path)
        manifest = Archive.names(path).find { |name| File.basename(name) == MANIFEST } or
          raise Error, "#{path} is no kit: it holds no #{MANIFEST}"
        said = JSON.parse(Archive.read(path, manifest))
        outfit = said.fetch("outfit")
        ruby = Ruby.new(url: outfit.fetch("url"), sha256: outfit.fetch("sha256"), pinned_by: "#{path} was tested with", advice: FAULT)
        fit = said["fit"]&.then { |each| Fit.new(library: each.fetch("library"), loads: each.fetch("loads")) }
        new(path:, top: File.dirname(manifest), ruby:, fit:)
      end

      # Where Outfit publishes the archive.
      def url
        ruby.url
      end

      # The archive's SHA-256.
      def sha256
        ruby.sha256
      end

      # The name Outfit publishes its archive under.
      def name
        ruby.name
      end

      # The release of Outfit's that publishes its archive, by the archive's
      # URL, or +nil+ for a URL that is no release's.
      def release
        ruby.release
      end
    end
  end
end
