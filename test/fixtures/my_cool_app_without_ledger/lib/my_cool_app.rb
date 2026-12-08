# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

require "phrasebook"
require_relative "my_cool_app/version"

# test/fixtures/my_cool_app without ledger: its greeting goes through
# phrasebook alone.
module MyCoolApp
  # The line the app prints, naming the gem it went through.
  def self.greeting
    Phrasebook.say("%{app} says %{greeting} through %{phrasebook}", app: "MyCoolApp #{VERSION}",
      phrasebook: "phrasebook #{Phrasebook::VERSION}")
  end
end
