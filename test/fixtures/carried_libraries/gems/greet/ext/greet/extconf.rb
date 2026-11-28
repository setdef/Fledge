# frozen_string_literal: true

require "mkmf"
unless have_header("greet.h") && have_library("greet", "greet_hello")
  abort "greet needs libgreet: put its folders on CPATH and LIBRARY_PATH, as test/integration/carried_libraries_test.rb does"
end
create_makefile("greet/greet")
