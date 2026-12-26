# frozen_string_literal: true

require "open3"
require_relative "error"
require_relative "nsis"
require_relative "sign_command/cmd"
require_relative "sign_command/sh"
require_relative "windows_signing"

module Fledge
  # Signs a Windows app with its developer's own signing command.
  #
  # A certificate in Windows' store signs with <tt>fledge build --sign
  # THUMBPRINT</tt> (Fledge::WindowsSigning). One kept in a cloud or a
  # hardware service signs with that service's own tool: Microsoft's
  # Artifact Signing (formerly Trusted Signing) through signtool and its
  # <tt>/dlib</tt> plug-in, DigiCert KeyLocker, SSL.com eSigner, or a key
  # in a cloud KMS through jsign or osslsigncode. Fledge knows none of
  # them; it runs the command the developer gives it, as Tauri's
  # +signCommand+ and electron-builder's +sign+ hook do.
  #
  # This class runs that command once for each PE file Fledge signs, the
  # programs, Ruby's libraries, and its extensions, in the order of
  # their paths, with the file's path in place of each <tt>%1</tt>, or
  # after the command when it has none. The command is written for the
  # shell of the computer that signs, and a path reaches it as it is:
  # Windows' <tt>cmd.exe</tt> gets it in double quotes, and a file whose
  # name cmd.exe would change fails the build before any file is signed;
  # <tt>sh</tt>, on macOS and Linux, gets it as a positional parameter,
  # which holds any name. A <tt>%1</tt> inside a longer quoted string is
  # refused on both, since the path's quoting would end the developer's.
  # Exit status 0 means signed; anything else fails the build, naming the
  # file and saying what the command printed, but never the command
  # itself, which may hold a secret.
  #
  # It also gives makensis the command for the uninstaller and the setup
  # program, which NSIS's <tt>!uninstfinalize</tt> and <tt>!finalize</tt>
  # run through cmd.exe on each as makensis writes it.
  #
  # Use it through Fledge::Signing, which <tt>fledge build --sign-command</tt>
  # calls.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   signing = Fledge::SignCommand.new("jsign --storetype AZUREKEYVAULT --keystore example --alias code %1")
  #   signing.sign_folder("dist/Hello-x64-mingw-ucrt")
  #--
  # SPDX-SnippetEnd
  #++
  class SignCommand
    # Creates the signer that runs +command+ with the shell of a Windows
    # computer, when +windows+, or else with sh. Raises Fledge::Error when
    # +command+ is blank, or has a %1 inside a longer quoted string.
    def initialize(command, windows: Gem.win_platform?)
      raise Error, "--sign-command needs a command to run, such as: signtool sign /fd sha256 ... %1" if command.strip.empty?

      @command = command.strip
      @shell = windows ? Cmd.new : Sh.new
      return unless buried_placeholder?

      raise Error, "--sign-command has %1 inside a longer quoted string, where the quotes around a file's path would end yours; " \
        "write %1 as a word of its own, or quoted by itself"
    end

    # The command as the shell gets it for the file at +path+, which sh takes
    # as a parameter in its place.
    def script(path) # :nodoc:
      expand(@shell.quoted(path))
    end

    # The arguments that sign the file at +path+. Raises Fledge::Error
    # when the shell would not pass the path as it is.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::SignCommand.new("sign.sh", windows: false).argv("/app/Hello.exe")
    #   # => ["/bin/sh", "-c", "sign.sh \"$1\"", "sh", "/app/Hello.exe"]
    #--
    # SPDX-SnippetEnd
    #++
    def argv(path)
      refuse_unfit(path)
      full = Nsis.host_path(path)
      @shell.argv(script(full), full)
    end

    # Signs every PE file under +folder+ (WindowsSigning.files), one at a
    # time.
    def sign_folder(folder)
      files = WindowsSigning.files(folder)
      files.each { |path| refuse_unfit(path) }
      files.each { |path| sign(path) }
    end

    # Runs the command on the file at +path+. Raises Fledge::Error, naming
    # the file, when it does not exit 0.
    def sign(path)
      output, status = Open3.capture2e(*argv(path))
      return if status.success?

      said = said(output, script(Nsis.host_path(path)))
      raise Error, "the signing command failed on #{path} (#{status})#{":\n#{said}" unless said.empty?}"
    rescue SystemCallError => e
      # The error's message ends with what it ran, the command itself.
      raise Error, "the signing command could not run on #{path} (#{e.message.split(' - ').first})"
    end

    # +output+, what a command that failed printed, without the lines
    # that quote +script+, the command as the shell got it: sh prints a
    # line it can't read, which may hold a secret.
    def said(output, script) # :nodoc:
      parts = script.lines(chomp: true).map(&:strip).reject(&:empty?)
      output.dup.force_encoding(Encoding::UTF_8).scrub.lines.reject { |line| parts.any? { |part| line.include?(part) } }.join.strip
    end

    # What signs a setup program and its uninstaller, with its files in the
    # folder +work+.
    def finalizer(work) # :nodoc:
      @shell.is_a?(Sh) ? Nsis::Finalizer::Sh.new(self, work, shell: Sh::SHELL) : Nsis::Finalizer.new(self)
    end

    # The command makensis runs to sign the uninstaller and the installer
    # it writes, with "%1", which makensis fills in, for the file.
    def command_line
      expand('"%1"')
    end

    # The command with +quoted+ in place of each %1, or after it.
    private def expand(quoted)
      placeholder = @shell.placeholder
      @command.match?(placeholder) ? @command.gsub(placeholder) { quoted } : "#{@command} #{quoted}"
    end

    # Whether a %1 sits inside a quoted string that holds more than it.
    private def buried_placeholder?
      whole = /\A(?:#{@shell.placeholder.source})\z/
      @command.scan(@shell.spans).map(&:to_s).any? { |span| span.include?("%1") && !span.match?(whole) }
    end

    private def refuse_unfit(path)
      why = @shell.unfit(path) or return

      raise Error, "the signing command can't be given #{path}: #{why}. Rename it, or what it is in."
    end
  end
end
