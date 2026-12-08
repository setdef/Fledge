# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

require "ledger"
require "phrasebook"
require_relative "my_cool_app/version"

# The gem-shaped app Fledge's CI ships to every platform: its
# gemspec names an executable, exe/my_cool_app, and two gems. phrasebook
# is pure Ruby and needs glossary; ledger is a C extension, which links a
# C library it carries, abacus, and which each platform's app carries
# compiled for that platform.
#
# Its greeting goes through both: phrasebook fills it in, with the
# version of abacus that ledger's extension gives. installed.yml's
# delivery checks the line it prints exactly, so it prints only when both gems load and work
# on the platform the app runs on.
module MyCoolApp
  # The line the app prints, naming the gems it went through.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   MyCoolApp.greeting
  #   # => "MyCoolApp 0.1.0 says hello through phrasebook 1.0.0 and ledger 1.0.0 (abacus 1.2.3)"
  #--
  # SPDX-SnippetEnd
  #++
  def self.greeting
    Phrasebook.say("%{app} says %{greeting} through %{phrasebook} and %{ledger}", app: "MyCoolApp #{VERSION}",
      phrasebook: "phrasebook #{Phrasebook::VERSION}", ledger: "ledger #{Ledger::VERSION} (abacus #{Ledger::ABACUS_VERSION})")
  end
end
