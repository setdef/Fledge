# frozen_string_literal: true

require_relative "error"

module Fledge
  # What a compiled file links and what system it was built for, as the
  # file itself says.
  #
  # Fledge copies compiled code into every app: the runtime's, and the
  # native gems an app's Gemfile.lock locks. What a file links decides
  # whether it loads on the computer the app goes to, and, for Fledge's
  # own runtime, what a license asks of the app's developer, since an LGPL
  # library may ship in a runtime only as a separate shared library that
  # another file loads, never compiled into it. The oldest macOS or glibc a
  # file names decides the oldest system it loads on.
  #
  # Fledge reads all three formats in Ruby (Fledge::Binary::Elf with the
  # elftools gem, Fledge::Binary::Macho with the ruby-macho gem, and
  # Fledge::Binary::Pe), so that every computer judges a file by the same
  # code, with no tool to install. This class picks out the files that
  # begin as compiled code does, by the bytes each format starts with, as
  # file(1) does. A file that can't be read as its format raises
  # Fledge::Error, except a file of text that only begins with a program's
  # letters. A static archive (ar) is code that links nothing, since what
  # matters about it is that its code would be copied into whatever links
  # it; nothing reads it.
  #
  # Use it to audit a runtime, to check that an app's native
  # gems will load (Fledge::Linkage), and to check a compiled gem against
  # its platform's oldest system (Fledge::NativeBuild).
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   binary = Fledge::Binary.read(["lib/sqlite3/4.0/sqlite3_native.so"]).values.first
  #   binary.format        # => :elf
  #   binary.needed        # => ["libm.so.6", "libz.so.1", "libdl.so.2", "libpthread.so.0", "libc.so.6"]
  #   binary.glibc_minimum # => "2.29"
  #
  #   Fledge::Binary.format_of("puts 'hello'\n") # => nil
  #--
  # SPDX-SnippetEnd
  #++
  class Binary < Data.define(:format, :needed, :rpaths, :assemblies, :macos_minimum, :symbol_versions, :subsystem, :soname, :architectures, :systems, :program, :extension_names)
    ##
    # :attr_reader: format
    # The file's format: <tt>:elf</tt>, <tt>:macho</tt>, <tt>:pe</tt>, or
    # <tt>:archive</tt>.

    ##
    # :attr_reader: needed
    # The shared libraries the file needs, as the file names them, once
    # each.

    ##
    # :attr_reader: rpaths
    # The run paths a Mach-O file's LC_RPATH commands name, in order,
    # where dyld looks for a library the file names as
    # <tt>@rpath/NAME</tt>; or those an ELF file's RUNPATH (or RPATH)
    # lists, where Linux's loader looks for each library it needs, with
    # <tt>$ORIGIN</tt> for the file's own folder; empty for PE files.

    ##
    # :attr_reader: assemblies
    # The side-by-side assemblies a PE's embedded manifest names.

    ##
    # :attr_reader: macos_minimum
    # The oldest macOS a Mach-O file says it runs on, as
    # <tt>MAJOR.MINOR</tt>, or +nil+. A compiler writes the deployment
    # target it was given, or else the macOS it runs on.

    ##
    # :attr_reader: symbol_versions
    # The newest version of each family of symbol versions an ELF file
    # needs, by family, as auditwheel reads them to judge a wheel's
    # manylinux tag: <tt>{ "GLIBC" => "2.34", "GLIBCXX" => "3.4.29" }</tt>.
    # Empty for other formats.

    ##
    # :attr_reader: subsystem
    # A PE program's Subsystem: 2 for a GUI program, 3 for a console
    # one; +nil+ for other formats.

    ##
    # :attr_reader: soname
    # The name a shared library gives itself, which its system's loader
    # matches a later need against once the library is loaded: an ELF
    # file's DT_SONAME, or a Mach-O dylib's install name (LC_ID_DYLIB);
    # +nil+ for a file that gives none, and for PE, whose loader matches
    # a loaded DLL by its file name.

    ##
    # :attr_reader: architectures
    # The processors the file holds code for, once each, by the names
    # Fledge::Platform#cpu gives them (<tt>x86_64</tt>,
    # <tt>aarch64</tt>), and <tt>i386</tt> or <tt>arm</tt>, or by the
    # reader's own name for one Fledge does not name: one for most files,
    # one for each slice of a universal Mach-O file, and none for a static
    # archive. A file's code runs only in a process of one of them.

    ##
    # :attr_reader: systems
    # The systems a Mach-O file says it was built for, by the names
    # Fledge::Platform#os gives them (+darwin+, +ios+), or by the number
    # Apple gives one Fledge does not name; empty for a file that does not
    # say, and for other formats.

    ##
    # :attr_reader: program
    # Whether the file is a program, which its system starts in a process
    # of its own, and not a library, which a process loads: a PE file whose
    # header doesn't say DLL, a Mach-O file of the type MH_EXECUTE, or an
    # ELF file that asks for a dynamic loader and has no SONAME. A
    # position-independent program has a shared object's e_type, and a
    # library that can also be started, such as glibc's <tt>libc.so.6</tt>,
    # asks for a loader too, so neither shows it alone.

    ##
    # :attr_reader: extension_names
    # The names by which Ruby could load a PE file as an extension: NAME for
    # each function <tt>Init_NAME</tt> that it exports. Ruby calls that
    # function in the extension <tt>NAME.so</tt>, and can't load one that
    # lacks it (+dln_load_and_init+ in Ruby 4.1.0's +dln.c+). Empty for other
    # formats.

    # The oldest glibc an ELF file runs on: the newest <tt>GLIBC_X.Y</tt>
    # symbol version it needs, or +nil+.
    def glibc_minimum
      symbol_versions["GLIBC"]
    end

    # The bytes each format's files begin with: ELF's, a static
    # archive's, a 64-bit and a 32-bit little-endian Mach-O file's, and
    # DOS's MZ, which begins every PE file. A universal Mach-O file's
    # begin with UNIVERSAL, which #format_of weighs against a class file's.
    MAGICS = {
      elf: ["\x7FELF".b],
      archive: ["!<arch>\n".b],
      macho: [[0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE]].map { |bytes| bytes.pack("C*") },
      pe: ["MZ".b],
    }.freeze

    # The first four bytes of a universal Mach-O file, and of a Java class
    # file.
    UNIVERSAL = [0xCA, 0xFE, 0xBA, 0xBE].pack("C*").freeze

    # How many parts a universal Mach-O file has, by the big-endian word
    # after UNIVERSAL. A class file has its version there, minor then
    # major, and the oldest version of the format (Java 1.0.2's, 45.3)
    # makes the word 45 or more.
    UNIVERSAL_PARTS = (1..44)

    # The format each operating system's loader loads (by
    # Fledge::Platform#os or Fledge::Platform#libraries), so that a file
    # in another format never loads there and needs no reading.
    LOADED_BY = {
      "linux" => :elf, "linux-musl" => :elf, "android" => :elf, "darwin" => :macho, "windows" => :pe, "windows-arm64" => :pe
    }.freeze

    # A PE's embedded manifest naming a dependent assembly, which the
    # loader must find beside the file.
    ASSEMBLY = /<dependentAssembly>\s*<assemblyIdentity[^>]*name="([^"]+)"/m

    # The format +bytes+ (a file's first eight bytes will do) begin as, or
    # nil. A file that begins as a universal Mach-O file does but has a
    # class file's version after its first four bytes is no Mach-O file.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Binary.format_of("!<arch>\nfoo.o/") # => :archive
    #--
    # SPDX-SnippetEnd
    #++
    def self.format_of(bytes)
      bytes = bytes.b
      return :macho if universal?(bytes)

      MAGICS.find { |_, magics| magics.any? { |magic| bytes.start_with?(magic) } }&.first
    end

    private_class_method def self.universal?(bytes) # :nodoc:
      bytes.start_with?(UNIVERSAL) && UNIVERSAL_PARTS.cover?(bytes.byteslice(4, 4).to_s.unpack1("N"))
    end

    # The Binary of each file among +paths+ that holds compiled code, by
    # its path. Raises Fledge::Error naming a file that is damaged.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Binary.read(Dir["bin/*"]).keys # => ["bin/ruby"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.read(paths)
      found = {} # : Hash[String, Binary]
      paths.each do |path|
        next if File.symlink?(path) || !File.file?(path)

        format = format_of(File.binread(path, 8).to_s) or next
        binary = (format == :archive) ? archive : of(format, path, File.binread(path))
        found[path] = binary if binary
      end
      found
    end

    # The Binary of each of +files+ (names, and their bytes) that holds
    # compiled code, by its name, as #read reads them from a file each.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   files = { "lib/ext.so" => File.binread("ext.so"), "lib/ext.rb" => "require 'ext.so'\n" }
    #   Fledge::Binary.parse(files).keys # => ["lib/ext.so"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.parse(files)
      found = {} # : Hash[String, Binary]
      files.each do |name, bytes|
        format = format_of(bytes.byteslice(0, 8).to_s) or next
        binary = (format == :archive) ? archive : of(format, name, bytes)
        found[name] = binary if binary
      end
      found
    end

    # Whether a process on +cpu+ (Fledge::Platform#cpu) could load the
    # file: when it holds code for that processor, among others in a
    # universal Mach-O file, or when its #architectures could not be
    # read, so that no check lets a file off for what its reader did not
    # say.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   binary.architectures            # => ["aarch64"]
    #   binary.for?("x86_64")           # => false
    #--
    # SPDX-SnippetEnd
    #++
    def for?(cpu)
      architectures.empty? || architectures.include?(cpu)
    end

    # Whether a process on the system +os+ (Fledge::Platform#os) could load
    # the file: when it was built for that system, or does not say for
    # which. dyld refuses a file built for another of Apple's systems.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   binary.systems               # => ["ios"]
    #   binary.for_system?("darwin") # => false
    #--
    # SPDX-SnippetEnd
    #++
    def for_system?(os)
      systems.empty? || systems.include?(os)
    end

    def self.archive # :nodoc:
      new(format: :archive, needed: [], rpaths: [], assemblies: [], macos_minimum: nil, symbol_versions: {}, subsystem: nil,
        soname: nil, architectures: [], systems: [], program: false, extension_names: [])
    end

    # What the file of +bytes+, called +name+, in +format+, says, or +nil+
    # when it holds no code after all.
    private_class_method def self.of(format, name, bytes) # :nodoc:
      { elf: Elf, macho: Macho, pe: Pe }.fetch(format).binary(bytes, name)
    end
  end
end

require_relative "binary/elf"
require_relative "binary/macho"
require_relative "binary/pe"
