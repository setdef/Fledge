# frozen_string_literal: true

require "yaml"

# The files that pin what Fledge takes from outside the repository, by
# version and SHA-256, which the pin watch reads and the pin move rewrites
# as one mapping (tasks/pin_watch.rb, tasks/pin_move.rb): each top-level
# key is one file's alone.
#
# runtime/sources.yml pins every runtime's inputs, and RuntimeBuilder::Key
# reads it whole, so any move there builds every runtime again.
# .config/ci-pins.yml pins what only CI's checks run, so that its moves
# build none. A key that read only part of runtime/sources.yml would change
# what every runtime's key covers, for tools no runtime holds.
#
# lib/fledge/rcodesign.yml pins the program fledge build downloads to seal
# a Mac app. It is in lib/, so that it ships in the gem, since fledge build
# reads it. lib/fledge/llvm_mingw.yml is there for the same reason, and pins
# the compiler that makes a gem's extension for Windows elsewhere, and
# lib/fledge/linux_system_files.yml the system's files that one for Linux is
# compiled against.
module Pins
  # The files, runtime/sources.yml first.
  FILES = %w[runtime/sources.yml .config/ci-pins.yml lib/fledge/rcodesign.yml lib/fledge/llvm_mingw.yml lib/fledge/linux_system_files.yml].freeze

  # Every pin of the checkout at +root+, as one mapping, from each of
  # FILES the checkout has. Raises ArgumentError when two files pin one
  # key.
  def self.load(root)
    present(root).map { |path| YAML.safe_load_file(File.join(root, path)) }.reduce({}) do |all, more|
      clash = all.keys & more.keys
      raise ArgumentError, "#{clash.join(', ')} is pinned in two of #{FILES.join(', ')}" unless clash.empty?

      all.merge(more)
    end
  end

  # The file of FILES, in the checkout at +root+, whose top-level key is
  # +key+, or runtime/sources.yml when none has it.
  def self.file_of(root, key)
    present(root).find { |path| YAML.safe_load_file(File.join(root, path)).key?(key) } || FILES.first
  end

  # Each of FILES that the checkout at +root+ has, in order.
  def self.present(root)
    FILES.select { |path| File.file?(File.join(root, path)) }
  end
end
