# frozen_string_literal: true

class LicensingPage
  # The section on the libraries under the LGPL: which runtime contains
  # each, and what the license asks of whoever gives an app to others.
  class LgplSection
    # The section, with +rows+, the lines of its table.
    def initialize(rows)
      @rows = rows
    end

    def text
      <<~LGPL
        ## Libraries under the LGPL

        Three parts of a Linux app's runtime are under the GNU Lesser General Public License: libxcrypt, as `lib/libcrypt.so.2` in a Linux app whose runtime contains it, its own shared library, which the app loads when it starts, and which CI proves can be replaced with another build each time it builds that runtime (`ci.yml`'s step Replace libcrypt); glibc's start code, in the programs of an ARM64 app on the opt-in runtime; and libfuse, linked into AppImage's runtime, the program at the front of an opt-in Linux app's AppImage, which mounts the app's files and starts the app, never into the app itself. A platform has a default runtime and an opt-in runtime ([accept-additional-license-obligations](fledge-kdl.md#accept-additional-license-obligations)), and a project builds on one of them. For each platform and each of its runtimes, this table says which libraries the runtime contains, where the app holds each, and the folder of the app that holds its source:

        | Platform | Runtime | Library | License | Where the app holds it | Source in the app |
        |---|---|---|---|---|---|
        #{@rows.join("\n")}

        The LGPL asks nothing of your app's own source or object files used either way. It does ask the following of whoever gives the app to others. Fledge does the parts marked as Fledge's; the rest are yours.

        ### libxcrypt (LGPL-2.1-or-later)

        - A prominent notice that the library is used in the app and that it and its use are covered by the LGPL, and a copy of the license (LGPL-2.1, section 6). Fledge's `notices/NOTICES.txt` does this.
        - If your app displays copyright notices while it runs, include the library's among them, with a reference to the license (section 6).
        - Use a suitable shared library mechanism, so that a modified, interface-compatible version the user installs works (section 6(b)). Fledge's layout does this: leave `lib/libcrypt.so.2` a separate file.
        - Make the library's source available, in one of the ways section 6 lists: accompany the app with it (6(a)), offer access to it from the same place you offer the app (6(d)), or include a written offer, valid for at least three years, to give it (6(c)). Fledge puts the exact source, and how its copy was built, into every app whose runtime contains the library, in the folder the table above gives for the runtime, so an app that keeps its `notices/` folder is accompanied by the source wherever it goes, as section 6(a) describes, whatever becomes of any server. On Linux the library is in Outfit's ruby, so its source is in the folder where the runtime keeps Outfit's notices, which the table gives, and Outfit's release publishes it as well. Because the license is "or later", you may instead take LGPL-3.0's terms, which convey source by GNU GPL version 3, section 6; its section 6(d) allows the source to be "on a different server (operated by you or a third party)" with "clear directions next to the object code", while you "remain obligated to ensure that it is available for as long as needed".
        - Your app's terms must permit modification of the work for the customer's own use and reverse engineering for debugging such modifications (section 6, first paragraph). This falls on your license agreement, if your app has one.

        ### glibc's start code (LGPL-2.1-or-later), in an ARM64 Linux app on the opt-in runtime

        Every Linux program contains a few instructions of the glibc it was linked against, which run before the program does. The programs of the opt-in runtime for ARM64, your app's launcher and `bin/ruby`, contain glibc 2.28's, so that the app runs on glibc 2.28. That code has no exception for linking on ARM64. The default runtime contains glibc 2.39's, whose exception lets anyone link it into a program and distribute the program without conditions from it, so this section doesn't concern an app on the default runtime, or on x86-64.

        - A prominent notice, and a copy of the license (LGPL-2.1, section 6). Outfit's `notices/outfit/NOTICES.txt`, which the app contains, does this for its ruby, whose `bin/ruby` Fledge replaces with one linked against glibc 2.28 too.
        - If your app displays copyright notices while it runs, include glibc's among them, with a reference to the license (section 6).
        - The library's source, and the program linked with it as source or object code, so that whoever receives the app can link the program again with a modified library (section 6(a)). The app contains the source of AlmaLinux 8's glibc 2.28, in the folder the table above gives. It contains the source of the launcher and `bin/ruby` too, in `notices/sources/fledge-programs/` (Fledge's, under the MIT License, and Ruby's `main.c`), with `BUILD.txt`, which says how to link them again with another glibc.
        - Your app's terms must permit modification of the work for the customer's own use and reverse engineering for debugging such modifications (section 6, first paragraph), as for libxcrypt.

        ### libfuse (LGPL-2.1-only), in an opt-in Linux app's AppImage

        libfuse is linked into AppImage's runtime (MIT), a program of its own that is not your app and not Fledge's launcher; the app inside the AppImage is started by it, and links nothing of libfuse. The LGPL's terms for a work linked with the library apply to that runtime, and Fledge meets the ones that ask for source:

        - A prominent notice that the library is used and is covered by the LGPL, and a copy of the license (LGPL-2.1, section 6). Fledge's `notices/NOTICES.txt`, which the AppImage holds, does this, and so does the runtime's own `--appimage-help`.
        - The complete machine-readable source of the library, and of the runtime it is linked into, so that whoever receives the AppImage can modify libfuse and relink the runtime with it (section 6(a)). Fledge puts both into every app built on a Linux opt-in runtime, and so into its AppImage, in `notices/sources/appimage-runtime/` (AppImage's runtime at the commit Fledge built it from, with its build scripts and its patch to libfuse, and how Fledge built it) and `notices/sources/libfuse/` (libfuse's release), which is section 6(a)'s way, and publishes the same folders in `fledge-runtime-VERSION-PLATFORM-optin-lgpl-sources.tar.gz` beside each Linux platform's opt-in runtime.
        - Terms that permit modification of the runtime for the customer's own use and reverse engineering for debugging such modifications (section 6, first paragraph) concern the runtime, which is MIT and permits both; your app's own terms need say nothing of it.
      LGPL
    end
  end
end
