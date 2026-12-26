# frozen_string_literal: true

require "stringio"
require_relative "error"

module Fledge
  module PropertyList # :nodoc:
    class Unreadable < Error; end # :nodoc:

    LIMIT = 1024 * 1024

    COMMENT = /<!--.*?-->/m

    def self.read(bytes)
      text = bytes.dup.force_encoding(Encoding::UTF_8)
      raise Unreadable, "it is larger than #{LIMIT} bytes" if text.bytesize > LIMIT
      raise Unreadable, "it isn't UTF-8 text" unless text.valid_encoding?

      list = parse(text)
      raise Unreadable, "it has no dictionary at its top" unless list.is_a?(Hash) && list.keys.all?(String)
      raise Unreadable, "it has a key with no value, or the same key twice" unless keys(list) == text.gsub(COMMENT, "").scan("<key>").size

      list
    end

    def self.dump(list)
      require "plist"
      Plist::Emit.dump(list)
    end

    # The gem passes over a key that it finds no value for, and an app would
    # go without an entitlement in silence.
    private_class_method def self.keys(value)
      case value
      when Hash then value.size + value.values.sum { |each| keys(each) }
      when Array then value.sum { |each| keys(each) }
      else 0
      end
    end

    # The gem would hand data to Marshal.load unless told not to. It checks
    # little of what it reads, so a malformed file ends in whichever error
    # of Ruby's it leads to.
    private_class_method def self.parse(text)
      require "plist"
      Plist.parse_xml(StringIO.new(text), marshal: false)
    rescue StandardError, SystemStackError
      raise Unreadable, "it isn't a property list in XML"
    end
  end
end
