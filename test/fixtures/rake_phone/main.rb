# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# The app that proves a Rakefile's extensions on iOS, iPadOS, and
# Android: rakesum, whose Rakefile builds a C extension for each
# checksum, from which the line's numbers come.
require "rakesum"

puts "RakePhone: Adler-32 of hello is #{Rakesum.adler32('hello').to_s(16)} and Fletcher-16 is " \
  "#{Rakesum.fletcher16('hello').to_s(16)}, from rakesum's Rakefile, on #{RUBY_PLATFORM}"
