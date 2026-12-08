# frozen_string_literal: true

# A view of the phone's own toolkit, made by the program's Ruby on the
# main thread with Fiddle alone, as ADR 105 has every phone app reach its
# widgets: a UILabel through the Objective-C runtime on iOS, and an
# android.widget.TextView through JNI on Android, each given a text and
# asked for it back. fledge ios run and fledge android run run it in
# place of main.rb, and must exit 0, as ruby test/views.rb would on the
# phone.
require "minitest/autorun"
require "fiddle"

# What both phones' calls need of Fiddle.
module Native
  # A pointer, in Fiddle's type codes.
  P = Fiddle::TYPE_VOIDP
  # An int.
  I = Fiddle::TYPE_INT
  # No value.
  V = Fiddle::TYPE_VOID
  # How many bytes a pointer takes.
  WORD = Fiddle::SIZEOF_VOIDP

  # The address held at +address+.
  def self.read(address) = Fiddle::Pointer.new(address)[0, WORD].unpack1("J")

  # A buffer of +bytes+ that Ruby frees.
  def self.buffer(bytes) = Fiddle::Pointer.malloc(bytes, Fiddle::RUBY_FREE)
end

# UIKit, through libobjc's objc_msgSend, every argument and result an
# object or a C string.
module UIKit
  # libobjc, which every process of Apple's systems links.
  def self.libobjc = @libobjc ||= Fiddle.dlopen("/usr/lib/libobjc.A.dylib")

  # The C function +name+ of libobjc, which takes a pointer and returns one.
  def self.function(name) = Fiddle::Function.new(libobjc[name], [Native::P], Native::P)

  # The object +receiver+'s answer to the message +selector+ with
  # +arguments+.
  def self.message(receiver, selector, *arguments)
    types = [Native::P, Native::P] + ([Native::P] * arguments.size)
    Fiddle::Function.new(libobjc["objc_msgSend"], types, Native::P).call(receiver, function("sel_registerName").call(selector), *arguments)
  end

  # The class named +name+.
  def self.klass(name) = function("objc_getClass").call(name)

  # The text a UILabel holds after it is given +text+.
  def self.label_text(text)
    Fiddle.dlopen("/System/Library/Frameworks/UIKit.framework/UIKit")
    label = message(message(klass("UILabel"), "alloc"), "init")
    message(label, "setText:", message(klass("NSString"), "stringWithUTF8String:", text))
    message(message(label, "text"), "UTF8String").to_s
  end
end

# Android's views, through the JNIEnv of the Java VM that started the
# main thread, which libnativehelper's JNI_GetCreatedJavaVMs returns.
module AndroidViews
  # Where each function used here is in the tables of jni.h: the Java
  # VM's JNIInvokeInterface (GetEnv) and JNIEnv's JNINativeInterface.
  GET_ENV = 6
  FIND_CLASS = 6
  NEW_OBJECT_A = 30
  GET_METHOD_ID = 33
  CALL_OBJECT_METHOD_A = 36
  CALL_VOID_METHOD_A = 63
  GET_STATIC_METHOD_ID = 113
  CALL_STATIC_OBJECT_METHOD_A = 116
  NEW_STRING_UTF = 167
  GET_STRING_UTF_CHARS = 169
  EXCEPTION_CHECK = 228

  # JNI 1.6, which Android has.
  VERSION = 0x00010006

  # The function at +index+ of the table +object+ points to, taking
  # +arguments+ and returning +result+.
  def self.through(object, index, arguments, result)
    Fiddle::Function.new(Native.read(Native.read(object) + (index * Native::WORD)), arguments, result)
  end

  # This thread's JNIEnv.
  def self.env
    @env ||= begin
      created = Fiddle::Function.new(Fiddle.dlopen("libnativehelper.so")["JNI_GetCreatedJavaVMs"], [Native::P, Native::I, Native::P], Native::I)
      vms = Native.buffer(Native::WORD)
      raise "no Java VM" unless created.call(vms, 1, Native.buffer(4)).zero?

      vm = vms[0, Native::WORD].unpack1("J")
      slot = Native.buffer(Native::WORD)
      raise "no JNIEnv for this thread" unless through(vm, GET_ENV, [Native::P, Native::P, Native::I], Native::I).call(vm, slot, VERSION).zero?

      slot[0, Native::WORD].unpack1("J")
    end
  end

  # Calls JNIEnv's function at +index+ with +values+ after the JNIEnv,
  # each a pointer but an int's +result+, and raises if Java threw.
  def self.call(index, *values, result: Native::P)
    answer = through(env, index, [Native::P] + ([Native::P] * values.size), result).call(env, *values)
    raise "Java threw" unless through(env, EXCEPTION_CHECK, [Native::P], Fiddle::TYPE_UCHAR).call(env).zero?

    answer
  end

  # The jvalue array of the object references +objects+.
  def self.arguments(*objects) = objects.map(&:to_i).pack("Q<*")

  # The text an android.widget.TextView on the app's Application holds
  # after it is given +text+.
  def self.text_view_text(text)
    thread = call(FIND_CLASS, "android/app/ActivityThread")
    application = call(CALL_STATIC_OBJECT_METHOD_A, thread,
      call(GET_STATIC_METHOD_ID, thread, "currentApplication", "()Landroid/app/Application;"), arguments)
    view_class = call(FIND_CLASS, "android/widget/TextView")
    view = call(NEW_OBJECT_A, view_class, call(GET_METHOD_ID, view_class, "<init>", "(Landroid/content/Context;)V"), arguments(application))
    call(CALL_VOID_METHOD_A, view, call(GET_METHOD_ID, view_class, "setText", "(Ljava/lang/CharSequence;)V"),
      arguments(call(NEW_STRING_UTF, text)), result: Native::V)
    held = call(CALL_OBJECT_METHOD_A, view, call(GET_METHOD_ID, view_class, "getText", "()Ljava/lang/CharSequence;"), arguments)
    string = call(CALL_OBJECT_METHOD_A, held,
      call(GET_METHOD_ID, call(FIND_CLASS, "java/lang/Object"), "toString", "()Ljava/lang/String;"), arguments)
    call(GET_STRING_UTF_CHARS, string, nil).to_s
  end
end

class ViewsTest < Minitest::Test
  TEXT = "Made with Fiddle"

  if RUBY_PLATFORM.include?("android")
    def test_a_text_view_holds_the_text_it_is_given
      assert_equal TEXT, AndroidViews.text_view_text(TEXT)
    end
  else
    def test_a_label_holds_the_text_it_is_given
      assert_equal TEXT, UIKit.label_text(TEXT)
    end
  end
end
