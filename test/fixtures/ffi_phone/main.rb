# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# The app that proves, on iOS, iPadOS, and Android, an extension linked
# with a library its Makefile built, and C calling Ruby: tally sums in
# libtally, and the C library's qsort sorts with a Ruby block as the
# comparison, through Fiddle, a callback libffi makes at run time. iOS
# lets no app write code into memory and run it, so there libffi makes
# each callback from a page of trampolines compiled into the app.
require "fiddle"
require "tally"

int = Fiddle::SIZEOF_INT
qsort = Fiddle::Function.new(Fiddle::Handle::DEFAULT["qsort"],
  [Fiddle::TYPE_VOIDP, Fiddle::TYPE_SIZE_T, Fiddle::TYPE_SIZE_T, Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOID)
compare = Fiddle::Closure::BlockCaller.new(Fiddle::TYPE_INT, [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP]) do |a, b|
  a[0, int].unpack1("i") <=> b[0, int].unpack1("i")
end
numbers = [3, 1, 2]
buffer = Fiddle::Pointer.malloc(int * numbers.size, Fiddle::RUBY_FREE)
buffer[0, int * numbers.size] = numbers.pack("i*")
qsort.call(buffer, numbers.size, int, compare)

puts "FfiPhone: tally #{Tally::VERSION} sums #{Tally.sum(numbers)}, and fiddle #{Fiddle::VERSION} sorts " \
  "#{buffer[0, int * numbers.size].unpack('i*').inspect} with a Ruby block, on #{RUBY_PLATFORM}"
