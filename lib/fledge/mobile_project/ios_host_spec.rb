# frozen_string_literal: true

module Fledge
  class MobileProject
    # Whether a <tt>project.yml</tt> that includes Fledge's part of an
    # iOS project, IOS::SPEC, keeps every list and mapping of Fledge's
    # once XcodeGen merges the two.
    #
    # XcodeGen merges an including spec over the spec it includes as data
    # (<tt>Sources/ProjectSpec/SpecFile.swift</tt>, lines 189 to 205 at
    # 2.49.0, the version Fledge pins): it merges two mappings key by key
    # and adds a list's items after the included list's, but it takes any
    # other value of the including spec's, and the value of a key that
    # ends in <tt>:REPLACE</tt>, in place of the included one, and says
    # nothing. So with a host's <tt>OTHER_LDFLAGS: -ObjC</tt>, Xcode links
    # the app without Fledge's linker flags, the 64 MB stack Ruby's main
    # thread needs among them.
    #
    # This class compares the two specs as YAML and names each list or
    # mapping of Fledge's that the including spec gives as another kind
    # of value or with <tt>:REPLACE</tt>. It says nothing of a spec that
    # doesn't include IOS::SPEC, such as a host's copy of a template from
    # before IOS::SPEC, which XcodeGen merges with nothing.
    #
    # Use it from MobileProject::IOS, once the marks are filled.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   host = { "include" => ["fledge-spec.yml"], "targets" => { "Hello" => { "settings" => { "base" => { "OTHER_LDFLAGS" => "-ObjC" } } } } }
    #   fledge = { "targets" => { "Hello" => { "settings" => { "base" => { "OTHER_LDFLAGS" => ["$(inherited)"] } } } } }
    #   Fledge::MobileProject::IOSHostSpec.new(host, fledge:).replaced
    #   # => ["targets.Hello.settings.base.OTHER_LDFLAGS"]
    #--
    # SPDX-SnippetEnd
    #++
    class IOSHostSpec
      # What ends a key whose value XcodeGen takes in place of the
      # included one's, whatever both are.
      REPLACE = ":REPLACE"

      # [spec] The including spec, as YAML reads it.
      # [fledge] IOS::SPEC, as YAML reads it.
      def initialize(spec, fledge:)
        @spec = spec
        @fledge = fledge
      end

      # Whether the spec includes IOS::SPEC, in any of the forms XcodeGen
      # reads +include+ in: a path or a mapping with a +path+, or a list
      # of them (<tt>SpecFile.swift</tt>, <tt>Include.parse</tt>).
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileProject::IOSHostSpec.new({ "include" => [{ "path" => "fledge-spec.yml" }] }, fledge: {}).includes? # => true
      #--
      # SPDX-SnippetEnd
      #++
      def includes?
        spec = @spec
        included = spec.is_a?(Hash) ? spec["include"] : nil
        (included.is_a?(Array) ? included : [included]).any? do |entry|
          path = entry.is_a?(Hash) ? entry["path"] : entry
          path.is_a?(String) && Pathname.new(path).cleanpath.to_s == IOS::SPEC
        end
      end

      # The path of each list or mapping of IOS::SPEC's that XcodeGen would
      # leave out once it merges the spec over it, its keys joined with
      # dots; none when the spec doesn't include IOS::SPEC.
      def replaced
        includes? ? replaced_in(@spec, @fledge, []) : []
      end

      # The paths under +path+ at which +spec+, a mapping, replaces a list
      # or mapping of +fledge+'s, the mapping at the same path in IOS::SPEC.
      private def replaced_in(spec, fledge, path)
        return [] unless spec.is_a?(Hash) && fledge.is_a?(Hash)

        spec.flat_map do |key, value|
          name = key.to_s.delete_suffix(REPLACE)
          theirs = fledge[name]
          at = [*path, name]
          next [] unless theirs.is_a?(Hash) || theirs.is_a?(Array)
          next [at.join(".")] if key.to_s.end_with?(REPLACE)
          next replaced_in(value, theirs, at) if value.is_a?(Hash) && theirs.is_a?(Hash)

          (value.is_a?(Array) && theirs.is_a?(Array)) ? [] : [at.join(".")]
        end
      end
    end
  end
end
