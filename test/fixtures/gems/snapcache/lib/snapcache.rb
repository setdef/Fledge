# frozen_string_literal: true

require "fileutils"

# Writes its cache folder beside this file, as gems that cache compiled or
# generated code do, and runs without the cache where it can't.
module Snapcache
  VERSION = "1.0.0"

  FOLDER = File.join(__dir__, "snapcache-cache")

  # Whether the cache was written when this file was required.
  def self.cached? = @cached

  def self.write_cache
    FileUtils.mkdir_p(FOLDER)
    File.write(File.join(FOLDER, "warm"), VERSION)
    true
  rescue SystemCallError
    false
  end

  @cached = write_cache
end
