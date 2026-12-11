# frozen_string_literal: true

# Runs exe/fledge with Fledge::WindowsResources.apply writing nothing,
# for a test of what fledge build does that has nothing to do with a
# Windows program's version information and icon: the build then needs no
# runtime's tools/rcedit.exe, which only a runtime Fledge built holds.
# The stand-in is at this module because rcedit.exe itself can only be a
# PE file, the one kind of program Windows runs. A test of what rcedit
# writes uses the real one (FakeRuntime.windows).
#
# It is a script rather than a file for ruby -r, since a -r file runs
# before the RUBYOPT that bundle exec sets, and loading Fledge there
# activates a default gem that Bundler then refuses.
require "fledge"

module WithoutRcedit
  # Writes nothing into +program+, whatever its identity is.
  def apply(_program, identity:, tools:)
    nil
  end
end

Fledge::WindowsResources.singleton_class.prepend(WithoutRcedit)
load File.expand_path("../../exe/fledge", __dir__)
