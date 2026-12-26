# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/parity"
require "open3"

# The parity check's probe (test/fixtures/parity) run as ruby main.rb
# runs it, under this Ruby: each run is a Ruby of its own that loads
# what the probe reports on. test/parity_test.rb covers how the check
# reads and compares the reports.
class ParityProbeTest < Minitest::Test
  # Runs the probe under this Ruby, outside the bundle, as ruby main.rb.
  def probe(*argv, env: {})
    run = -> { Open3.capture3(env, RbConfig.ruby, File.join(Parity::PROBE, "main.rb"), *argv) }
    defined?(Bundler) ? Bundler.with_unbundled_env(&run) : run.call
  end

  # Runs the probe under this Ruby with Bundler set up for +gemfile+, a
  # Gemfile of no gems, as bundle exec ruby main.rb would, and returns
  # what it printed.
  def bundled_probe(gemfile, *argv)
    out, err, status = Bundler.with_unbundled_env do
      Open3.capture3({ "BUNDLE_GEMFILE" => gemfile }, RbConfig.ruby, "-rbundler/setup", File.join(Parity::PROBE, "main.rb"), *argv)
    end
    assert_predicate status, :success?, err
    out
  end

  def test_the_probe_runs_under_this_ruby_and_reports_every_fact
    out, err, status = probe("a b")

    assert_predicate status, :success?, err
    facts = Parity::Reports.report(out)
    assert_equal ["a b"], facts.fetch("ARGV")
    assert_equal "42", facts.fetch("RbConfig.ruby runs")
    assert_equal "loads", facts.fetch("requireable").fetch("csv")
    assert_equal "found", facts.fetch("requireable").fetch("debug")
    assert_equal [false, false], [facts.fetch("$stdout writes through"), facts.fetch("$stdout.sync")], "a pipe buffers"
    assert_equal ["FLEDGE-PARITY-SHA256 #{Digest::SHA256.hexdigest(out[/^FLEDGE-PARITY (.*)$/, 1])}"], out.lines.grep(/\AFLEDGE-PARITY-SHA256 /).map(&:chomp),
      "the line after the report, which a phone's check reads it whole by"
    %w[$0 $LOAD_PATH $LOADED_FEATURES Gem.path ENV child\ ENV Encoding.default_external RUBY_DESCRIPTION].each do |fact|
      assert facts.key?(fact), fact
    end
  end

  # A windowed app has no terminal, so the windowed check
  # (Parity::Windowed) asks the probe for its report in a file: the
  # report it would print, and nothing on its standard output.
  def test_the_probe_writes_its_report_to_the_file_it_is_given
    Dir.mktmpdir do |folder|
      path = File.join(folder, "report")
      out, err, status = probe("report", path)

      assert_predicate status, :success?, err
      assert_empty out.delete("\n"), "only the newline that learns whether $stdout writes through"
      facts = Parity::Reports.report(File.read(path))
      assert_equal ["report", path], facts.fetch("ARGV")
      assert_equal "42", facts.fetch("RbConfig.ruby runs")
      assert_equal [path], Dir.children(folder).map { |name| File.join(folder, name) }, "the partial file is moved into place"
    end
  end

  # A Process::Status, as far as the probe reads one.
  Status = Data.define(:to_i)

  # The probe's methods, loaded as its gem-path command, which only prints.
  def probe_methods
    methods = Module.new
    arguments = ARGV.dup
    ARGV.replace(["gem-path"])
    capture_io { load File.join(Parity::PROBE, "main.rb"), methods }
    Object.new.extend(methods)
  ensure
    ARGV.replace(arguments)
  end

  def test_only_windows_ctrl_c_exit_loses_a_child
    probe = probe_methods

    assert probe.__send__(:lost?, Status.new(80_386), windows: true)
    refute probe.__send__(:lost?, Status.new(80_386), windows: false)
    # An access violation, as Ruby reports it, and exit statuses 1 and 0.
    [1291, 256, 0].each { |to_i| refute probe.__send__(:lost?, Status.new(to_i), windows: true), to_i }
  end

  def test_the_probe_reports_a_lost_child_in_place_of_what_it_answered
    lost = Parity::Reports::LOST_CHILD
    probe = probe_methods
    def probe.lost?(_status) = true

    assert_equal lost, probe.__send__(:child_ruby, "print 1")
    assert_equal lost, probe.__send__(:popen_says, RbConfig.ruby, "-e", "print 1")
    assert_equal lost, probe.__send__(:system_says, RbConfig.ruby, "-e", "print 1")
    assert_equal lost, probe.__send__(:same_in_child, probe.__send__(:child_ruby, "print 1"), "1")
  end

  def test_the_probe_reports_what_a_child_answered
    probe = probe_methods

    assert_equal "1", probe.__send__(:child_ruby, "print 1")
    assert_equal ["1", true], probe.__send__(:popen_says, RbConfig.ruby, "-e", "print 1")
    assert_equal ["1", true], probe.__send__(:system_says, RbConfig.ruby, "-e", "print 1")
    assert_equal ["", false], probe.__send__(:popen_says, RbConfig.ruby, "-e", "exit 3")
    assert probe.__send__(:same_in_child, "1", "1")
  end

  # rv-ruby's openssl.rb names the CA certificates it carries in ENV as
  # openssl loads, and so do the phones' (RuntimeBuilder::Certificates),
  # so the probe reports what require "openssl" adds to ENV, here from
  # an openssl.rb that stands in for one.
  def test_the_probe_reports_what_requiring_openssl_adds_to_env
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "openssl.rb"), "ENV['FLEDGE_PROBE_CERTIFICATES'] = 'named'\n")
      out, err, status = probe(env: { "RUBYLIB" => dir })

      assert_predicate status, :success?, err
      facts = Parity::Reports.report(out)
      assert_equal({ "FLEDGE_PROBE_CERTIFICATES" => "named" }, facts.fetch("ENV from require 'openssl'"))
      refute facts.fetch("ENV").key?("FLEDGE_PROBE_CERTIFICATES")
    end
  end

  # In a C locale an argument outside ASCII is a US-ASCII string with
  # bytes outside it; the probe still reports. Windows has no C locale:
  # Ruby takes its locale from the console's code page, never from
  # LC_ALL (localeinit.c, lines 48 to 51, at Ruby 4.1.0-preview1), and
  # the parity check runs the probe under code page 437 there instead.
  def test_the_probe_reports_in_a_c_locale
    skip "Windows has no C locale: Ruby's locale follows the console's code page" if Gem.win_platform?

    out, err, status = probe("ünïcödé", env: { "LC_ALL" => "C" })

    assert_predicate status, :success?, err
    assert_equal "US-ASCII", Parity::Reports.report(out).fetch("Encoding.default_external")
  end

  def test_the_probe_tells_delivery_what_a_child_ruby_sees
    out, err, status = probe("child-env", "FLEDGE_PROBE_TEST", env: { "FLEDGE_PROBE_TEST" => "seen" })

    assert_predicate status, :success?, err
    assert_equal "seen\n", out
  end

  # Under Bundler, the probe starts a child Ruby inside
  # Bundler.with_original_env and with_unbundled_env, as a Bundler app
  # starts a person's own tools; without Bundler it says so.
  def test_the_probe_tells_delivery_what_a_child_ruby_sees_outside_the_bundle
    Dir.mktmpdir do |dir|
      gemfile = File.join(dir, "Gemfile")
      File.write(gemfile, "source \"https://rubygems.org\"\n")

      assert_equal "#{gemfile}\n", bundled_probe(gemfile, "original-child-env", "BUNDLE_GEMFILE")
      assert_equal "(unset)\n", bundled_probe(gemfile, "unbundled-child-env", "BUNDLE_GEMFILE")
      assert_match %r{bundler/setup}, bundled_probe(gemfile, "child-env", "RUBYOPT")
    end
    assert_equal "(no Bundler)\n", probe("original-child-env", "BUNDLE_GEMFILE").first
  end
end
