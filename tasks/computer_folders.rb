# frozen_string_literal: true

# The folders of a computer whose paths a build could write into its files,
# each as a file may have it: as it is, with Windows' separator, and with
# that separator escaped.
#
# A folder's path can be short, such as /tmp, or a word of a project, such as
# the /fledge that a container mounts the checkout at. So a file has it only
# where it isn't part of a longer name or path: lib/fledge/cli.rb doesn't have
# the folder /fledge.
class ComputerFolders
  # What a folder's name can continue with. A path that follows one of these
  # is the end of a longer path, and one that one of these follows is part of
  # a longer name.
  NAME = "[\\w.~-]"

  # The options of a compiler and a linker that take a folder with nothing
  # between them.
  OPTION = "-[IL]"

  def initialize(folders)
    spellings = folders.flat_map { |folder| [folder, folder.tr("/", "\\"), folder.gsub("/", "\\\\\\\\")] }.uniq.map(&:b)
    @path = /(?:(?<!#{NAME})|(?<=#{OPTION}))#{Regexp.union(spellings)}(?!#{NAME})/n
  end

  # Whether +content+, a file's bytes, has the path of one of the folders.
  def in?(content) = @path.match?(content)
end
