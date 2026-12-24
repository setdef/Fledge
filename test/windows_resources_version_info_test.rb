# frozen_string_literal: true

require_relative "test_helper"
require "fledge/windows_resources/version_info"

# Fledge::WindowsResources::VersionInfo, the VS_VERSIONINFO resource.
class WindowsResourcesVersionInfoTest < Minitest::Test
  # Each node is its length, its value's length, whether that is text, its
  # name in UTF-16, and then its value and children, each on four bytes.
  def test_the_resource_is_a_tree_of_nodes
    bytes = Fledge::WindowsResources::VersionInfo.new(numbers: [1, 2, 3, 4], strings: { "A" => "é" }).to_binary

    text = node("A", value: wide("é"), length: 2)
    table = node("040904B0", parts: [text])
    translation = node("Translation", text: 0, value: [0x409, 0x4b0].pack("vv"), length: 4)
    fixed = [0xFEEF04BD, 0x10000, 0x10002, 0x30004, 0x10002, 0x30004, 0x3F, 0, 4, 1, 0, 0, 0].pack("V13")
    info = node("VS_VERSION_INFO", text: 0, value: fixed, length: 52,
      parts: [node("StringFileInfo", parts: [table]), node("VarFileInfo", parts: [translation])])
    assert_equal info, bytes
  end

  def test_it_is_resource_1_of_type_16_in_us_english
    info = Fledge::WindowsResources::VersionInfo.new(numbers: [1, 0, 0, 0], strings: {})

    assert_equal({ [16, 1, 0x409] => info.to_binary }, info.resources)
  end

  # A node with each part padded to four bytes from its start, as
  # Microsoft Learn's "VS_VERSIONINFO structure" lays it out.
  private def node(name, value: "".b, length: 0, text: 1, parts: [])
    body = wide(name)
    [value, *parts].reject(&:empty?).each { |part| body += ("\0".b * (-(6 + body.bytesize) % 4)) + part }
    [6 + body.bytesize, length, text].pack("vvv") + body
  end

  private def wide(text) = "#{text}\0".encode(Encoding::UTF_16LE).b
end
