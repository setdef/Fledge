# frozen_string_literal: true

require_relative "error"

module Fledge
  # The <tt>_CodeSignature/CodeResources</tt> of a Mac app's bundle, the
  # property list in which its signature lists every sealed file and link.
  module CodeResources # :nodoc:
    # The entries of +files2+, the list macOS checks, which alone holds
    # links, and what stands before and after them.
    FILES2 = %r{\A(?<head>.*?^\t<key>files2</key>\n\t<dict>\n)(?<entries>.*?)(?<tail>^\t</dict>\n.*)\z}m

    # The key line that begins each entry.
    KEY = %r{\A\t\t<key>(?<key>[^\n]*)</key>\n}

    # What an XML property list escapes in a key or a string.
    ESCAPES = { "&" => "&amp;", "<" => "&lt;", ">" => "&gt;" }.freeze

    # The links Apple's rules leave out of the list, as rcodesign and
    # codesign do, or refuse to sign.
    OMITTED = %r{(\A|/)\.DS_Store\z|\AResources/.*\.lproj/locversion\.plist\z}

    # +plist+, a CodeResources that lists no links, with an entry for each
    # of +links+, a Hash of where each leads by its path in the bundle's
    # <tt>Contents</tt>, in the order of the paths.
    def self.with_links(plist, links)
      list = FILES2.match(plist.b) or raise Error, "the CodeResources rcodesign wrote has no list of files to add the app's links to"
      added = links.filter_map { |path, target| entry(path.b, target.b) unless path.b.match?(OMITTED) }
      entries = list[:entries].to_s.split(/^(?=\t\t<key>)/) + added
      "#{list[:head]}#{entries.sort_by { |each| unescape(each[KEY, :key].to_s) }.join}#{list[:tail]}"
    end

    private_class_method def self.entry(path, target)
      "\t\t<key>#{escape(path)}</key>\n\t\t<dict>\n\t\t\t<key>symlink</key>\n\t\t\t<string>#{escape(target)}</string>\n\t\t</dict>\n"
    end

    private_class_method def self.escape(text)
      text.gsub(/[&<>]/, ESCAPES)
    end

    private_class_method def self.unescape(text)
      text.gsub(/&(amp|lt|gt);/, ESCAPES.invert)
    end
  end
end
