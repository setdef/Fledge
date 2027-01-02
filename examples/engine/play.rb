# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# play.rb of the engine's project. Run it as:
#   Play /path/to/game
# The game runs from its folder, on the engine's Ruby, with the engine's gems.
game = ARGV.first or abort "usage: Play GAME"
exec(RbConfig.ruby, "main.rb", chdir: game)
