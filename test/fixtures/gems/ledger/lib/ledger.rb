# frozen_string_literal: true

require "ledger/ledger_native"

# A C extension's module, whose ABACUS_VERSION comes from the C library
# the gem carries.
module Ledger
  VERSION = "1.0.0"
end
