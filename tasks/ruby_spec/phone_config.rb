# frozen_string_literal: true

# MSpec's configuration for the phones' ruby/spec run
# (tasks/ruby_spec/phone.rb), which mspec-run loads with -B in the app.
#
# A phone app runs once per launch and takes no arguments, so a phone
# runs every directory in one mspec-run, where the desktop runs one
# process per directory. RubySpecPhoneFormatter prints what MSpec's
# summary formatter prints, the failures and the totals without a dot
# for each example, and names before each failure's description the
# directory of the spec file it happened in, as the desktop's
# check names each failure by its run's directory
# (RubySpec::Results.read). It prints the failures and the totals to the
# console, where a person watching the log sees them, and writes them to
# a file with the Ruby's description, which is what the check reads
# (RubySpec::Phone.report); a phone's log can drop an entry without
# telling the app.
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

class RubySpecPhoneFormatter < SummaryFormatter
  # Where the report goes, which main.rb sets in RUBY_SPEC_REPORT (the
  # check reads it from there, RubySpec::Phone.report), read as MSpec
  # starts, before any example changes ENV.
  REPORT = ENV.fetch("RUBY_SPEC_REPORT")

  # What the formatter prints to: the console, as MSpec's does, and the
  # report file, which holds the same text, so a person watching the log
  # sees the failures and the totals, and the check reads them whole
  # from the file. The Ruby's description, which MSpec printed before any
  # formatter ran, goes to the file only; the path goes to the console
  # only.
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
  SPEC = [Dir.pwd, File.realpath(Dir.pwd)].map { |folder| "#{folder.tr('\\', '/').downcase}/" }.uniq.freeze

  # The same folder by its real path, which is how a spec file's
  # require_relative finds the helpers beside it.
  HELPERS = File.realpath(Dir.pwd)

  # The folder, beside main.rb, that holds the extensions of optional's
  # specs of the C API, which the check compiled for the phone
  # (RubySpec::CApiExtensions::FOLDER).
  EXTENSIONS = File.join(File.dirname(HELPERS), "c_api_extensions")

  # +path+ from the folder of ruby/spec, however the system names that
  # folder (the Simulator's /var is /private/var), or +path+ itself.
  def self.relative(path)
    path = path.to_s.tr("\\", "/")
    folder = SPEC.find { |spec| path.downcase.start_with?(spec) }
    folder ? path.byteslice(folder.bytesize, path.bytesize) : path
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
    MSpec.register :load, self
  end

  # Before the first spec file of optional/capi loads, loads the specs'
  # helper, as that file is about to, and replaces two of its methods.
  # Its object_path, the folder of the compiled extensions, which some
  # specs autoload from, answers EXTENSIONS. Its compile_extension, which
  # compiles an extension with mkmf and make, answers the file the check
  # compiled for the phone, which has neither, or raises a LoadError
  # that fails the spec file when there is none. The helper loads by its
  # real path, as the spec files' require_relative loads it, so that it
  # loads once.
  def load
    return if @helper_replaced || !self.class.relative(MSpec.file).start_with?("optional/capi/")

    require File.join(HELPERS, "optional", "capi", "spec_helper.rb")
    Object.class_eval do
      private def object_path = RubySpecPhoneFormatter::EXTENSIONS

      private def compile_extension(name)
        file = File.join(object_path, "#{name}_spec.#{RbConfig::CONFIG['DLEXT']}")
        File.file?(file) or raise LoadError, "the check compiled no extension #{name}_spec for this phone, at #{file}"
        file
      end
    end
    @helper_replaced = true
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
    (@directories ||= []) << self.class.relative(MSpec.file).split("/").first
    super
  end

  # The totals are printed, and the report holds them; the path of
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
end

MSpecScript.set :formatter, RubySpecPhoneFormatter
