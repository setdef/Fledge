# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# The app that shows a phone's CMake toolchain files at
# work, on iOS, iPadOS, and Android: a gem whose
# extconf.rb builds a C++ library with CMake, linked
# into the C extension over it. On Android the app takes
# its host from that gem, as from a framework's, and the
# host loads the native libraries a host may name
# (gems/tally/phone/android).
# The library says which system CMake configured it for
# and which processor its compiler aimed at, so the
# line CI's phone checks read from the system log
# shows that CMake cross-compiled it for the phone.
require "tally"

puts "CmakePhone totals #{Tally.sum([1, 2, 3, 4])} in C++ that #{Tally.built_for}, on #{RUBY_PLATFORM}"
