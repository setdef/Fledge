# frozen_string_literal: true

require "securerandom"

module Fledge
  class MobileExtensions
    # Makes a folder on Windows that no other user can use: a new folder
    # of a random name, given its access rules by the very call that
    # makes it, so there is no moment when it has any other rules, and
    # none when another user could put a file in it or open it. A folder
    # made in <tt>%ProgramData%</tt> would otherwise take that folder's
    # rules, which let any user add files to it.
    #
    # The rules are protected, so none of the parent's apply, and give
    # full control to the folder's owner, who made it, and to Windows
    # itself (SYSTEM), for the folder and all made in it. A volume that
    # keeps no rules, as FAT32 keeps none, takes a folder without saying
    # so, so the rules are read back, and a folder without them is
    # removed and refused.
    #
    # Use it from Fledge::MobileExtensions::SpacelessNames.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobileExtensions::LockedFolder.make("C:/ProgramData") # => "C:/ProgramData/fledge-9f86d081884c7d65"
    #--
    # SPDX-SnippetEnd
    #++
    module LockedFolder
      # The access rules of a locked folder, each in the Security
      # Descriptor Definition Language: allow (A), inherited by folders
      # and files (OICI), full control (FA), to the owner's rights (OW)
      # and to SYSTEM (SY).
      RULES = %w[A;OICI;FA;;;OW A;OICI;FA;;;SY].freeze

      # RULES as a protected list, which takes no rule of the parent's (P).
      SDDL = "D:P#{RULES.map { |rule| "(#{rule})" }.join}".freeze

      # Makes a locked folder in +root+, and returns its path. Raises
      # SystemCallError when it can't be made or locked, and never takes a
      # folder that was already there. +windows+ is what calls Windows.
      def self.make(root, windows: WindowsSecurity.new)
        path = File.join(root, "fledge-#{SecureRandom.hex(8)}")
        windows.create_folder(path, SDDL)
        rules = windows.rules(path)
        return path if locked?(rules)

        Dir.rmdir(path)
        raise Errno::EPERM, "a folder in #{root} can't be kept from other users, since its volume took no access rules for it (#{rules.inspect})"
      end

      # Whether +sddl+, what Windows gives back for a folder's access
      # list, is a protected list of exactly RULES. Windows may add flags
      # to the list, as it does +AI+.
      def self.locked?(sddl)
        sddl.match?(/\AD:P[ARI]*\(/) && sddl.scan(/\(([^)]*)\)/).flatten == RULES
      end
      private_class_method :locked?

      # The function +name+ of the library +library+, as Fiddle calls it.
      def self.bind(library, name, arguments, result)
        require "fiddle"
        Fiddle::Function.new(Fiddle.dlopen(library)[name], arguments, result)
      end

      # The two things Fledge asks Windows for that Ruby has no call for,
      # through Fiddle: to make a folder with access rules, and to read a
      # folder's rules back.
      class WindowsSecurity
        # CreateDirectoryW's error for a name that is taken
        # (<tt>ERROR_ALREADY_EXISTS</tt>).
        TAKEN = 183

        # <tt>DACL_SECURITY_INFORMATION</tt>, the part of a security
        # descriptor that says who may do what.
        ACCESS_LIST = 4

        # Creates the caller. +bind+ makes each function, as
        # LockedFolder.bind does, and +last_error+ reads the error of the
        # last call.
        def initialize(bind: LockedFolder.method(:bind), last_error: -> { Fiddle.method(:win32_last_error).call })
          require "fiddle"
          @bind = bind
          @last_error = last_error
        end

        # Makes the folder +path+, which must not exist, with the access
        # list +sddl+ describes, in one call.
        def create_folder(path, sddl)
          descriptor = pointer
          begin
            call("advapi32", "ConvertStringSecurityDescriptorToSecurityDescriptorW",
              [wide(sddl), 1, descriptor, nil], [Fiddle::TYPE_VOIDP, -Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP])
            # A SECURITY_ATTRIBUTES: its size, the descriptor, and no handle to inherit.
            attributes = [24, address(descriptor), 0].pack("L x4 J l x4")
            call("kernel32", "CreateDirectoryW", [wide(path), attributes], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP])
          ensure
            free(descriptor)
          end
        end

        # The access list of the folder +path+, in the Security Descriptor
        # Definition Language.
        def rules(path)
          descriptor = "\0".b * 4096
          call("advapi32", "GetFileSecurityW", [wide(path), ACCESS_LIST, descriptor, descriptor.bytesize, "\0".b * 4],
            [Fiddle::TYPE_VOIDP, -Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP, -Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP])
          text = pointer
          length = pointer
          call("advapi32", "ConvertSecurityDescriptorToStringSecurityDescriptorW", [descriptor, 1, ACCESS_LIST, text, length],
            [Fiddle::TYPE_VOIDP, -Fiddle::TYPE_INT, -Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP])
          read = text.ptr[0, address(length) * 2]
          free(text)
          read.force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8).delete("\0")
        end

        # Calls +name+, which answers zero when it fails.
        private def call(library, name, values, types)
          return unless @bind.call(library, name, types, Fiddle::TYPE_INT).call(*values).zero?

          code = @last_error.call
          raise Errno::EEXIST, "#{name}: the name is taken" if code == TAKEN

          raise Errno::EACCES, "#{name} failed with Windows error #{code}"
        end

        # Frees what Windows allocated, whose address +holder+ holds.
        private def free(holder)
          @bind.call("kernel32", "LocalFree", [Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP).call(address(holder))
        end

        # Eight bytes for Windows to write an address into.
        private def pointer
          Fiddle::Pointer.malloc(8, Fiddle::RUBY_FREE).tap { |made| made[0, 8] = [0].pack("J") }
        end

        # What +holder+ holds, as a number.
        private def address(holder)
          holder.ptr.to_i
        end

        # +text+ as Windows' wide characters, ended with a zero.
        private def wide(text)
          "#{text}\0".encode(Encoding::UTF_16LE).b
        end
      end
    end
  end
end
