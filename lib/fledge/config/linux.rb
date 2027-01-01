# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Config
    # What a project's <tt>fledge.kdl</tt> says in its +linux+ node: the
    # libraries and the GObject introspection data its gems load from the
    # Linux distribution, and the packages its <tt>.deb</tt> depends on
    # for what its own Ruby opens.
    #
    # A gem's compiled files may need only the libraries every Linux
    # distribution has, Fledge's runtime ships, or the gem or one it
    # depends on carries (Fledge::Linkage). A wrapper of a desktop
    # library, such as a webview's of WebKitGTK and GTK, needs libraries
    # a desktop's distribution provides and no gem should carry, as
    # auditwheel's <tt>--exclude</tt> leaves a wheel's to the system and
    # Tauri's <tt>.deb</tt> lists its own as dependencies. Listing one
    # here lets the gems need it: <tt>fledge build</tt> refuses a library
    # listed that no gem's compiled file needs from the system, a
    # <tt>.deb</tt> depends on the packages that provide those listed,
    # and the app's program says which one is missing on a computer that
    # lacks it, before Ruby starts.
    #
    # The list is for Linux with glibc and for Linux with musl. A library
    # that every Linux with glibc has is in it for musl's sake, so a build
    # for glibc goes as if it weren't there (Config#system_libraries).
    #
    # A gem over GObject introspection, as each of ruby-gnome's is, also
    # loads a typelib, a file of data that describes a library's
    # interface, by its namespace and version while the app runs.
    # Nothing in a compiled file names it, and a distribution may package
    # it apart from the library, so Fledge cannot find it for itself.
    # Listing one here has the app's program say which one is missing on
    # a computer that lacks it, before Ruby starts, rather than Ruby's
    # error from inside the gem.
    #
    # An app whose Ruby opens a library by itself, with Fiddle or ffi, as
    # Basket opens GTK 4, has no compiled file that names it, so
    # +system-libraries+ cannot list it. Its +deb-depends+ lists the
    # packages a <tt>.deb</tt> depends on for it, as Debian Policy 7.1
    # writes a relationship, such as <tt>libgtk-4-1</tt>. Only a
    # <tt>.deb</tt> reads it. Its +rpm-depends+ does the same for an
    # <tt>.rpm</tt>, by the names of Fedora's packages, such as +gtk4+.
    #
    # This class reads the node's braces: its +system-libraries+, each a
    # name as a compiled file gives it (its soname, such as
    # <tt>libgtk-3.so.0</tt>), its +system-typelibs+, each a
    # namespace and its version as libgirepository names a typelib
    # (such as <tt>Gtk-4.0</tt>), its +deb-depends+, each a package
    # and, if it has them, its version and alternatives, once each, its
    # +rpm-depends+, each the same as rpm writes them, its
    # +deb-changelog+, a file in the project.
    #
    # Use it through Fledge::Config#linux.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   linux {
    #   #       system-libraries "libwebkit2gtk-4.1.so.0" "libgtk-3.so.0"
    #   #       system-typelibs "Gtk-4.0"
    #   #       deb-depends "libgtk-4-1" "libadwaita-1-0"
    #   #       rpm-depends "gtk4" "libadwaita"
    #   #   }
    #   linux = Fledge::Config.load("path/to/project").linux
    #   linux.system_libraries # => ["libwebkit2gtk-4.1.so.0", "libgtk-3.so.0"]
    #   linux.system_typelibs  # => ["Gtk-4.0"]
    #   linux.deb_depends      # => ["libgtk-4-1", "libadwaita-1-0"]
    #   linux.rpm_depends      # => ["gtk4", "libadwaita"]
    #--
    # SPDX-SnippetEnd
    #++
    class Linux < Data.define(:system_libraries, :system_typelibs, :deb_depends, :deb_changelog, :rpm_depends)
      ##
      # :attr_reader: system_libraries
      # The names of the libraries the project's gems load from the
      # distribution, as their compiled files give them, or none.

      ##
      # :attr_reader: system_typelibs
      # The typelibs the project's gems load from the distribution, each
      # a namespace and its version, such as <tt>Gtk-4.0</tt>, or none.

      ##
      # :attr_reader: deb_depends
      # The relationships a <tt>.deb</tt> adds to its +Depends+, each a
      # package, as Debian Policy 7.1 writes one, or none.

      ##
      # :attr_reader: rpm_depends
      # The packages an <tt>.rpm</tt> requires, each as rpm writes one, or
      # none.

      # The nodes the node's braces may hold.
      NODES = %w[system-libraries system-typelibs deb-depends deb-changelog rpm-depends].freeze

      # How a +deb-changelog+ node is written.
      CHANGELOG = 'deb-changelog "CHANGELOG.md"'

      # A library's name as an ELF file's <tt>DT_NEEDED</tt> gives it: a
      # file name, in letters, digits, and <tt>. _ + -</tt>, that ends in
      # <tt>.so</tt> and any version numbers after it.
      SONAME = /\A[A-Za-z0-9_+-][A-Za-z0-9._+-]*\.so(?:\.[0-9]+)*\z/

      # A typelib as libgirepository names one, and its file is named less
      # <tt>.typelib</tt>: a namespace, which begins with a letter or
      # <tt>_</tt> and holds letters, digits, and <tt>_</tt>, a hyphen,
      # and the version, two numbers between a period
      # (<tt>girepository.c</tt>, <tt>load_dependencies_recurse</tt>, splits
      # a dependency at its last hyphen).
      TYPELIB = /\A[A-Za-z_][A-Za-z0-9_]*-[0-9]+\.[0-9]+\z/

      # A package name as Debian Policy 5.6.7 writes one, which begins with
      # a letter or digit and holds lower case letters, digits, and
      # <tt>+ - .</tt>, in at least two characters, with an
      # architecture qualifier (<tt>:any</tt>) if it has one, and not a
      # soname, which is a library's name and not a package's.
      DEB_PACKAGE = "(?![a-z0-9+.-]*\\.so(?:\\.[0-9]+)*(?![a-z0-9+.-]))[a-z0-9][a-z0-9+.-]+(?::[a-z][a-z0-9-]*)?"

      # A relationship as Debian Policy 7.1 writes one: a package, a
      # version bound if it has one in parentheses (<tt><<</tt>,
      # <tt><=</tt>, <tt>=</tt>, <tt>>=</tt>, or <tt>>></tt> and a
      # version), and alternatives after <tt>|</tt>. An entry is one
      # relationship, so a comma, which Depends separates them with, is not
      # in one.
      DEB_RELATIONSHIP = "#{DEB_PACKAGE}(?: ?\\((?:<<|<=|=|>=|>>) ?[0-9][A-Za-z0-9.+:~-]*\\))?"

      # A value of +deb-depends+: DEB_RELATIONSHIP, or several joined by
      # <tt>|</tt>.
      DEB_DEPENDENCY = /\A#{DEB_RELATIONSHIP}(?: ?\| ?#{DEB_RELATIONSHIP})*\z/

      # A package's name in Fedora or Red Hat Enterprise Linux, or a name
      # that a package provides, with what it has in parentheses, such as
      # <tt>libgtk-4.so.1()(64bit)</tt>; and not a library's name alone,
      # which no package provides.
      RPM_PACKAGE = "(?![A-Za-z0-9_+.-]*\\.so(?:\\.[0-9]+)*(?![A-Za-z0-9_+.(-]))[A-Za-z0-9_][A-Za-z0-9_+.-]*(?:\\([A-Za-z0-9_+.:/=-]*\\))*"

      # A package, and the version it is held to, if any, as rpm writes them,
      # with a space on each side of the comparison.
      RPM_RELATIONSHIP = "#{RPM_PACKAGE}(?: (?:<|<=|=|>=|>) [A-Za-z0-9][A-Za-z0-9._+~^:-]*)?"

      # A value of +rpm-depends+: RPM_RELATIONSHIP, or a choice between
      # several, in parentheses with +or+ between them.
      RPM_DEPENDENCY = /\A(?:#{RPM_RELATIONSHIP}|\(#{RPM_RELATIONSHIP}(?: or #{RPM_RELATIONSHIP})+\))\z/

      # What the +linux+ +node+ says, or +nil+ when there is no such node.
      # Raises Fledge::Error, naming the file and the node, when its
      # braces hold a node Fledge does not know or a value it cannot take.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   # fledge.kdl:
      #   #   linux {
      #   #       system-libraries "libgtk-3.so.0"
      #   #   }
      #   node = Fledge::Config::Document.read("path/to/project/fledge.kdl").one("linux")
      #   Fledge::Config::Linux.from(node).system_libraries # => ["libgtk-3.so.0"]
      #--
      # SPDX-SnippetEnd
      #++
      def self.from(node)
        return nil if node.nil?

        nodes = node.only(children: NODES).block('linux { system-libraries "libgtk-3.so.0" }')
        changelog = nodes.one("deb-changelog")
        new(
          system_libraries: nodes.matching("system-libraries", SONAME, 'system-libraries "libgtk-3.so.0"',
            "a library's name as compiled files give it, with no folder") || [],
          system_typelibs: nodes.matching("system-typelibs", TYPELIB, 'system-typelibs "Gtk-4.0"',
            "a namespace and its version, as its typelib file is named less .typelib") || [],
          deb_depends: dependencies(nodes, "deb-depends", DEB_DEPENDENCY, "libgtk-4-1") { |wrong| wrong_dependency(wrong) },
          deb_changelog: changelog && Config.file(changelog.text(CHANGELOG), changelog, CHANGELOG),
          rpm_depends: dependencies(nodes, "rpm-depends", RPM_DEPENDENCY, "gtk4") { |wrong| wrong_rpm_dependency(wrong) }
        )
      end

      # The values of the nodes named +name+ in +nodes+, once each. One that
      # +pattern+ doesn't match is refused with what the block says of it.
      # +package+ is an example of a value.
      private_class_method def self.dependencies(nodes, name, pattern, package) # :nodoc:
        example = "#{name} \"#{package}\""
        nodes.every(name).each do |node|
          wrong = node.strings(example).find { |value| !value.match?(pattern) }
          node.refuse(yield(wrong)) if wrong
        end
        (nodes.strings(name, example) || []).uniq
      end

      # The message for +wrong+, a value of +rpm-depends+ that is not an
      # RPM_DEPENDENCY.
      private_class_method def self.wrong_rpm_dependency(wrong) # :nodoc:
        if wrong.match?(SONAME)
          return "has #{wrong.inspect}, which is a library's soname and not a package: name the package that provides it, " \
            "such as \"gtk4\" for libgtk-4.so.1"
        end

        "has #{wrong.inspect}, which is not a package and, if it has one, its version: name it as Fedora's packages do, " \
          "such as \"gtk4 >= 4.6\" or \"(libsoup3 or libsoup)\""
      end

      # The message for +wrong+, a value of +deb-depends+ that is not a
      # DEB_DEPENDENCY: one that holds a soname gets the cure for that
      # mistake, the other the form it takes.
      private_class_method def self.wrong_dependency(wrong) # :nodoc:
        if wrong.split("|").any? { |part| part.strip.match?(SONAME) }
          return "has #{wrong.inspect}, which is a library's soname and not a package: name the package that provides it, " \
            "such as \"libgtk-4-1\" for libgtk-4.so.1"
        end

        "has #{wrong.inspect}, which is not a package and, if it has one, its version: name it as Debian Policy 7.1 does, " \
          "such as \"libgtk-4-1 (>= 4.6)\" or \"libfoo1t64 | libfoo1\""
      end
    end
  end
end
