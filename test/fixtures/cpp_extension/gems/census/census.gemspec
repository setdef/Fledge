# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

Gem::Specification.new do |spec|
  spec.name = "census"
  spec.version = "1.0.0"
  spec.authors = ["Kerrick Long"]
  spec.summary = "A C++ extension that counts words in a std::map and reports its exceptions as Ruby's"
  spec.license = "MIT-0"
  spec.files = ["lib/census.rb", "ext/census/extconf.rb", "ext/census/census.cc"]
  spec.extensions = ["ext/census/extconf.rb"]
end
