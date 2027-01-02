# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# Put this file beside an extconf.rb, which requires it with
# <tt>require_relative "phone"</tt> and then asks +phone+ what it compiles for.
require "mkmf"

# Whether the compiler has +macro+, one of Apple's, as 1.
def apple?(macro)
  egrep_cpp(/^yes$/, "#include <TargetConditionals.h>\n#if #{macro}\nyes\n#endif\n")
end

# The phone: <tt>"arm64-v8a"</tt> or <tt>"x86_64"</tt> for Android's two
# processors, <tt>"iphone"</tt>, or <tt>"simulator"</tt>. On a desktop, +nil+.
def phone
  case RbConfig::CONFIG["arch"]
  when "aarch64-linux-android" then "arm64-v8a"
  when "x86_64-linux-android" then "x86_64"
  when /darwin/
    if apple?("TARGET_OS_SIMULATOR") then "simulator"
    elsif apple?("TARGET_OS_IOS") then "iphone"
    end
  end
end
