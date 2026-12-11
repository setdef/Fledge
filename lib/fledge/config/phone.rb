# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Config
    # What a project's <tt>fledge.kdl</tt> says in its +ios+ or +android+
    # node about the project <tt>fledge ios project</tt> or <tt>fledge
    # android project</tt> writes.
    #
    # Fledge writes each phone's project afresh on every build,
    # so a change made to it by hand lasts until the next build. Some apps
    # need one all the same: a game whose SDL3 owns the main loop needs
    # SDL's <tt>main.m</tt> on iOS and SDL's Activity on Android, which no
    # gem's <tt>extconf.rb</tt> can supply. Vlissides' Generation Gap
    # keeps such files apart from the ones a generator writes, so that
    # writing again loses nothing.
    #
    # This class reads one phone's node: its +host+, a folder whose files
    # Fledge copies over the project it writes, in the project or, with
    # <tt>gem=</tt>, in a gem the app locks, such as a framework that
    # ships its own (MobileProject::Host); and on
    # Android its +host-libraries+, the native libraries the host's own
    # Gradle dependencies add to the app, which a gem's library may need
    # though no file Fledge reads holds them (MobileProject::AndroidLinkage).
    # It refuses a node it does not know, and a path that leaves the
    # project or the gem. Whether the folder exists, and the app locks the
    # gem, is for that phone's build to check, so a desktop build, which
    # ignores these nodes, never needs either.
    #
    # Use it through Fledge::Config#ios and Fledge::Config#android.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   ios {
    #   #       host "phone/ios" gem="cool_views"
    #   #   }
    #   ios = Fledge::Config.load("path/to/project").ios
    #   ios.host     # => "phone/ios"
    #   ios.host_gem # => "cool_views"
    #--
    # SPDX-SnippetEnd
    #++
    class Phone < Data.define(:host, :host_gem, :host_libraries)
      ##
      # :attr_reader: host
      # The folder of the files for the phone's project, relative to the
      # project's root, or to the folder of the gem #host_gem names, with
      # <tt>/</tt> between folders, or +nil+ for none.

      ##
      # :attr_reader: host_gem
      # The name of the gem whose folder holds #host, or +nil+ when the
      # project's does.

      ##
      # :attr_reader: host_libraries
      # The file names of the native libraries the app's host adds to an
      # Android app through its own Gradle dependencies, once each: empty
      # on iOS, and when the node lists none.

      # The nodes each phone's node may hold in its braces.
      NODES = { "ios" => %w[host].freeze, "android" => %w[host host-libraries].freeze }.freeze

      # A gem's name, as RubyGems allows one
      # (<tt>Gem::Specification::VALID_NAME_PATTERN</tt>).
      GEM = /\A[A-Za-z0-9._-]+\z/

      # A name Android's package installer extracts from an APK's
      # <tt>lib/ABI/</tt> for an app that is not debuggable: +lib+, the
      # characters it takes in a file name, and <tt>.so</tt>
      # (ValidLibraryPathLastSlash and isFilenameSafe in AOSP's
      # <tt>libs/androidfw/ApkParsing.cpp</tt>, lines 36 to 84). A host's
      # library of any other name never reaches the phone's library
      # folder, so no library of the app could load it there.
      LIBRARY = /\Alib[A-Za-z0-9_+,=.-]*\.so\z/

      # What the +phone+'s +node+ says, where +phone+ is +ios+ or
      # +android+, or +nil+ when there is no such node. Raises
      # Fledge::Error, naming the file and the node, when its braces hold
      # a node Fledge does not know or a value it cannot take.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   # fledge.kdl:
      #   #   ios {
      #   #       host "host/ios"
      #   #   }
      #   node = Fledge::Config::Document.read("path/to/project/fledge.kdl").one("ios")
      #   Fledge::Config::Phone.from(node, "ios").host # => "host/ios"
      #--
      # SPDX-SnippetEnd
      #++
      def self.from(node, phone)
        return nil if node.nil?

        nodes = node.only(children: NODES.fetch(phone)).block("#{phone} { host \"host/#{phone}\" }")
        host = nodes.one("host")
        new(host: host(host, phone), host_gem: host_gem(host),
          host_libraries: nodes.matching("host-libraries", LIBRARY, 'host-libraries "libSDL3.so"',
            "a name Android extracts from an APK: name a library lib*.so, with no folder") || [])
      end

      # The host's folder at +node+: a string, relative to the project's
      # root, or to the gem's when the node has <tt>gem=</tt>, as a
      # program's path is (Config.inside?), or +nil+ when there is no such
      # node.
      private_class_method def self.host(node, phone) # :nodoc:
        return nil if node.nil?

        holder, example = node.properties.key?("gem") ? ["gem", %(host "phone/#{phone}" gem="cool_views")] : ["project", %(host "host/#{phone}")]
        value = node.text(example, properties: %w[gem])
        return value if Config.inside?(value)

        node.refuse("must name a folder in the #{holder}, with / between folders, such as #{example}, not #{value.inspect}")
      end

      # The name of the gem that holds the host's folder, at +node+'s
      # <tt>gem=</tt>, or +nil+ when it has none.
      private_class_method def self.host_gem(node) # :nodoc:
        example = 'gem="cool_views"'
        value = node&.text_property("gem", example)
        return value if value.nil? || value.match?(GEM)

        node&.refuse("gem= must be the name of a gem the app locks, such as #{example}, not #{value.inspect}")
      end
    end
  end
end
