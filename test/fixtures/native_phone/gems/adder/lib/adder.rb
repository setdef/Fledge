# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# As Bundler's bundle gem --ext=c wrote it from Bundler
# 2.2.0 to 4.0.0: the extension by its path beside this
# file, where a desktop's RubyGems copies the file it
# compiles. On a phone a link there leads to the file:
# Android's native library, or iOS's framework, which
# Ruby loads.
require_relative "adder/adder"
