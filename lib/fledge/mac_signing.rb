# frozen_string_literal: true

require "tmpdir"
require_relative "notary"
require_relative "property_list"

module Fledge
  # Signs a macOS app with its developer's identity, through codesign.
  #
  # Every app Fledge builds for macOS already runs: Apple Silicon runs
  # only signed code, so the launcher arrives signed, and a windowed
  # app's bundle is signed ad hoc. But Gatekeeper trusts only a
  # Developer ID signature that Apple has notarized, and notarization
  # takes only code signed with the hardened runtime and a secure
  # timestamp, every Mach-O file of it, not just the program.
  #
  # This class signs with an identity from the developer's keychain, as
  # <tt>codesign --sign</tt> names one: every Mach-O file of a console
  # app's folder, or of a bundle's <tt>Contents/Resources</tt> and then the
  # bundle, with the hardened runtime, a timestamp from Apple's server,
  # and the entitlements Ruby needs (ENTITLEMENTS); and a disk image
  # after that. The ad hoc identity, "-", signs the same way but for the
  # timestamp, which needs a certificate to stamp: Gatekeeper trusts it
  # no more than the ad hoc signature Fledge gives every bundle, but it
  # proves the rest on any Mac. When Apple's timestamp server does not
  # answer, codesign is run again after a wait, a few times, and any
  # other failure, such as an identity the keychain lacks, fails at once.
  # codesign then verifies each signature, and one that isn't valid fails too.
  # A bundle that codesign refuses for anything else, such as a link that leads
  # out of it, fails nothing, since macOS runs the app: the build warns of it.
  #
  # A signer given a Fledge::Notary (<tt>fledge build --notarize</tt>)
  # carries it to the build, which has Apple notarize what was signed.
  #
  # Use it through Fledge::Signing, which <tt>fledge build --sign</tt> calls.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   signing = Fledge::MacSigning.new("Developer ID Application: Example (ABCDE12345)")
  #   signing.sign_folder("dist/Hello-arm64-darwin")
  #   signing.sign_bundle("dist/Hello Window-arm64-darwin/Hello Window.app", identifier: "com.example.HelloWindow")
  #   signing.sign_image("dist/Hello Window-arm64-darwin.dmg")
  #--
  # SPDX-SnippetEnd
  #++
  class MacSigning
    # The entitlements every Mach-O file of an app that asks for none is
    # signed with, Briefcase's defaults: executable memory made without MAP_JIT, which YJIT makes,
    # and libraries the app did not sign.
    ENTITLEMENTS = File.join(File.dirname(__FILE__), "templates", "macos", "entitlements.plist")

    # Where codesign comes from.
    INSTALL = "It comes with macOS, in /usr/bin."

    # The file of a bundle's <tt>Contents</tt> where macOS looks for a
    # provisioning profile (Apple's TN3125, "Profile location").
    PROFILE = "embedded.provisionprofile"

    # The identity codesign signs with: a name or SHA-1 hash in the
    # keychain, or "-" for an ad hoc signature.
    attr_reader :identity

    # The Fledge::Notary that notarizes what this signs, or +nil+ when the
    # build does not notarize.
    attr_reader :notary

    # Creates the signer for +identity+, which runs codesign again after
    # each of +waits+, in seconds, while Apple's timestamp server does
    # not answer, and whose build +notary+ notarizes, when given one. The
    # code gets the entitlements of +grant+, a Fledge::Entitlements::Grant,
    # or else ENTITLEMENTS. It says on +log+ which gems' authors signed a
    # <tt>.gem</tt> file that it changed, and why Apple may refuse the app.
    def initialize(identity, waits: Codesign::WAITS, notary: nil, grant: nil, log: nil)
      @log = log
      @grant = grant
      @identity = identity
      @codesign = Codesign.new(waits:, teamless: !grant.nil?)
      @notary = notary
    end

    # codesign's options for every piece of code: replace any signature,
    # sign with the identity, the hardened runtime, a secure timestamp
    # from Apple's server (but for an ad hoc signature), and the
    # entitlements in the file at +entitlements+.
    def code_options(entitlements = ENTITLEMENTS)
      ["--force", "--sign", @identity, "--options", "runtime", *timestamp, "--entitlements", entitlements]
    end

    # Signs every Mach-O program and library under +folder+
    # (Fledge::Signing.code_files), a console app's folder or a bundle's
    # resources, leaving out object files, which a gem's build can leave
    # beside its extension and which no one runs or loads. Signs the same
    # files in the <tt>.gem</tt> file of each of the app's gems, since Apple's
    # notary service looks inside it, and +gem pristine+ installs from it.
    # A bundle among them, such as a gem's <tt>.app</tt>, is signed after the
    # code in it, which its signature seals.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MacSigning.new("-").sign_folder("dist/Hello-arm64-darwin")
    #--
    # SPDX-SnippetEnd
    #++
    def sign_folder(folder)
      warn_of(folder, sign_contents(folder))
    end

    # Signs the code in +folder+ and in its .gem files, and returns what could be
    # the programs of bundles in the folder.
    private def sign_contents(folder)
      Dir.mktmpdir("fledge-gems") do |work|
        gems = GemFiles.new(folder, work:)
        bundled = sign_code(folder)
        sign_code(work)
        say_unsigned(gems.write)
        bundled
      end
    end

    # Says what codesign refuses of the bundles in +app+ whose programs are
    # +programs+.
    private def warn_of(app, programs)
      Seals.new(@codesign, app).warnings(programs).each { |warning| @log&.puts "fledge build: warning: #{warning}" }
    end

    # Signs the code in +folder+, and returns what of it could be the programs of
    # bundles.
    private def sign_code(folder)
      files = Signing.code_files(folder, :macho).reject { |path| MacSigning.object_file?(path) }
      files, bundled = InsideOut.sort(files)
      programs, code = files.partition { |path| program?(path, folder) }
      sign(code, @grant&.code)
      sign(programs, @grant&.program)
      bundled.each { |path| sign([path], @grant&.code) }
    end

    # Says which of the app's gems, +names+, lost what their authors signed
    # them with.
    private def say_unsigned(names)
      return if names.empty?

      @log&.puts "Leaving the signatures that authors made with gem cert out of the app's .gem files of #{names.join(', ')}: " \
        "signing the code in a .gem file changes the file, so its author's signature no longer fits it"
    end

    # Whether the Mach-O file at +path+ is an object file (MH_OBJECT, 1,
    # the file type a thin Mach-O header holds at byte 12, in
    # <mach-o/loader.h>), which codesign cannot sign.
    def self.object_file?(path)
      header = File.binread(path, 16).to_s
      header.bytesize == 16 && header.unpack1("N") != 0xCAFEBABE && header.byteslice(12, 4).to_s.unpack1("V") == 1
    end

    # Signs the bundle at +path+ in place of the ad hoc signature Fledge
    # gives every bundle: its resources' Mach-O files and its +helpers+
    # (the console programs in <tt>Contents/MacOS</tt> beside its own
    # program) first, inside out as Apple asks of nested code,
    # then the bundle itself, as +identifier+, which seals them.
    #
    # A provisioning profile of the Fledge::Entitlements::Grant goes in the
    # bundle first, so that the signature seals it.
    def sign_bundle(path, identifier:, helpers: [])
      profile = @grant&.profile
      File.binwrite(File.join(path, "Contents", PROFILE), profile) if profile
      bundled = sign_contents(File.join(path, "Contents", "Resources"))
      sign(helpers, @grant&.code)
      sign([path], @grant&.program, "--identifier", identifier)
      warn_of(path, [*bundled, path])
    end

    # Signs the disk image at +path+, after the bundle in it, as
    # notarization asks of an image it staples a ticket to.
    def sign_image(path)
      @codesign.run("--force", "--sign", @identity, *timestamp, path)
    end

    # Whether the file at +path+ is a program of the console app in
    # +folder+, which gets the project's entitlements.
    private def program?(path, folder)
      File.dirname(path) == folder && @grant&.programs.to_a.include?(File.basename(path))
    end

    # Signs +files+ with +entitlements+, or with ENTITLEMENTS for +nil+, and
    # codesign's further +options+.
    private def sign(files, entitlements, *options)
      with_list(entitlements) do |list|
        files.each_slice(100) { |slice| @codesign.sign([*code_options(list), *options], slice) }
      end
    end

    # Yields the path of a property list of +entitlements+, which only this
    # account can read while it is there, since a team's identifier may be in it.
    private def with_list(entitlements)
      return yield(ENTITLEMENTS) if entitlements.nil?

      Dir.mktmpdir("fledge-entitlements") do |folder|
        path = File.join(folder, "entitlements.plist")
        File.binwrite(path, PropertyList.dump(entitlements))
        yield path
      end
    end

    # codesign's request for a secure timestamp from Apple's server, but
    # for an ad hoc signature, which has no certificate to stamp.
    private def timestamp
      (@identity == "-") ? %w[] : %w[--timestamp]
    end
  end
end

require_relative "mac_signing/certificate"
require_relative "mac_signing/codesign"
require_relative "mac_signing/gem_files"
require_relative "mac_signing/inside_out"
require_relative "mac_signing/seals"
require_relative "mac_signing/universal_file"
