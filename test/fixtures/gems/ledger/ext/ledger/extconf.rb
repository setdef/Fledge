# frozen_string_literal: true

require "mkmf"
require "cookbook"

abacus = File.expand_path("../../vendor/abacus", __dir__)
$INCFLAGS << " -I#{abacus.quote}"
$LOCAL_LIBS << " " << Cookbook.objects(Dir.glob(File.join(abacus, "*.c")), into: "abacus").map(&:quote).join(" ")
create_makefile("ledger/ledger_native")
