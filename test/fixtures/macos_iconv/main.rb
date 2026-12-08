# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# Converts a word to ISO-8859-1 in transcode's extension, through the
# iconv of the Mac it runs on, and exits with the status its argument
# names, or 0.
require "transcode"

latin1 = Transcode.to_latin1("Geöffnet")
puts "transcode wrote Geöffnet as #{latin1.bytesize} bytes of ISO-8859-1 through macOS's iconv"
exit Integer(ARGV.fetch(0, "0"))
