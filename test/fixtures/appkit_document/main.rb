# frozen_string_literal: true

# A program that starts AppKit's run loop, as a GUI library on macOS
# does, through Fiddle and the Objective-C runtime alone.
#
#   ruby main.rb REPORT [DOCUMENT...]
#
# It writes its process ID to REPORT, then makes NSApplication's shared
# instance with a delegate of its own and runs it. Once AppKit has
# finished launching, the delegate stops the run loop. When the run
# returns, the program writes over REPORT, as JSON, the documents ARGV
# gave it, whether AppKit finished launching, and the documents AppKit
# handed its delegate, then exits.

require "fiddle"
require "json"

# Objective-C's messages, through libobjc's C functions. Each is called
# with Ruby's lock held, since AppKit calls the delegate's methods, which
# are Ruby's, from inside them.
module ObjC
  LIBRARY = Fiddle.dlopen("/usr/lib/libobjc.A.dylib")
  P = Fiddle::TYPE_VOIDP

  def self.function(name, args, returns = P) = Fiddle::Function.new(LIBRARY[name], args, returns, need_gvl: true)

  def self.class_named(name) = function("objc_getClass", [P]).call(name)

  def self.selector(name) = function("sel_registerName", [P]).call(name)

  # Sends +receiver+ the message +name+ with +arguments+, of the Fiddle
  # types +types+, and returns its result, of the type +returns+.
  def self.message(receiver, name, *arguments, types: nil, returns: P)
    types ||= [P] * arguments.size
    function("objc_msgSend", [P, P, *types], returns).call(receiver, selector(name), *arguments)
  end

  # A subclass of NSObject called +name+, with a method for each selector
  # of +methods+, whose value is its type encoding and its closure.
  def self.subclass(name, methods)
    made = function("objc_allocateClassPair", [P, P, Fiddle::TYPE_SIZE_T]).call(class_named("NSObject"), name, 0)
    methods.each do |method, (types, closure)|
      function("class_addMethod", [P, P, P, P], Fiddle::TYPE_BOOL).call(made, selector(method), closure, types)
    end
    function("objc_registerClassPair", [P], Fiddle::TYPE_VOID).call(made)
    made
  end
end

# The parts of NSEvent's otherEventWithType:location:... selector, each
# with its argument for an NSEventTypeApplicationDefined event and that
# argument's Fiddle type. An NSPoint is two doubles, which arm64 passes
# as two arguments.
WAKE = {
  "otherEventWithType:" => [15, Fiddle::TYPE_UINTPTR_T],
  "location:" => [0.0, Fiddle::TYPE_DOUBLE],
  "" => [0.0, Fiddle::TYPE_DOUBLE],
  "modifierFlags:" => [0, Fiddle::TYPE_UINTPTR_T],
  "timestamp:" => [0.0, Fiddle::TYPE_DOUBLE],
  "windowNumber:" => [0, Fiddle::TYPE_INTPTR_T],
  "context:" => [nil, ObjC::P],
  "subtype:" => [0, Fiddle::TYPE_SHORT],
  "data1:" => [0, Fiddle::TYPE_INTPTR_T],
  "data2:" => [0, Fiddle::TYPE_INTPTR_T],
}.freeze

report = ARGV.fetch(0)
File.write(report, JSON.generate("pid" => Process.pid))
Fiddle.dlopen("/System/Library/Frameworks/AppKit.framework/AppKit")
seen = { "launched" => false, "appkit documents" => [] }
application = ObjC.message(ObjC.class_named("NSApplication"), "sharedApplication")

launched = Fiddle::Closure::BlockCaller.new(Fiddle::TYPE_VOID, [ObjC::P] * 3) do
  seen["launched"] = true
  ObjC.message(application, "stop:", nil, returns: Fiddle::TYPE_VOID)
  # -run sees that -stop: was called only once it has handled an event,
  # so the delegate posts one of its own (NSEventTypeApplicationDefined).
  wake = ObjC.message(ObjC.class_named("NSEvent"), WAKE.keys.join, *WAKE.values.map(&:first), types: WAKE.values.map(&:last))
  ObjC.message(application, "postEvent:atStart:", wake, false, types: [ObjC::P, Fiddle::TYPE_BOOL], returns: Fiddle::TYPE_VOID)
end
opened = Fiddle::Closure::BlockCaller.new(Fiddle::TYPE_VOID, [ObjC::P] * 4) do |_delegate, _selector, _app, files|
  ObjC.message(files, "count", returns: Fiddle::TYPE_UINTPTR_T).times do |index|
    path = ObjC.message(files, "objectAtIndex:", index, types: [Fiddle::TYPE_UINTPTR_T])
    seen["appkit documents"] << ObjC.message(path, "UTF8String").to_s.force_encoding(Encoding::UTF_8)
  end
end

delegate_class = ObjC.subclass("AppKitDocumentDelegate",
  "applicationDidFinishLaunching:" => ["v@:@", launched], "application:openFiles:" => ["v@:@@", opened])
delegate = ObjC.message(ObjC.message(delegate_class, "alloc"), "init")
ObjC.message(application, "setDelegate:", delegate, returns: Fiddle::TYPE_VOID)
ObjC.message(application, "run", returns: Fiddle::TYPE_VOID)

File.write(report, JSON.generate(seen.merge("documents" => ARGV.drop(1))))
