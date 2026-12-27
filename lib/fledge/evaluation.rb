# frozen_string_literal: true

require "bundler"

module Fledge
  # Runs a developer's Gemfile or gemspec in Fledge's process as Bundler
  # would, and leaves the process as it was: what it prints stays out of
  # standard output, which <tt>fledge build</tt> keeps for the paths it
  # prints (to_stderr), and Bundler's root is the project only while the
  # block runs (at_project).
  #
  # A Gemfile and a gemspec are Ruby, and Fledge evaluates them in its
  # own process, as <tt>bundle install</tt> does. A +puts+ in one, or a program
  # it starts with +system+, would write among the paths a wrapper reads from
  # standard output. So the evaluation runs with file descriptor 1 pointed at
  # descriptor 2, which a child process inherits too.
  #
  # Use it around each evaluation of the developer's code in
  # <tt>fledge build</tt>'s process.
  module Evaluation
    # The value of the block, which runs with standard output going to
    # standard error. Standard output is restored when the block ends,
    # however it ends.
    def self.to_stderr
      STDOUT.flush
      saved = STDOUT.dup
      begin
        STDOUT.reopen(STDERR)
        yield
      ensure
        STDOUT.flush
        STDOUT.reopen(saved)
        saved.close
      end
    end

    # The value of the block, which runs with Bundler's root at the
    # project of +gemfile+, the path of its Gemfile, as BUNDLE_GEMFILE
    # puts it for bundle commands, and with the lockfile beside it, not the
    # one that BUNDLE_LOCKFILE gives, which is that of the bundle Fledge
    # runs in. Bundler goes back to where it was when
    # the block ends, however it ends. Bundler finds a lockfile's path
    # gems from its root (Bundler::Source::Path#root), which in Fledge's
    # process is wherever Fledge runs: often Fledge's own bundle, and with
    # no Gemfile there, nowhere (Bundler::GemfileNotFound).
    def self.at_project(gemfile)
      saved = { "BUNDLE_GEMFILE" => nil, "BUNDLE_LOCKFILE" => nil }.merge(ENV.slice("BUNDLE_GEMFILE", "BUNDLE_LOCKFILE"))
      ENV.update("BUNDLE_GEMFILE" => gemfile, "BUNDLE_LOCKFILE" => nil)
      Bundler.reset_settings_and_root!
      yield
    ensure
      ENV.update(saved)
      Bundler.reset_settings_and_root!
    end
  end
end
