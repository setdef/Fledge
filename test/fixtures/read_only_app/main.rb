# frozen_string_literal: true

# Requires a gem that writes a cache beside its own code when it can, and
# says whether it could. It prints the same line from a read-only folder
# under ruby main.rb and as a built app, which is installed where its
# folder is read-only. Pass a number to exit with it, as examples/hello does.
require "snapcache"

puts "snapcache #{Snapcache::VERSION} ran #{Snapcache.cached? ? 'with' : 'without'} its cache"
exit Integer(ARGV.fetch(0, "0"))
