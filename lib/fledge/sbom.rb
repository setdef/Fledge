# frozen_string_literal: true

require "json"
require_relative "error"
require_relative "license_policy"

module Fledge
  # The software bill of materials a runtime holds: every component of it,
  # each with its license, as the license audit found them when Fledge's
  # CI built the runtime.
  #
  # A developer whose project builds on a platform's opt-in runtime
  # (ADR 111) takes on what its components' licenses ask, so
  # <tt>fledge build</tt> names the components whose licenses ask more
  # than a notice each time. The runtime says which it holds, in this
  # file, which every app built on it holds too, so Fledge keeps no
  # second list of them that could differ.
  #
  # This class reads the file, an SPDX 2.3 document in JSON, and picks
  # the components whose licenses ask for more than a notice and an
  # unmodified file (Fledge::LicensePolicy), which it calls copyleft. A component's published
  # source is a package of its own there, which it leaves out.
  #
  # A runtime on a ruby that Outfit built keeps Outfit's bill of
  # materials for that ruby (REFERRED), and its own bill lists what Fledge
  # adds and refers to Outfit's as an external document for the rest, so
  # the components of both count.
  #
  # Use it through Fledge::RuntimeContents#sbom or Fledge::BuiltApp#sbom.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   sbom = Fledge::Sbom.new(File.read("dist/Hello-x86_64-linux/notices/sbom.spdx.json"), "dist/Hello-x86_64-linux")
  #   sbom.copyleft.map(&:name) # => ["libfuse", "libxcrypt"]
  #--
  # SPDX-SnippetEnd
  #++
  class Sbom
    # The file's path in a runtime's top folder, and in an app's.
    PATH = "notices/sbom.spdx.json"

    # The path of Outfit's bill of materials for a ruby Outfit built, in a
    # runtime's top folder and in an app's, where a runtime on that ruby
    # keeps it.
    REFERRED = "notices/outfit/sbom.spdx.json"

    # The categories of LicensePolicy whose licenses ask for a
    # component's source, or for a way to replace it. A file-level
    # license, such as the CA bundle's, asks neither of a file that ships
    # unmodified in its source form, and every runtime holds that bundle.
    COPYLEFT = %i[source_offer shared_library].freeze

    # How the SPDX identifier of a component's published source ends, as
    # runtime/licenses.yml names each component of the kind +source+.
    SOURCE = "-source"

    # A component: its +name+, less what the bill says of its use, and its
    # +license+, an SPDX expression.
    class Component < Data.define(:name, :license)
      ##
      # :attr_reader: name
      # The component's name, such as <tt>libxcrypt</tt>.

      ##
      # :attr_reader: license
      # The component's license, an SPDX expression, such as
      # <tt>LGPL-2.1-or-later</tt>.

      # The component as a message names it, its license after it in
      # parentheses.
      def to_s
        "#{name} (#{license})"
      end
    end

    # The bill that +text+ holds, read from +place+, which a message names,
    # with +referred+, the text of the bill at REFERRED, where +place+ has
    # one. Raises Fledge::Error when a bill is not JSON, or when +text+
    # refers to an external document and +referred+ is nil.
    def initialize(text, place, referred: nil)
      bill = Sbom.document(text, "#{place}'s #{PATH}", "Fledge")
      @packages = bill.fetch(:packages)
      return unless bill.fetch(:refers)

      raise Error, "#{place} has no #{REFERRED}, the bill of materials of its ruby, which its #{PATH} refers to" unless referred

      @packages += Sbom.document(referred, "#{place}'s #{REFERRED}", "Outfit").fetch(:packages)
    end

    # What the SPDX document +text+ says: its +packages+, and whether it
    # +refers+ to an external document. Raises Fledge::Error, naming +file+
    # and the +writer+ who wrote it, when +text+ isn't a document that lists
    # packages.
    def self.document(text, file, writer)
      document = JSON.parse(text)
      raise TypeError unless document.is_a?(Hash) && document.fetch("packages").is_a?(Array)

      { packages: document.fetch("packages"), refers: !document.fetch("externalDocumentRefs", []).empty? }
    rescue JSON::ParserError, KeyError, TypeError
      raise Error, "#{file} is damaged: it is not the software bill of materials #{writer} wrote"
    end

    # The components under a copyleft license (COPYLEFT), each a
    # Component, in the bill's order.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   sbom.copyleft.join(" and ") # => "libfuse (LGPL-2.1-only) and libxcrypt (LGPL-2.1-or-later)"
    #--
    # SPDX-SnippetEnd
    #++
    def copyleft
      held = @packages.reject { |package| package.fetch("SPDXID").end_with?(SOURCE) }
      components = held.map { |package| Component.new(name: package.fetch("name").sub(/,.*/, ""), license: package.fetch("licenseConcluded")) }
      components.select { |component| COPYLEFT.include?(LicensePolicy.category(component.license)) }
    end
  end
end
