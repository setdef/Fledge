/*
 * SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
 * SPDX-License-Identifier: MIT
 */

/*
 * The Bundler that sets up an app with a Gemfile, and the environment
 * the app runs in, on every operating system.
 *
 * Under bundle exec, a program's ENV is the person's, with Bundler's
 * own settings over it: BUNDLE_GEMFILE, GEM_HOME, PATH with the bundle's
 * bin folder first, RUBYOPT with -r.../bundler/setup before the
 * person's own RUBYOPT, and BUNDLER_ORIG_* recording what each was
 * before (bundler/shared_helpers.rb, set_bundle_environment, and
 * bundler/environment_preserver.rb, at Bundler 4.0.20). And
 * Bundler.original_env, which Bundler.with_original_env and
 * with_unbundled_env start from, is the person's environment, so a
 * Bundler app that starts a person's own tools, such as bundle exec
 * rspec in the person's project, starts them as the person would.
 *
 * The launcher has Bundler set up the app's gems while the person's
 * Ruby settings are still set aside, so they cannot change which gems
 * load (unix.c and windows.c, setup_bundler). Then it hands Ruby what it
 * set aside, and the code below, run once, rebuilds the environment as
 * bundle exec would have built it from the person's: it records the
 * person's environment as the one Bundler started from, lets Bundler's
 * own EnvironmentPreserver and set_bundle_environment compose Bundler's
 * settings over the person's, and keeps the values that name the app's
 * own bundle (its Gemfile, its lockfile, and the runtime's gem folder as
 * GEM_HOME) as the protected setup found them. RubyGems' paths were
 * fixed before (pin_rubygems), and Bundler's settings were read then, so
 * nothing here changes which gems the app loads.
 *
 * Bundler composes PATH over the PATH it recorded, which finds the
 * app's Ruby first, as a developer's shell finds theirs: the launcher
 * put Ruby's bin folder there before Bundler loaded
 * (fledge_ruby_on_path_code, below). So the bundle's commands, and the
 * ruby they run, are the app's, and Bundler.original_env, and every
 * program the app starts inside Bundler.with_original_env or
 * with_unbundled_env, finds the app's Ruby first too, as under bundle
 * exec they find the developer's.
 *
 * On Windows, whose variable names ignore case, a person may spell one
 * of Bundler's otherwise, as bundle_gemfile, or as Windows spells PATH,
 * Path. Ruby's ENV writes there keep a variable's existing name
 * (hash.c, ruby_setenv, through _wputenv_s), so under bundle exec the
 * program's ENV keeps the person's spelling, while Bundler's
 * EnvironmentPreserver looks its keys up in a Hash, by Bundler's
 * spelling (environment_preserver.rb, backup and restore), records
 * BUNDLER_ORIG_BUNDLE_GEMFILE as intentionally nil, and gives the
 * program's Bundler.original_env the value its ENV holds under the
 * person's name. The launcher, which removed the person's variables
 * before Ruby booted, wrote BUNDLE_GEMFILE in Bundler's spelling, so the
 * writes above keep that one. So, on Windows, the code then gives each
 * variable it set aside its person's spelling back, and makes
 * Bundler.original_env from the ENV it composed, as the program's
 * Bundler under bundle exec makes it from the ENV it starts with
 * (bundler.rb, ORIGINAL_ENV). Elsewhere names are exact, and both are
 * what the code already has.
 *
 * All but BUNDLE_GEMFILE and BUNDLE_LOCKFILE, which name the app's own
 * Gemfile and lockfile and keep Bundler's spelling. Bundler's settings
 * read ENV by Bundler's spelling alone (settings.rb, Settings#initialize,
 * at Bundler 4.0.20), and Bundler.setup takes the Gemfile from them
 * (bundler.rb, configure_custom_gemfile), so with the person's spelling
 * a Ruby the app starts with bundler/setup in RUBYOPT would set up the
 * Gemfile the person's own .bundle/config names: the person's Ruby
 * reaching the app.
 *
 * The variables travel as hexadecimal inside the code itself, so the
 * launcher needs no Ruby function but rb_eval_string_protect, and the
 * code leaves no global, constant, or loaded feature behind.
 *
 * This code, and the rest of this file's, runs before every app's
 * program, in whatever locale the person has, and a name or value of
 * theirs may be outside ASCII, such as a folder named José. Ruby gives
 * ENV's strings the locale's encoding, except that under the C locale
 * one outside ASCII is BINARY (hash.c, env_str_encode, at Ruby
 * 4.1.0-preview2), while RbConfig's paths are UTF-8; and String#split
 * and Regexp#match raise on a string that is not valid in its encoding,
 * as Array#join does on two encodings it cannot mix. A name or a path is
 * bytes to the system, so the code splits, matches, and joins bytes, and
 * gives each variable it hands back the encoding ENV gives the same
 * bytes, so the program sees the strings ruby would have given it.
 */

