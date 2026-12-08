# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

require "mkmf"

# The extension imports MSVCP140.dll by name, as a DLL Visual Studio
# built does, through an import library dlltool writes from msvcp140.def.
dlltool = find_executable("dlltool") or abort "no dlltool to write MSVCP140.dll's import library with"
abort "dlltool could not write MSVCP140.dll's import library" unless
  system(dlltool, "-d", File.join(__dir__, "msvcp140.def"), "-l", "libmsvcp140_import.a")
$LOCAL_LIBS << " libmsvcp140_import.a"
create_makefile "msvc_clock"
