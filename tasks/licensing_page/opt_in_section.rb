# frozen_string_literal: true

class LicensingPage
  # The section on the components under licenses Outfit rules "opt-in
  # only": which platform's opt-in runtime contains each, its license,
  # where an app holds it, and where its source is.
  #
  # It says nothing of what a license asks, since Outfit's rulings, which
  # Fledge follows (ADR 111), have documentation tell a developer to read
  # each license and comply with it, never how.
  class OptInSection
    TITLE = "Components that only an opt-in runtime contains"
    LINK = "##{TITLE.downcase.tr(' ', '-')}"

    # The section, with +rows+, the lines of its table, and +glibc_start+,
    # whether a runtime contains glibc's start code.
    def initialize(rows, glibc_start:)
      @rows = rows
      @glibc_start = glibc_start
    end

    def text
      [introduction, sources, (start_code if @glibc_start), libfuse].compact.join("\n")
    end

    private def introduction
      <<~SECTION
        ## #{TITLE}

        A project whose `fledge.kdl` chooses [`opt-in-components`](fledge-kdl.md#opt-in-components) builds each app on its platform's opt-in runtime. That runtime may contain components under licenses that [Outfit rules](https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md) "opt-in only". This table lists each one but NSIS's compiler, which [the installers](#on-every-platform) describe, with its license, where the app holds it, and the folder of the app that holds its source. Read each license, and comply with it.

        | Platform | Component | License | Where the app holds it | Source in the app |
        |---|---|---|---|---|
        #{@rows.join("\n")}
      SECTION
    end

    private def sources
      <<~SECTION
        `notices/outfit/NOTICES.txt` holds the license texts of the components whose source is in `notices/outfit/`, which are part of Outfit's ruby, and `notices/NOTICES.txt` holds those of the rest. Each folder of source holds the source that the component was built from, and a `BUILD.txt` that says how it was built.
      SECTION
    end

    private def start_code
      <<~SECTION
        **glibc's start code** is a few instructions of the glibc that a program was linked against, which run before the program does. On ARM64 Linux, the opt-in runtime's `launcher` and `bin/ruby` contain glibc 2.28's, so that an app runs on glibc 2.28, and that version has no exception for linking. The default runtime's programs contain glibc 2.39's, which has one. Fledge puts the source of the opt-in runtime's two programs in the app's `notices/sources/fledge-programs/`, with a `BUILD.txt` that says how to link them with another glibc.
      SECTION
    end

    private def libfuse
      <<~SECTION
        **libfuse** is linked into AppImage's runtime (MIT), the program at the front of an app's AppImage. Fledge builds that program from source, and puts its source in the app's `notices/sources/appimage-runtime/`, beside libfuse's, with a `BUILD.txt` that says how to build it with another libfuse.
      SECTION
    end
  end
end