#include "launcher.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/*
 * The app's Ruby first on PATH. A developer runs ruby main.rb, or bundle
 * exec, from a shell whose PATH found that ruby, in its bin folder,
 * beside the commands gem install writes for its gems; bundle exec puts
 * the bundle's bin folder before it (shared_helpers.rb, set_path, at
 * Bundler 4.0.20). So under either, system("rake") runs the Ruby's own
 * rake, or the bundle's, and a gem's command that finds no ruby beside
 * it runs the ruby PATH finds (rubygems/installer.rb,
 * bash_prolog_script and windows_stub_script, at Ruby 4.1.0-preview1).
 * The person who runs an app has no Ruby on PATH, or one of their own,
 * which would then run in the app's place. So the code puts Ruby's bin
 * folder, which holds Ruby and the gems' commands, first on PATH, unless
 * it is first already, as in a Ruby the app restarts. The launcher runs
 * it for every app before Bundler loads, so the PATH Bundler records as
 * the one it started from has it too.
 */
const char fledge_ruby_on_path_code[] =
    "bindir = RbConfig::CONFIG[\"bindir\"].b\n"
    "paths = ENV.fetch(\"PATH\", \"\").b.split(File::PATH_SEPARATOR)\n"
    "ENV[\"PATH\"] = [bindir, *paths].join(File::PATH_SEPARATOR) unless paths.first == bindir\n"
    "nil\n";

static const char code_before_variables[] =
    "encoding = Gem.win_platform? ? Encoding::UTF_8 : Encoding.find(\"locale\")\n"
    "set_aside = [\"";
static const char code_after_variables[] =
    "\"].pack(\"H*\").split(\"\\0\").to_h do |entry|\n"
    "  entry.split(\"=\", 2).map do |text|\n"
    "    encoding == Encoding::US_ASCII && !text.ascii_only? ? text : text.force_encoding(encoding)\n"
    "  end\n"
    "end\n"
    "bundled = ENV.to_hash\n"
    "booted = Bundler::ORIGINAL_ENV.dup\n"
    "preserver = Bundler::EnvironmentPreserver.new(booted.merge(set_aside), "
    "Bundler::EnvironmentPreserver::BUNDLER_KEYS)\n"
    "Bundler::ORIGINAL_ENV.replace(preserver.restore)\n"
    "ENV.replace(preserver.backup)\n"
    "ENV.update(bundled.slice(\"BUNDLE_GEMFILE\", \"BUNDLE_LOCKFILE\"))\n"
    "Bundler::SharedHelpers.set_bundle_environment\n"
    "ENV.update(bundled.slice(\"GEM_HOME\", \"GEM_PATH\"))\n"
    "Bundler.load.send(:setup_manpath) unless bundled[\"MANPATH\"] == booted[\"MANPATH\"]\n"
    "if Gem.win_platform?\n"
    "  set_aside.each_key do |name|\n"
    "    next if %w[BUNDLE_GEMFILE BUNDLE_LOCKFILE].any? { |own| own.casecmp?(name) }\n"
    "    spelled = ENV.keys.find { |key| key.casecmp?(name) }\n"
    "    ENV[name] = ENV.delete(spelled) if spelled && spelled != name\n"
    "  end\n"
    "  Bundler::ORIGINAL_ENV.replace(Bundler::EnvironmentPreserver.new(ENV.to_hash, "
    "Bundler::EnvironmentPreserver::BUNDLER_KEYS).restore)\n"
    "end\n"
    "nil\n";

