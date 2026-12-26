# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# A C gem, tally, whose build compiles the C library the gem carries, and a
# C++ gem, census, which counts in a std::map and catches the exception
# std::map::at throws. CI has fledge build compile both on another system
# than the app's, and runs the app on the app's system (tasks/cross_gems.rb).
require "census"
require "tally"

counts = Census.tally("to be or not to be").map { |word, count| "#{word} #{count}" }.join(", ")
puts "tally sums #{Tally.sum([1, 2, 3])}; census counts #{counts}, and #{Census.count_of('to be', 'or').inspect} of or"
