# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

require "phrasebook"
require_relative "mobile_app/version"

# The gem-shaped app Fledge's CI ships to phones: its gemspec
# names an executable, exe/mobile_app, and phrasebook, which needs
# glossary, both pure Ruby, so a phone's project ships them as they are,
# set up by Bundler as bundle exec would set them up.
#
# Its greeting goes through both: phrasebook fills it in, with the word
# glossary gives it. CI checks the line it prints exactly, from the
# system log of the iOS Simulator and Android emulators, so it prints
# only when Bundler and both gems load and work there.
module MobileApp
  # The line the app prints, naming the gems it went through.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   MobileApp.greeting
  #   # => "MobileApp 1.2.3 says hello through phrasebook 1.0.0 and glossary 1.0.0, set up by Bundler"
  #--
  # SPDX-SnippetEnd
  #++
  def self.greeting
    Phrasebook.say("%{app} says %{greeting} through %{phrasebook} and %{glossary}, set up by %{bundler}",
      app: "MobileApp #{VERSION}", phrasebook: "phrasebook #{Phrasebook::VERSION}",
      glossary: "glossary #{Gem.loaded_specs.fetch('glossary').version}", bundler: defined?(Bundler) ? "Bundler" : "nothing")
  end
end
