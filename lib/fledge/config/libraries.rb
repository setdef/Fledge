# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Config
    # The libraries a build copies from the developer's computer into a
    # macOS app: the +libraries+ node in braces of
    # <tt>accept-additional-license-obligations</tt>
    # (Config::AdditionalLicenseObligations), each by the file name that
    # compiled files give it. The developer answers for their licenses.
    #
    # A library's file name says which system it is for, and only macOS's
    # are taken. A Windows DLL or a Linux shared library is refused, with
    # the ways that ship a gem on that system. The older
    # <tt>macos { carried-libraries }</tt> is refused with the line to
    # write instead.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   accept-additional-license-obligations {
    #   #       libraries "libSDL3.0.dylib"
    #   #   }
    #   Fledge::Config.load("path/to/project").shipped_libraries("darwin") # => ["libSDL3.0.dylib"]
    #--
    # SPDX-SnippetEnd
    #++
    module Libraries
      # The choice's node name.
      NODE = "libraries"

      # How the choice is written.
      EXAMPLE = 'libraries "libSDL3.0.dylib"'

      # A macOS library's name, as compiled files give it.
      MACOS = /\A[A-Za-z0-9_+-][A-Za-z0-9._+-]*\.dylib\z/

      # A Windows DLL's name.
      WINDOWS = /\.dll\z/i

      # A Linux shared library's name.
      LINUX = /\.so(?:\.|\z)/

      # The node macOS's libraries were listed in.
      REPLACED = "carried-libraries"

      # The file names +children+, the braces of the obligations node,
      # list, each once, or +nil+ when it has none.
      def self.from(children) # :nodoc:
        children.every(NODE).each do |node|
          node.strings(EXAMPLE).each { |name| check(name, node) }
        end
        children.strings(NODE, EXAMPLE)&.uniq
      end

      # Refuses <tt>macos { carried-libraries }</tt> with the line to write
      # instead.
      def self.refuse_replaced(nodes) # :nodoc:
        nodes.every("macos").each do |macos|
          macos.children.every(REPLACED).each do |node|
            names = node.values.select { |value| value.is_a?(String) }.map(&:inspect).join(" ")
            node.refuse("was replaced by #{AdditionalLicenseObligations::NODE}, which holds every choice that adds to what you owe. " \
              "Write #{AdditionalLicenseObligations.block("libraries #{names}".strip)} at the top level of the file, and delete this line")
          end
        end
      end

      private_class_method def self.check(name, node) # :nodoc:
        return if name.match?(MACOS)

        node.refuse(refusal(name))
      end

      private_class_method def self.refusal(name) # :nodoc:
        if name.match?(WINDOWS)
          "has #{name.inspect}, a Windows DLL, and libraries takes macOS's alone. To ship a gem that needs it on Windows, build the gem so that its " \
            "folder holds the DLL or links it statically; for Microsoft's Visual C++ DLLs, write visual-c-runtime in " \
            "#{AdditionalLicenseObligations::NODE} to copy them from this computer, or windows { visual-c-runtime central } to have the setup program download them"
        elsif name.match?(LINUX)
          "has #{name.inspect}, a Linux shared library, and libraries takes macOS's alone. To ship a gem that needs it on Linux, build the gem so " \
            "that its folder holds the library or links it statically, or, when every computer the app goes to has it from its Linux distribution, " \
            "write linux { system-libraries #{name.inspect} }"
        else
          "has #{name.inspect}, which is not a macOS library's name as compiled files give it, with no folder; write them as #{EXAMPLE}"
        end
      end
    end
  end
end
