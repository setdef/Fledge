# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# What a C++ extension's use of the standard library gives: the words of
# a text counted in a std::map, the count of an absent word found by
# catching the std::out_of_range that std::map::at throws, and a std::invalid_argument
# that becomes Ruby's ArgumentError. It exits with the status its
# argument names.
require "census"

text = "the cat saw the hat"
counts = Census.tally(text).map { |word, count| "#{word} #{count}" }.join(", ")
puts "CppExtension counts #{counts}, finds #{Census.count_of(text, 'the')} of the and #{Census.count_of(text, 'dog').inspect} of dog"
begin
  Census.tally(" ")
rescue ArgumentError => e
  puts "CppExtension raises ArgumentError, #{e.message}, for a text of no words"
end
exit Integer(ARGV.fetch(0, "0"))