/*
 * Which Bundler sets the app up. bundle exec runs the Bundler the
 * lockfile's BUNDLED WITH names, which bundle install installed, in
 * place of Ruby's own (bundler/self_manager.rb, lines 70 to 96, at
 * Bundler 4.0.20), and hands its program RUBYLIB with that Bundler's lib
 * first and RUBYOPT with -r and the path of its bundler/setup
 * (shared_helpers.rb, set_rubylib and set_rubyopt). fledge build
 * installs that Bundler in the runtime's gem folder, where RubyGems'
 * paths, which pin_rubygems fixed, find it as Gem.dir, and fledge.cfg
 * names its version. The runtime's own Bundler is in Ruby's
 * library, where RUBYLIB adds nothing. Either is required by its path:
 * by name, RubyGems would activate the bundler gem first, loading what
 * bundle exec does not. bundler/setup prints its own message and exits
 * when standard output is a terminal; otherwise it raises, and the code
 * leaves the error to the launcher, which has Ruby report it as it
 * reports any error a program leaves unrescued and ends with Ruby's
 * status for it, as the -rbundler/setup of bundle exec's RUBYOPT does
 * (setup_bundler in unix.c and windows.c, fledge_ruby.c on a phone).
 *
 * Bundler takes the app's settings from the environment while it sets
 * the app up, not from a file. Bundler reads a settings file with
 * RubyGems' YAML serializer (Bundler::Settings#load_config and
 * #serializer_class, settings.rb lines 800 to 833, at Bundler 4.0.20),
 * which defines a hollow Psych module of its own when Psych is not
 * loaded (rubygems/yaml_serializer.rb, lines 7 to 15, at Ruby
 * 4.1.0-preview1), so an app that read its .bundle/config would have
 * defined?(Psych) true where bundle exec in a project with no settings
 * file has it false, and a library that tests for Psych would take the
 * wrong path. Bundler reads no file that is missing (load_config, line
 * 802), and keeps the BUNDLE_ variables it found when its settings were
 * made (Settings#initialize, lines 107 to 120). So the code reads the
 * settings fledge build wrote into the app's .bundle/config, lines of
 * NAME: "VALUE" (Fledge::Bundle#app_files), from BUNDLE_USER_CONFIG, or
 * on a phone beside BUNDLE_GEMFILE, puts each in ENV, points
 * BUNDLE_APP_CONFIG and BUNDLE_USER_CONFIG at a folder that holds
 * nothing, and takes them all out of ENV once Bundler has set up the
 * app. The file stays in the app for whatever makes Bundler's settings
 * again later, a Ruby the app starts with bundler/setup or Bundler.reset!.
 *
 * The bundle is frozen only while Bundler sets the app up. Frozen,
 * Bundler takes the lockfile's resolution as it is, refuses a Gemfile
 * that moved past it, and never touches or rewrites it, so the app
 * starts in a folder the person cannot write (Definition#resolve,
 * #ensure_equivalent_gemfile_and_lockfile, and #write_lock,
 * definition.rb lines 342 to 345, 475 to 476, and 401 to 426, at
 * Bundler 4.0.20). Under bundle exec, in a developer's project with no
 * such setting, the program's Bundler.frozen_bundle? and
 * Bundler.settings[:frozen] are nil. So once Bundler has set the app
 * up, the code makes Bundler's settings again without BUNDLE_FROZEN,
 * while the settings files are still the ones that hold nothing:
 * Bundler.setup and Bundler.require then return the setup already done
 * (bundler.rb, line 157), and whatever makes the settings again, as
 * Bundler.reset! does, reads the app's .bundle/config, frozen.
 * Bundler.settings.temporary would not last the setup, which makes the
 * settings again itself whenever BUNDLE_GEMFILE is set
 * (configure_custom_gemfile, bundler.rb lines 590 to 597).
 */
#define RUNTIME_BUNDLER "RbConfig::CONFIG['rubylibdir']"
#define LOCKED_BUNDLER "File.join(Gem.dir, 'gems', 'bundler-%s', 'lib')"
#define SETUP_BEFORE                                                                                                   \
    "settings = ENV['BUNDLE_USER_CONFIG'] || File.join(File.dirname(ENV.fetch('BUNDLE_GEMFILE')), '.bundle', "         \
    "'config')\n"                                                                                                      \
    "none = File.join(File.dirname(settings), 'none')\n"                                                               \
    "fledge = File.foreach(settings, mode: 'rb').filter_map { |line| line.match(/\\A(BUNDLE_[A-Z0-9_]+): "             \
    "\"(.*)\"\\r?$/)&.captures }"                                                                                      \
    ".to_h.merge('BUNDLE_APP_CONFIG' => none, 'BUNDLE_USER_CONFIG' => none)\n"                                         \
    "ENV.update(fledge)\n"                                                                                             \
    "begin\n  require File.join("
#define SETUP_AFTER                                                                                                    \
    ", 'bundler/setup')\n  ENV.delete('BUNDLE_FROZEN')\n  Bundler.reset_settings_and_root!\n  Bundler.settings\n"      \
    "ensure\n  fledge.each_key { |name| ENV.delete(name) }\nend\n"

int
fledge_bundler_code(char *code, size_t size, const char *version, int setup)
{
    int length;

    if (version == NULL && !setup) {
        length = snprintf(code, size, "require File.join(" RUNTIME_BUNDLER ", 'bundler')");
    } else if (version == NULL) {
        length = snprintf(code, size, SETUP_BEFORE RUNTIME_BUNDLER SETUP_AFTER);
    } else if (!setup) {
        length = snprintf(code, size,
                          "$LOAD_PATH.unshift(" LOCKED_BUNDLER ")\nrequire File.join(" LOCKED_BUNDLER ", 'bundler')",
                          version, version);
    } else {
        length = snprintf(code, size, SETUP_BEFORE LOCKED_BUNDLER SETUP_AFTER, version);
    }
    return length < 0 || (size_t)length >= size ? -1 : 0;
}

char *
fledge_bundle_environment_code(const char *variables, size_t length)
{
    static const char digits[] = "0123456789abcdef";
    size_t fixed = sizeof code_before_variables - 1 + sizeof code_after_variables;

    if (length > (SIZE_MAX - fixed) / 2) return NULL;

    char *code = malloc(fixed + 2 * length);
    if (code == NULL) return NULL;

    char *next = code;
    memcpy(next, code_before_variables, sizeof code_before_variables - 1);
    next += sizeof code_before_variables - 1;
    for (size_t index = 0; index < length; index++) {
        unsigned char byte = (unsigned char)variables[index];
        *next++ = digits[byte >> 4];
        *next++ = digits[byte & 0xF];
    }
    memcpy(next, code_after_variables, sizeof code_after_variables);
    return code;
}
