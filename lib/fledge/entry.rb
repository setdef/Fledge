# frozen_string_literal: true

require "fileutils"
require_relative "error"
require_relative "file_pieces"

module Fledge
  # One file, folder, or symbolic link on its way into a built app.
  #
  # A build reads a runtime from an archive, reads your app from your
  # disk, and writes both to a folder and to a new archive. The launcher
  # has to stay executable and a symlink has to stay a symlink through
  # every step, even on a computer whose disk keeps no executable bit.
  # And a path read from an archive is input: <tt>../../.bashrc</tt> or
  # a path through a symlink would write outside the folder it belongs
  # in.
  #
  # An entry carries its path, kind, permissions, and contents together,
  # so nothing is lost between reading and writing. It refuses an unsafe
  # path when it is made, and refuses to write through a symlink when it
  # is written.
  #
  # Use it to write files a build adds to an app's folder.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   Fledge::Entry.file("app/main.rb", "puts 1\n").mode    # => 0o644
  #   Fledge::Entry.file("hello", launcher, mode: 0o755)    # an executable
  #   Fledge::Entry.directory("lib").path                   # => "lib"
  #   Fledge::Entry.symlink("current", "app").link          # => "app"
  #
  #   Fledge::Entry.file("../escape", "")
  #   # raises Fledge::Error: "../escape" is not a safe path ...
  #
  #   Fledge::Entry.walk("examples/hello").map(&:path) # => ["main.rb"]
  #--
  # SPDX-SnippetEnd
  #++
  class Entry < Data.define(:path, :type, :mode, :content, :link)
    ##
    # :attr_reader: path
    # The entry's path, relative, with <tt>/</tt> between folders.

    ##
    # :attr_reader: type
    # One of TYPES.

    ##
    # :attr_reader: mode
    # The permission bits, such as <tt>0o755</tt>.

    ##
    # :attr_reader: content
    # A file's bytes, or an empty String for other kinds.

    ##
    # :attr_reader: link
    # A symlink's target, or an empty String for other kinds.

    # The kinds of entry, a regular file, a folder, or a symbolic link.
    TYPES = %i[file directory symlink].freeze

    # A regular file at +path+ holding +content+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Entry.file("main.rb", "puts 1\n").type # => :file
    #--
    # SPDX-SnippetEnd
    #++
    def self.file(path, content, mode: 0o644)
      new(path:, type: :file, mode:, content:, link: "")
    end

    # A folder at +path+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Entry.directory("app").mode # => 0o755
    #--
    # SPDX-SnippetEnd
    #++
    def self.directory(path, mode: 0o755)
      new(path:, type: :directory, mode:, content: "", link: "")
    end

    # A symbolic link at +path+ pointing to +link+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Entry.symlink("latest", "v2").type # => :symlink
    #--
    # SPDX-SnippetEnd
    #++
    def self.symlink(path, link)
      new(path:, type: :symlink, mode: 0o777, content: "", link:)
    end

    # The entries under +root+, folders before what they hold, in name
    # order, with paths relative to +root+. Given a block, leaves out each
    # path for which the block answers true, and for a folder everything
    # under it. The block gets the path relative to +root+ and the path on
    # this computer, before the file there is read.
    #
    # Permissions are normalized: <tt>0o755</tt> for folders and
    # executable files, <tt>0o644</tt> for other files. A built app then
    # unpacks the same for everyone, whatever the permissions on the
    # computer that built it.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Entry.walk("my_app") { |path| path == "dist" }
    #--
    # SPDX-SnippetEnd
    #++
    def self.walk(root, &leave_out)
      entries = [] # : Array[Entry]
      walk_into(File.expand_path(root), "", entries, &leave_out)
      entries
    end

    # The entries for +paths+ (relative to +root+, with <tt>/</tt> between
    # folders), and for the folders above them, in name order, so that
    # a folder comes before what it holds. Reads only the files +paths+
    # names, which a walk of a large folder would read whole, with the
    # block when one is given (it gets a path of +paths+ and returns the
    # file's bytes), and permissions are normalized as ::walk normalizes
    # them.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Entry.at("my_app", ["lib/a.rb"]).map(&:path) # => ["lib", "lib/a.rb"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.at(root, paths, &read)
      full = File.expand_path(root)
      folders = paths.flat_map do |path|
        names = path.split("/").first(path.count("/"))
        names.each_index.map { |count| names.first(count + 1).join("/") }
      end
      [*folders.uniq.map { |path| directory(path) }, *paths.uniq.map { |path| from_disk(File.join(full, path), path, &read) }].sort_by(&:path)
    end

    private_class_method def self.walk_into(root, relative, entries, &leave_out) # :nodoc:
      Dir.children(File.join(root, relative)).sort.each do |child|
        path = relative.empty? ? child : "#{relative}/#{child}"
        full = File.join(root, path)
        next if leave_out&.call(path, full)

        entries << from_disk(full, path)
        walk_into(root, path, entries, &leave_out) if File.directory?(full) && !File.symlink?(full)
      end
    end

    private_class_method def self.from_disk(full, path, &read) # :nodoc:
      if File.symlink?(full)
        symlink(path, File.readlink(full))
      elsif File.directory?(full)
        directory(path)
      else
        file(path, read ? read.call(path) : FilePieces.read(full), mode: File.executable?(full) ? 0o755 : 0o644)
      end
    end

    # Creates an entry. Raises Fledge::Error for an unsafe +path+ and
    # ArgumentError for an unknown +type+.
    #
    # [path] Relative, with <tt>/</tt> between names, and with no empty,
    #        <tt>.</tt>, or <tt>..</tt> name in it.
    # [type] One of TYPES.
    # [mode] The permission bits.
    # [content] A file's bytes.
    # [link] A symlink's target.
    def initialize(path:, type:, mode:, content: "", link: "")
      raise ArgumentError, "unknown entry type #{type.inspect}" unless TYPES.include?(type)
      raise Error, "#{path.inspect} is not a safe path for a file in an app" unless Entry.safe_path?(path)

      super
    end

    # Whether +path+ is relative, with <tt>/</tt> between names, and with
    # no empty, <tt>.</tt>, or <tt>..</tt> name in it, so that writing
    # there stays in the folder it is relative to.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Entry.safe_path?("app/main.rb") # => true
    #   Fledge::Entry.safe_path?("../escape")   # => false
    #--
    # SPDX-SnippetEnd
    #++
    def self.safe_path?(path)
      return false if path.empty? || path.start_with?("/") || path.include?("\0") || path.include?("\\")

      path.split("/", -1).none? { |name| name.empty? || name == "." || name == ".." || name.end_with?(":") }
    end

    # The first symlink among the folders on the way to +path+ under +root+
    # and what is there, relative to +root+, or +nil+ for none.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Entry.link_at("project", "vendor/fledge") # => "vendor", when that leads elsewhere
    #--
    # SPDX-SnippetEnd
    #++
    def self.link_at(root, path)
      names = path.split("/")
      (1..(names.size)).map { |count| names.first(count).join("/") }.find { |step| File.symlink?(File.join(root, step)) }
    end

    # Whether +path+ under +root+ is outside +root+ once each symlink on the
    # way, and one at +path+, is followed, as a program that opens it does. A
    # link to nothing counts as outside.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Entry.leads_out?("gems/greet", "ext/extconf.rb") # => true, when ext is a link to another folder
    #--
    # SPDX-SnippetEnd
    #++
    def self.leads_out?(root, path)
      inside = File.realpath(root)
      full = File.join(root, path)
      full = File.dirname(full) until File.exist?(full) || File.symlink?(full)
      !"#{File.realpath(full)}/".start_with?("#{inside.delete_suffix('/')}/")
    rescue SystemCallError
      true
    end

    # Writes the entry under the folder +root+. Raises Fledge::Error
    # when a symlink is at its path or on the way there, so an archive
    # cannot write through a link it planted earlier: a file's bytes and
    # mode, or a folder's mode, would go to what the link leads to.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Entry.file("app/main.rb", "puts 1\n").write_into("dist/hello")
    #--
    # SPDX-SnippetEnd
    #++
    def write_into(root)
      target = File.join(root, path)
      refuse_symlinks(root)
      FileUtils.mkdir_p(File.dirname(target))
      case type
      when :directory then FileUtils.mkdir_p(target)
      when :file then FilePieces.write(target, content)
      else File.symlink(link, target)
      end
      File.chmod(mode, target) unless type == :symlink
    end

    private def refuse_symlinks(root)
      link = Entry.link_at(root, path) or return
      raise Error, "#{path.inspect} would be written through the symlink #{File.join(root, link)}"
    end
  end
end
