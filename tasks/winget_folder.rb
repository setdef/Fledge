# frozen_string_literal: true

# The folder WinGet puts Fledge's files in, and the paths too long for it.
#
# Windows takes a path of at most 259 characters (MAX_PATH, 260, with the
# one that ends it) from a program unless an administrator turns long paths
# on. WinGet can leave a file with a longer path out and say nothing, and
# can't upgrade or remove a package that has one: it stops at the file's
# folder, which isn't empty (issue 684, tried with WinGet 1.30.320).
#
# WinGet makes the folder below the account's own, whose name has at most
# 20 characters on Windows. It names it for the package's identifier, which
# .config/cutter.yml gives, and for the source that the package comes from.
# Microsoft's source has the longer name of the two that Fledge can be
# installed from: a manifest on the computer adds a shorter one.
module WingetFolder
  # A path is too long for the folder.
  class TooLong < StandardError; end

  PACKAGE = "setdef.Fledge"
  PATH = "C:\\Users\\#{'u' * 20}\\AppData\\Local\\Microsoft\\WinGet\\Packages\\#{PACKAGE}_Microsoft.Winget.Source_8wekyb3d8bbwe\\".freeze
  LONGEST = 259

  # The longest path of a file in an archive, its top folder included.
  ROOM = LONGEST - PATH.size

  # Those of +paths+, of an archive's files, that are longer than ROOM.
  def self.too_long(paths) = paths.select { |path| path.size > ROOM }

  # Raises TooLong when one of +paths+, which the file +name+ brings to
  # Fledge's app, is too long.
  def self.check(name, paths)
    long = too_long(paths)
    return if long.empty?

    raise TooLong, "#{name} has paths over #{ROOM} characters in Fledge's app, so WinGet couldn't upgrade or remove Fledge (tasks/winget_folder.rb):\n" \
      "#{long.map { |path| "  #{path.size} #{path}" }.join("\n")}"
  end
end
