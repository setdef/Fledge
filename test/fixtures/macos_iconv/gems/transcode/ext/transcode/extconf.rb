# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

require "mkmf"

# macOS's iconv lives in /usr/lib/libiconv.2.dylib, apart from its C
# library, so the extension links it by name, as nokogiri's extconf.rb
# links it on a Mac when it builds from source.
abort "transcode needs iconv" unless have_header("iconv.h") && have_library("iconv", "iconv_open", "iconv.h")

create_makefile("transcode/transcode")
