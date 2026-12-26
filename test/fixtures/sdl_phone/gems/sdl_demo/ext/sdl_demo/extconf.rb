# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# Links SDL3 into the extension. On a phone, fledge ios project
# and fledge android project run this once for each target, with that target's
# compiler in RbConfig, and passes it the options of
# bundle config build.sdl_demo, which name the folder
# sdl3/build.sh wrote: --with-sdl3-builds=DIR, holding a
# build of SDL3 for each target, in DIR/TARGET. The flags
# SDL's own sdl3.pc names are what the app links. On a
# desktop, pkg-config finds an SDL3 the computer has.
require "mkmf"

# The phone's target this extconf.rb compiles for, or nil on a
# desktop. Android's RbConfig says which. iOS's says what a Mac's
# does, so the compiler is asked, by the macros that Apple defines
# for each of its systems.
def phone_target
  case RbConfig::CONFIG.fetch("arch")
  when "aarch64-linux-android" then "arm64-v8a"
  when "x86_64-linux-android" then "x86_64"
  when /darwin/
    ios, simulator = %w[TARGET_OS_IOS TARGET_OS_SIMULATOR].map do |macro|
      egrep_cpp(/^yes$/, "#include <TargetConditionals.h>\n#if #{macro}\nyes\n#endif\n")
    end
    simulator ? "ios-arm64-simulator" : ("ios-arm64" if ios)
  end
end

# The link flags sdl3.pc in +lib+ names, in the form mkmf passes on: a
# static library by its path, and each framework as -framework NAME.
def sdl3_libs(lib, static:)
  text = File.read(File.join(lib, "pkgconfig", "sdl3.pc"))
  variables = {} # The .pc file's own variables, such as libdir=${prefix}/lib.
  expand = -> (value) { value.gsub(/\$\{(\w+)\}/) { variables.fetch(Regexp.last_match(1), "") } }
  text.scan(/^(\w+)=(.*)$/) { |name, value| variables[name] = expand.call(value) }
  libs = expand.call(text[/^Libs: (.*)$/, 1].to_s).split
  libs.map do |flag|
    case flag
    when /\A-Wl,-(weak_framework|framework),(\S+)\z/ then "-#{Regexp.last_match(1)} #{Regexp.last_match(2)}"
    when "-lSDL3" then static ? File.join(lib, "libSDL3.a") : flag
    when /\A-L/ then static ? nil : flag
    else flag
    end
  end.compact
end

target = phone_target
if target
  builds = with_config("sdl3-builds") or abort "sdl_demo needs --with-sdl3-builds=DIR, from bundle config build.sdl_demo"
  prefix = File.join(File.expand_path(builds), target)
  abort "#{prefix} holds no SDL3 build for #{target}; run sdl3/build.sh" unless File.directory?(prefix)

  $INCFLAGS << " -I#{File.join(prefix, 'include')}"
  libs = sdl3_libs(File.join(prefix, "lib"), static: target.start_with?("ios"))
  archives, flags = libs.partition { |flag| flag.end_with?(".a") }
  $LOCAL_LIBS << " #{archives.join(' ')}" unless archives.empty?
  $libs << " #{flags.join(' ')}"
else
  pkg_config("sdl3") or abort "sdl_demo needs SDL3, which pkg-config does not find"
end

have_header("SDL3/SDL.h") or abort "sdl_demo finds no SDL3/SDL.h"
have_func("SDL_Init", "SDL3/SDL.h") or abort "sdl_demo can't link SDL_Init"
create_makefile("sdl_demo/sdl_demo")
