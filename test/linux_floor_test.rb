# frozen_string_literal: true

require_relative "test_helper"

# Fledge::LinuxFloor.local_glibc, answered by stand-ins for Etc as each
# C library's Ruby answers.
class LinuxFloorTest < Minitest::Test
  # An Etc whose confstr answers +answer+, or raises it when it is an
  # exception, and that has the question's constant when +named+.
  class Etc
    def initialize(answer, named: true)
      @answer = answer
      @named = named
    end

    def const_defined?(name) = @named && name == :CS_GNU_LIBC_VERSION
    def const_get(_name) = 2

    def confstr(_name)
      raise @answer if @answer.is_a?(Exception)

      @answer
    end
  end

  def test_glibc_answers_its_version
    assert_equal "2.39", Fledge::LinuxFloor.local_glibc(etc: Etc.new("glibc 2.39"))
    assert_equal "12.3.4", Fledge::LinuxFloor.local_glibc(etc: Etc.new("glibc 12.3.4"))
  end

  def test_a_c_library_with_no_answer_has_no_glibc
    assert_nil Fledge::LinuxFloor.local_glibc(etc: Etc.new(nil))
  end

  # musl's headers name the question, and its confstr refuses it.
  def test_a_c_library_that_refuses_the_question_has_no_glibc
    assert_nil Fledge::LinuxFloor.local_glibc(etc: Etc.new(Errno::EINVAL.new("confstr")))
  end

  def test_a_computer_whose_etc_lacks_the_question_has_no_glibc
    assert_nil Fledge::LinuxFloor.local_glibc(etc: Etc.new("glibc 2.39", named: false))
  end
end
