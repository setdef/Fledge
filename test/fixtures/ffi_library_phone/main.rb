# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# The app that proves, on iOS and Android, a gem whose Rakefile links a
# library of C for its Ruby to open by its path: glaze asks its library,
# through Fiddle, the temperature of a cone 6 glaze, and kiln, whose C
# extension named the library's folder for the Rakefile, names it again
# for the phone.
require "glaze"

puts "FfiLibraryPhone: glaze #{Glaze::VERSION} fires cone 6 at #{Glaze.celsius(6)} degrees from " \
  "#{Glaze::PATH.split('/').last(2).join('/')}, on #{RUBY_PLATFORM}"
