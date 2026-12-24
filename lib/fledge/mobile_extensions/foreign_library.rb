# frozen_string_literal: true

require "fileutils"
require "shellwords"

module Fledge
  class MobileExtensions
    # A static library that an iOS extension built as a file links from
    # outside its gem, as sdl_demo's links libSDL3.a, made a dynamic
    # library for one slice, which the app and each extension that links
    # the library link instead, so that the app contains one copy of its code
    # and its state: an app's host may call the library too, as
    # sdl_phone's main.m calls SDL3. Its gem's name is that of the first
    # gem whose build linked it, its file the static library's name, its
    # path the dynamic library, and it has no link in the app's Ruby, since
    # no gem looks for it by a path.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   library = Fledge::MobileExtensions::ForeignLibrary.build(target, "/sdl/lib/libSDL3.a", ["-Wl,-framework,UIKit"],
    #     gem: "sdl_demo", into: work, run: runner, env: {})
    #   library.file # => "libSDL3.a"
    #--
    # SPDX-SnippetEnd
    #++
    class ForeignLibrary < Data.define(:gem, :file, :path, :links)
      ##
      # :attr_reader: gem
      # The name of the first gem whose extension linked it.

      ##
      # :attr_reader: file
      # The static library's file name, such as <tt>"libSDL3.a"</tt>.

      ##
      # :attr_reader: path
      # The dynamic library made of it.

      ##
      # :attr_reader: links
      # No paths: no gem looks for it in the app's Ruby.

      # What begins its framework's name: <tt>fledgelib.NAME</tt>, for
      # the static library <tt>libNAME.a</tt>.
      PREFIX = "fledgelib"

      # The characters a framework's name may not hold, since it ends its
      # CFBundleIdentifier, which takes only letters, digits, hyphens, and
      # periods (CFBundleIdentifier, developer.apple.com).
      UNSAFE = /[^A-Za-z0-9.-]/

      # The name of the framework of the static library +file+, which is
      # also the dynamic library's file name and in its install name, which
      # the app and the extensions record: each character UNSAFE is a
      # hyphen.
      def self.name_for(file)
        "#{PREFIX}.#{File.basename(file, '.a').delete_prefix('lib')}".gsub(UNSAFE, "-")
      end

      # Links, with the compiler of the iOS slice +target+, the dynamic
      # library of the static library +archive+, which the extension of
      # +gem+ links with +flags+ besides it, into the folder +into+, and
      # returns its ForeignLibrary. Every member of the archive goes in
      # (<tt>-force_load</tt>), as the app's link would take whatever the
      # app or any extension calls; its install name is its framework's
      # binary, with room in the header for the app's build to set it
      # again, as it does every framework's; and it links +flags+' frameworks and libraries, which
      # the extension names for the archive's sake, with the C++ runtime
      # where +cxx+ says the extension's link takes it. +run+ runs the
      # compiler with the environment +env+.
      def self.build(target, archive, flags, gem:, into:, run:, env:, cxx: false)
        name = name_for(archive)
        path = File.join(into, target.name, name)
        FileUtils.mkdir_p(File.dirname(path))
        others = flags.reject { |flag| flag.end_with?(".a") }
        run.call(env, *target.environment.fetch("FLEDGE_CC").shellsplit, "-dynamiclib", "-o", path,
          "-Wl,-force_load,#{archive}", "-install_name", "@rpath/#{name}.framework/#{name}", "-Wl,-headerpad_max_install_names",
          *others, *(cxx ? ["-lc++"] : []), what: "linking #{File.basename(archive)} as a dynamic library for #{target.name}")
        new(gem:, file: File.basename(archive), path:, links: [])
      end
    end
  end
end
