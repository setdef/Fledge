# frozen_string_literal: true

require_relative "test_helper"
require "fledge/windows_resources/icon"

# Fledge::WindowsResources::Icon, an .ico file's images and their group.
class WindowsResourcesIconTest < Minitest::Test
  # An .ico of two images, 16 and 256 pixels a side (0 in its entry).
  ICO = [[0, 1, 2].pack("vvv"), [16, 16, 0, 0, 1, 32, 5, 38].pack("CCCCvvVV"), [0, 0, 0, 0, 1, 32, 3, 43].pack("CCCCvvVV"), "small", "big"].join

  def test_each_image_is_a_resource_and_the_group_lists_them
    group = [0, 1, 2].pack("vvv") + [16, 16, 0, 0, 1, 32, 5, 1].pack("CCCCvvVv") + [0, 0, 0, 0, 1, 32, 3, 2].pack("CCCCvvVv")

    assert_equal({ [3, 1, 0x409] => "small".b, [3, 2, 0x409] => "big".b, [14, 1, 0x409] => group }, resources(ICO.b))
  end

  def test_an_icon_may_hold_one_image
    assert_equal [[3, 1, 0x409], [14, 1, 0x409]], resources(one_image).keys
  end

  def test_what_is_not_a_whole_icon_is_refused
    cursor = [0, 2, 1].pack("vvv")
    empty = [0, 1, 0].pack("vvv")
    reserved = [1, 1, 1].pack("vvv")
    no_entry = [0, 1, 1].pack("vvv") + [16, 16, 0, 0, 1, 32].pack("CCCCvv")
    cut = ICO.byteslice(0..-2)
    outside = [0, 1, 1].pack("vvv") + [16, 16, 0, 0, 1, 32, 1, 99].pack("CCCCvvVV")

    wrong_reserved = one_image.tap { |bytes| bytes[0, 2] = [1].pack("v") }
    a_cursor = one_image.tap { |bytes| bytes[2, 2] = [2].pack("v") }

    [wrong_reserved, a_cursor, "", "\x89PNG", cursor, empty, reserved, no_entry, cut, outside].each do |bytes|
      error = assert_raises(Fledge::Error) { resources(bytes.b) }
      assert_equal "art.ico isn't a whole .ico file. Write it again with the program that made it, or give fledge.kdl's icon another .ico.", error.message
    end
  end

  private def one_image = [[0, 1, 1].pack("vvv"), [16, 16, 0, 0, 1, 32, 5, 22].pack("CCCCvvVV"), "small"].join.b

  private def resources(bytes) = Fledge::WindowsResources::Icon.new(bytes, name: "art.ico").resources(0x409)
end
