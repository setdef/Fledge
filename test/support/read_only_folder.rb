# frozen_string_literal: true

require "find"
require "open3"

# Makes a folder and everything in it refuse writes for the length of a
# block, as an app's folder is where a system installs it (Program Files,
# a signed macOS bundle, /opt), and puts it back as it was.
#
# On macOS and Linux it takes the write bits off every file and folder,
# which stops anyone but root. On Windows, where bits mean nothing, it
# adds an ACL entry that denies Everyone writing data, creating files and
# folders, and deleting, which stops an administrator too.
module ReadOnlyFolder
  # Everyone's SID, and what the entry denies: the rights to write data,
  # append data, write extended attributes, and write attributes, and to
  # delete a folder's children, inherited by what is in the folder. Each is
  # named, because icacls's W also denies the rights to read permissions and
  # to synchronize, and D, the right to delete a file, stops Windows from
  # starting a program (checked on Windows: only D made starting
  # whoami.exe fail with Errno::EACCES). Denying DC on the folder holding
  # a file stops its deletion all the same.
  EVERYONE = "*S-1-1-0"
  DENIED = "(OI)(CI)(WD,AD,WEA,WA,DC)"

  # Runs the block with +root+ read-only, and gives it back its writes
  # afterwards, whatever the block did. +windows+ says which way to make it
  # read-only.
  def self.within(root, windows:, &)
    windows ? within_acl(root, &) : within_modes(root, &)
  end

  def self.within_modes(root)
    modes = Find.find(root).reject { |path| File.symlink?(path) }.to_h { |path| [path, File.stat(path).mode] }
    modes.each { |path, mode| File.chmod(mode & ~0o222, path) }
    yield
  ensure
    modes&.each { |path, mode| File.chmod(mode, path) }
  end

  def self.within_acl(root)
    icacls(root, "/deny", "#{EVERYONE}:#{DENIED}")
    yield
  ensure
    icacls(root, "/remove:d", EVERYONE, "/T", "/C")
  end

  def self.icacls(root, *arguments)
    out, status = Open3.capture2e("icacls", root, *arguments, "/Q")
    raise "icacls #{arguments.join(' ')} failed: #{out}" unless status.success?
  end
end
