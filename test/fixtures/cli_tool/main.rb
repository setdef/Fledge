# frozen_string_literal: true

# The command-line tool probe: an app that does what a command-line tool
# written in Go does, in Ruby's standard library alone, so that a built
# app and ruby main.rb can be compared on each thing a tool does.
# test/integration/built_app_test.rb builds it, runs it both ways, and
# compares what each wrote, its exit status, and what it recorded.
#
#   main.rb MODE LOG [ARGUMENT]
#
# Whatever ends it, it appends a line to LOG from an at_exit hook, which
# names the exception that ended it (nil for a normal end) and the
# status an exit carries. MODE is one of:
#
#   upcase   writes each line of standard input, upper-cased, to standard
#            output, until standard input ends, then "done N lines"
#   flood    writes numbered lines to standard output until it is closed
#   exit     exits with the status ARGUMENT gives
#   error    raises an error nothing rescues
#   wait     records "ready", then sleeps until something ends it, and
#            records what ended it from an ensure clause
#   key      puts the terminal in raw mode through io/console, reads one key
#            without the Enter key, restores the terminal, and records
#            whether the terminal echoed before, during, and after, and
#            writes "ready" once it is in raw mode
#   line     reads a line from the terminal with reline's line editor
#   child    starts a Ruby child that writes a line and exits with status
#            ARGUMENT, reads its output, and waits for its status
require "open3"

mode, log_path, argument = ARGV
log = File.open(log_path, "a")
log.sync = true
at_exit do
  error = $!
  log.puts "at_exit #{error.class} #{error.respond_to?(:status) ? error.status : '-'}"
end

$stdout.sync = true
case mode
when "upcase"
  count = 0
  $stdin.each_line do |line|
    $stdout.puts line.upcase
    count += 1
  end
  puts "done #{count} lines"
when "flood"
  (1..).each { |number| $stdout.puts "line #{number}" }
when "exit"
  exit Integer(argument)
when "error"
  raise "the program's own error"
when "wait"
  begin
    log.puts "ready"
    sleep
  ensure
    log.puts "ensure ran (#{$!.class}: #{$!&.message})"
  end
when "key"
  require "io/console"
  before = $stdin.echo?
  key = $stdin.raw do |terminal|
    puts "ready"
    terminal.getch.tap { log.puts "echo #{before} #{terminal.echo?}" }
  end
  puts "key #{key.inspect}"
  log.puts "echo after #{$stdin.echo?}"
when "line"
  require "reline"
  puts "line #{Reline.readline('prompt> ').inspect}"
when "child"
  output, status = Open3.capture2(RbConfig.ruby, "-e", "puts 'child ran'; exit #{Integer(argument)}")
  puts "child said #{output.strip.inspect} and ended with #{status.exitstatus}"
else
  abort "unknown mode #{mode.inspect}"
end
