# frozen_string_literal: true

# MSpec's configuration for the phones' ruby/spec run
# (tasks/ruby_spec/phone.rb), which mspec-run loads with -B, in the app
# and in stock Ruby alike.
#
# A phone app runs once per launch and takes no arguments, so a phone
# runs every directory in one mspec-run, where the desktop runs one
# process per directory. RubySpecPhoneFormatter prints what MSpec's
# summary formatter prints, the failures and the totals without a dot
# for each example, and names before each failure's description the
# directory of the spec file it happened in, as the desktop's
# comparison names each failure by its run's directory
# (RubySpec::Results.read), and after the totals lists the examples
# that ran, as listing_config.rb does on the desktop. It prints the
# failures and the totals to the console, where a person watching the
# log sees them, and writes them to a file with the Ruby's description
# and the listing, which is what the check reads (RubySpec::Phone.report);
# a phone's log can drop an entry without telling the app.
#
# iOS lets no app run a program, Ruby least of all, so
# there MSpec's ruby_exe helper, which starts the Ruby under test, skips
# its example where that Ruby is not a program, as it skips on WASI,
# which has no processes either (mspec/helpers/ruby_exe.rb). Where it
# is, under stock Ruby, it runs as MSpec's own. It skips as MSpec's
# skip does, by raising SkippedSpecError, since fixtures call it outside
# examples too. ruby_exe is MSpec's, not Ruby's; the examples of Ruby's
# own ways to start a program still run, where a phone can. Android's
# runtime has a ruby program, which RbConfig.ruby names, so
# on Android ruby_exe never skips: a Ruby that is not there fails its
# examples, as it would on a desktop.

require "mspec/runner/formatters/summary"
require_relative "listing_config"

class RubySpecPhoneFormatter < SummaryFormatter
  include RubySpecListing

  # Where the report goes, which main.rb sets in RUBY_SPEC_REPORT (the
  # check reads it from there, RubySpec::Phone.report), read as MSpec
  # starts, before any example changes ENV.
  REPORT = ENV.fetch("RUBY_SPEC_REPORT")

  # What the formatter prints to: the console, as MSpec's does, and the
  # report file, which holds the same text, so a person watching the log
  # sees the failures and the totals, and the check reads them whole
  # from the file. The listing, which is tens of thousands of lines, and
  # the Ruby's description, which MSpec printed before any formatter
  # ran, go to the file only; the path goes to the console only.
  class Report
    def initialize(console, path)
      @console = console
      @file = File.open(path, "wb")
    end

    def print(*text)
      @console.print(*text)
      @file.print(*text)
    end

    def flush
      @console.flush
      @file.flush
    end

    def print_to_file(*text)
      @file.print(*text)
      @file.flush
    end

    def print_to_console(*text)
      @console.print(*text)
      @console.flush
    end

    def close
      @file.close
    end
  end

  # The folder of ruby/spec, which main.rb made the working folder
  # before mspec-run loaded this file.
  SPEC = "#{File.realpath(Dir.pwd)}/".freeze

  # MSpec's filter of the examples to leave out of the spec files of
  # which only some run (RubySpec::Phone::Exclusion's +keep+, which
  # main.rb reads from arguments.txt as RUBY_SPEC_KEEP): every example of
  # such a file but those kept. MSpec asks it, as it asks -E's, while
  # the file is being loaded, so MSpec.file is the example's own.
  class Keep
    def initialize(kept)
      @kept = kept
    end

    def ===(description)
      kept = @kept[RubySpecListing.relative(MSpec.file)] or return false
      !kept.include?(description)
    end
  end

  # BaseFormatter#initialize, with the report in the place of the
  # console where it prints, standard error's output included, which
  # print_exception below prints a failure to.
  def initialize(out = nil)
    super
    shared = @err.equal?(@out)
    @out = Report.new(@out, REPORT)
    @err = @out if shared
  end

  def register
    super
    MSpec.register :start, self
    MSpec.register :exclude, Keep.new(RUBY_SPEC_KEEP) if defined?(RUBY_SPEC_KEEP) && !RUBY_SPEC_KEEP.empty?
  end

  # When the run starts, MSpec has defined its helpers, ruby_exe among
  # them, on Object; this wraps it, adding no module to Object's
  # ancestors, which examples of Module#ancestors and Marshal read. MSpec
  # has printed the Ruby's description to the console, and this writes it
  # first in the report.
  def start
    super
    @out.print_to_file("#{RUBY_DESCRIPTION}\n")
    Object.class_eval do
      alias_method :ruby_spec_phone_ruby_exe, :ruby_exe
      private def ruby_exe(...)
        unless RUBY_PLATFORM.include?("android") || File.executable?(RUBY_EXE.split.first)
          raise SkippedSpecError, "iOS lets no app run a program"
        end
        ruby_spec_phone_ruby_exe(...)
      end
    end
  end

  def exception(exception)
    (@directories ||= []) << MSpec.file.to_s.delete_prefix(SPEC).split("/").first
    super
  end

  # The totals are printed, and the listing is in the report; the path of
  # the report is the last line the app prints, for the check to read
  # (RubySpec::Phone.report).
  def finish
    super
    @out.print_to_console("ruby/spec report: in #{REPORT}\n")
    @out.close
  end

  # BaseFormatter#print_exception, with the directory before the
  # description, after the hook an error happened in, if any. An error
  # outside any example, as in loading a spec file, has only the hook,
  # which names the file, and is printed as MSpec prints it.
  def print_exception(exception, count)
    lines = exception.description.split("\n")
    lines[-1] = "#{@directories[count - 1]}: #{lines[-1]}" unless exception.it.empty?
    outcome = exception.failure? ? "FAILED" : "ERROR"
    @err.print "\n#{count})\n", *lines[0...-1].map { |line| "#{line}\n" }, "#{lines[-1]} #{outcome}\n"
    @err.print exception.message, "\n"
    @err.print exception.backtrace, "\n"
  end

  # The listing goes to the report only: a phone's log drops lines when a
  # process writes tens of thousands at once.
  private def print_listing(lines)
    @out.print_to_file(*lines)
  end
end

MSpecScript.set :formatter, RubySpecPhoneFormatter
