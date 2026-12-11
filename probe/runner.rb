require_relative "common"
env = ENV.to_h.reject { |k, _| k.casecmp?("MSYS2_PATH") }
ruby = RbConfig.ruby
own = "#{RbConfig::CONFIG["prefix"]}/msys64"
puts "MSYS2_PATH: #{ENV["MSYS2_PATH"].inspect}; #{ruby}; #{own}: #{File.directory?(own)}; #{BARE}: #{File.directory?(BARE)}, with make: #{File.file?("#{BARE}/usr/bin/make.exe")}"
run(env, ruby, "-v"); run(env, ruby, "-S", "gem", "install", "--no-document", "bundler", "-v", "4.1.1", tail: 2)
head "the changed tests"
fixed = File.expand_path("../fixed", __dir__)
tests = "#{TEMP}/tests"; FileUtils.mkdir_p(tests)
File.write("#{tests}/Gemfile", %(source "https://rubygems.org"\ngem "fledge", path: #{fixed.dump}\ngem "minitest", "~> 6.0"\n))
run(env, "C:/Program Files/Git/cmd/git.exe", "-C", fixed, "log", "-1", "--format=%H %s")
run(env, ruby, "-S", "bundle", "_4.1.1_", "install", dir: tests, limit: 150, tail: 3)
_, ok = run(env, ruby, "-S", "bundle", "exec", ruby, "-I#{fixed}/test", "-I#{fixed}/lib", "-e", 'ARGV.each { |f| require f }; ARGV.clear', *%w[native_build_runtime_ruby_test native_build_msys2_test].map { |t| "#{fixed}/test/#{t}.rb" }, dir: tests, limit: 90, tail: 30)
RESULTS << "the changed tests | #{ok ? "PASS" : "FAIL"}"
build("setup-ruby, the fix", FIX, env, ruby, own)
build("setup-ruby, v0.19.2 as control", OLD, env, ruby, own)
