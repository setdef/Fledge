# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

Gem::Specification.new do |spec|
  spec.name = "transcode"
  spec.version = "1.0.0"
  spec.authors = ["Fledge"]
  spec.summary = "A C extension that links macOS's own iconv, for Fledge's tests"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = ["ext/transcode/extconf.rb", "ext/transcode/transcode.c", "lib/transcode.rb"]
  spec.extensions = ["ext/transcode/extconf.rb"]
end
