require_relative "common"
OWN = ENV.fetch("RI_DEVKIT").tr("\\", "/")
RUBY = RbConfig.ruby
all = ENV.to_h
head "facts"
{ "bare" => BARE, "setup-ruby's" => OWN }.each do |name, root|
  puts "#{name} #{root} exists=#{File.directory?(root)}"
  %w[msys-2.0.dll make.exe sh.exe echo.exe rm.exe strace.exe].each { |f| p [f, File.size?("#{root}/usr/bin/#{f}")] }
  puts "clangarm64/bin: #{Dir.children("#{root}/clangarm64/bin").size rescue "none"}; clang: #{File.exist?("#{root}/clangarm64/bin/clang.exe")}"
  run(all, "#{root}/usr/bin/uname.exe", "-a") if File.directory?(root)
  dll = "#{root}/usr/bin/msys-2.0.dll"
  if File.exist?(dll)
    b = File.binread(dll); pe = b[0x3c, 4].unpack1("V"); puts "machine %04x" % b[pe + 4, 2].unpack1("v")
    require "digest"; puts Digest::SHA256.hexdigest(b)
  end
end
hello = project("hello")
head "install, as the check does"
run(all, RUBY, "-S", "gem", "install", "bundler", "-v", "4.1.1")
run(all, RUBY, "-S", "bundle", "_4.1.1_", "install", dir: hello, limit: 150)
p prefix: RbConfig::CONFIG["prefix"]
builds("setup-ruby", all, RUBY, hello)
