# frozen_string_literal: true

require_relative "../license_audit/opt_in_terms"

class LicensingPage
  # The section on the libraries under the LGPL: which runtime contains
  # each, and what the license asks of whoever gives an app to others. A
  # library of Outfit's ruby comes under one of the section's texts
  # (LgplSection.text_for), and a text is in the section while a runtime
  # holds a library it is for.
  class LgplSection
    # A shared library's file, by its name, or a framework's binary in an
    # iOS app.
    SHARED = %r{\.(?:so|dylib|dll)(?:\.\d+)*\z|\.framework/[^/]+\z}

    # Which of the section's texts says what +license+ asks for the library
    # of Outfit's ruby that is the component +id+ of its SBOM, in +files+:
    # :glibc_start, :lgpl_2_1, or :lgpl_3_0, or nil when the section has
    # none, as for code compiled into a program, but glibc's start code.
    def self.text_for(id, license, files)
      text = LicenseAudit::OptInTerms::TEXTS[LicenseAudit::OptInTerms.chosen(license)]
      return ((text == :lgpl_2_1) ? :glibc_start : nil) if id.start_with?("glibc-start")

      text if files.all? { |file| file.match?(SHARED) }
    end

    # The section, with +rows+, the lines of its table, and +libraries+,
    # the LicensingPage::Library values of every runtime. +phones+ is
    # whether a phone's runtime holds one of them.
    def initialize(rows, libraries, phones:)
      @rows = rows
      @libraries = libraries
      @phones = phones
    end

    def text
      [introduction, shared_lgpl_2_1, glibc_start, libfuse, shared_lgpl_3_0, phone_apps].compact.join("\n")
    end

    private def introduction
      <<~LGPL
        ## Libraries under the LGPL

        Some runtimes contain code under the GNU Lesser General Public License. A platform has a default runtime and an opt-in runtime ([accept-additional-license-obligations](fledge-kdl.md#accept-additional-license-obligations)), and a project builds on one of them. For each platform and each of its runtimes, this table says which libraries the runtime contains, where the app holds each, and the folder of the app that holds its source:

        | Platform | Runtime | Library | License | Where the app holds it | Source in the app |
        |---|---|---|---|---|---|
        #{@rows.join("\n")}

        The LGPL asks nothing of your app's own source or object files used either way. It does ask the following of whoever gives the app to others. Fledge does the parts marked as Fledge's; the rest are yours.
      LGPL
    end

    # The names of the libraries that +text+ is for, their licenses, and
    # how many there are; or nil when there are none.
    private def held(text)
      found = @libraries.select { |library| library.text == text }.uniq(&:name)
      return if found.empty?

      [Fledge::Config::Node.sentence(found.map(&:name)), found.map(&:license).uniq.join("; "), found.size]
    end

    private def subject(names, count) = (count == 1) ? "#{names} is a shared library of its own" : "#{names} are shared libraries of their own"

    private def shared_lgpl_2_1
      names, licenses, count = held(:lgpl_2_1)
      return unless names

      <<~LGPL
        ### #{names} (#{licenses})

        #{subject(names, count)}, in the files the table gives, which the app loads when it starts.

        - A prominent notice that the library is used in the app and that it and its use are covered by the LGPL, and a copy of the license (LGPL-2.1, section 6). Outfit's `notices/outfit/NOTICES.txt`, which the app contains, does this.
        - If your app displays copyright notices while it runs, include the library's among them, with a reference to the license (section 6).
        - Use a suitable shared library mechanism, so that a modified, interface-compatible version the user installs works (section 6(b)). Fledge's layout does this: leave the files the table gives as separate files.
        - Make the library's source available, in one of the ways section 6 lists: accompany the app with it (6(a)), offer access to it from the same place you offer the app (6(d)), or include a written offer, valid for at least three years, to give it (6(c)). Fledge puts the exact source, and how its copy was built, into every app whose runtime contains the library, in the folder the table above gives for the runtime, so an app that keeps its `notices/` folder is accompanied by the source wherever it goes, as section 6(a) describes, whatever becomes of any server. The library is in Outfit's ruby, so its source is in the folder where the runtime keeps Outfit's notices, which the table gives, and Outfit's release publishes it as well. Because the license is "or later", you may instead take LGPL-3.0's terms, which convey source by GNU GPL version 3, section 6; its section 6(d) allows the source to be "on a different server (operated by you or a third party)" with "clear directions next to the object code", while you "remain obligated to ensure that it is available for as long as needed".
        - Your app's terms must permit modification of the work for the customer's own use and reverse engineering for debugging such modifications (section 6, first paragraph). This falls on your license agreement, if your app has one.
      LGPL
    end

    private def glibc_start
      return unless held(:glibc_start)

      <<~LGPL
        ### glibc's start code (LGPL-2.1-or-later), in an ARM64 Linux app on the opt-in runtime

        Every Linux program contains a few instructions of the glibc it was linked against, which run before the program does. The programs of the opt-in runtime for ARM64, your app's launcher and `bin/ruby`, contain glibc 2.28's, so that the app runs on glibc 2.28. That code has no exception for linking on ARM64. The default runtime contains glibc 2.39's, whose exception lets anyone link it into a program and distribute the program without conditions from it, so this section doesn't concern an app on the default runtime, or on x86-64.

        - A prominent notice, and a copy of the license (LGPL-2.1, section 6). Outfit's `notices/outfit/NOTICES.txt`, which the app contains, does this for its ruby, whose `bin/ruby` Fledge replaces with one linked against glibc 2.28 too.
        - If your app displays copyright notices while it runs, include glibc's among them, with a reference to the license (section 6).
        - The library's source, and the program linked with it as source or object code, so that whoever receives the app can link the program again with a modified library (section 6(a)). The app contains the source of AlmaLinux 8's glibc 2.28, in the folder the table above gives. It contains the source of the launcher and `bin/ruby` too, in `notices/sources/fledge-programs/` (Fledge's, under the MIT License, and Ruby's `main.c`), with `BUILD.txt`, which says how to link them again with another glibc.
        - Your app's terms must permit modification of the work for the customer's own use and reverse engineering for debugging such modifications (section 6, first paragraph), as for libxcrypt.
      LGPL
    end

    private def libfuse
      <<~LGPL
        ### libfuse (LGPL-2.1-only), in an opt-in Linux app's AppImage

        libfuse is linked into AppImage's runtime (MIT), a program of its own that is not your app and not Fledge's launcher; the app inside the AppImage is started by it, and links nothing of libfuse. The LGPL's terms for a work linked with the library apply to that runtime, and Fledge meets the ones that ask for source:

        - A prominent notice that the library is used and is covered by the LGPL, and a copy of the license (LGPL-2.1, section 6). Fledge's `notices/NOTICES.txt`, which the AppImage holds, does this, and so does the runtime's own `--appimage-help`.
        - The complete machine-readable source of the library, and of the runtime it is linked into, so that whoever receives the AppImage can modify libfuse and relink the runtime with it (section 6(a)). Fledge puts both into every app built on a Linux opt-in runtime, and so into its AppImage, in `notices/sources/appimage-runtime/` (AppImage's runtime at the commit Fledge built it from, with its build scripts and its patch to libfuse, and how Fledge built it) and `notices/sources/libfuse/` (libfuse's release), which is section 6(a)'s way, and publishes the same folders in `fledge-runtime-VERSION-PLATFORM-optin-lgpl-sources.tar.gz` beside each Linux platform's opt-in runtime.
        - Terms that permit modification of the runtime for the customer's own use and reverse engineering for debugging such modifications (section 6, first paragraph) concern the runtime, which is MIT and permits both; your app's own terms need say nothing of it.
      LGPL
    end

    private def shared_lgpl_3_0
      names, licenses, count = held(:lgpl_3_0)
      return unless names

      <<~LGPL
        ### #{names} (#{licenses})

        #{subject(names, count)}, in the files the table gives, which the app loads when it starts. Where the license offers the GPL as well, you may take that instead; this section is about the LGPL, version 3, and its section numbers are that license's.

        - Give your app to others under terms that, taken together, don't restrict modifying the portions of the library in it, or reverse engineering to debug such modifications (section 4). This falls on your license agreement, if your app has one. LGPL-2.1 asks that the terms permit modification of the work for the customer's own use; LGPL-3.0 speaks of the library's portions.
        - Give a prominent notice with each copy of the app that the library is used in it and that the library and its use are covered by this license (section 4(a)). Outfit's `notices/outfit/NOTICES.txt`, which the app contains, says so.
        - Accompany the app with a copy of the GNU GPL and of the LGPL (section 4(b)), where the LGPL-2.1 asks for a copy of itself. Outfit's `notices/outfit/NOTICES.txt` holds both, and so does the folder of source.
        - If your app displays copyright notices while it runs, include the library's among them, with a reference directing the user to the copies of the GNU GPL and the LGPL (section 4(c)).
        - Do one of the two things section 4(d) lists: use a suitable shared library mechanism, one that uses at run time a copy of the library already present on the user's computer system and works with a modified, interface-compatible version (4(d)(1)); or convey the source and your application's code in a form that lets the user relink them (4(d)(0)). The app loads the library from the file the table gives, so leave it a separate file. `BUILD.txt`, in the folder of source, says how to build a modified copy and where to put it.
        - Make the library's source available in one of the ways the GPL, version 3, lists in its section 6, which the LGPL-3.0 incorporates, such as offering it from the same place you offer the app (6(d)). Fledge puts the source, and how its copy was built, into every app whose runtime contains the library, in the folder the table gives, and Outfit's release publishes it too.
        - If you give the app to others as part of a consumer device, read section 4(e) and the GPL's section 6 on Installation Information.
      LGPL
    end

    # What replacing a library takes in an app that a phone runs only
    # signed, and what Outfit's ruling leaves to the developer.
    private def phone_apps
      return unless @phones

      <<~LGPL
        ### A library in an app for iOS or Android

        A phone installs an app only when the whole app is signed, so a person who puts a modified library in your app has to sign the app again. A person who has the project that `fledge ios project` or `fledge android project` wrote can replace the library there instead, and build and sign the app from it.

        For iOS, [Outfit's licensing rulings](https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md), under "Apple's agreements", say that "each route's compliance is the developer's to work out". So before you give anyone an iOS app built on the opt-in runtime, read the library's license beside Apple's terms for the route you use, such as the App Store.
      LGPL
    end
  end
end
