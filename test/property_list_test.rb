# frozen_string_literal: true

require_relative "test_helper"

# Fledge::PropertyList, which reads an entitlements file and a provisioning
# profile, each a file that whoever wrote it may have made to harm the build.
class PropertyListTest < Minitest::Test
  def list(body)
    %(<?xml version="1.0" encoding="UTF-8"?>\n<!-- <key>a comment</key> --><plist version="1.0">#{body}</plist>)
  end

  def test_reads_a_dictionary_and_writes_it_back
    values = { "a" => true, "b" => false, "c" => ["x & y", 3], "d" => { "e" => "é" } }

    assert_equal values, Fledge::PropertyList.read(Fledge::PropertyList.dump(values).b)
  end

  # The plist gem hands data to Marshal.load unless it is told not to.
  def test_data_is_never_unmarshalled
    data = [Marshal.dump("harm")].pack("m0")

    read = Fledge::PropertyList.read(list("<dict><key>a</key><data>#{data}</data></dict>")).fetch("a")

    assert_equal Marshal.dump("harm"), read.read
  end

  def test_what_is_no_property_list_is_refused_with_why
    {
      "" => "it has no dictionary at its top",
      "hello" => "it has no dictionary at its top",
      list("<array/>") => "it has no dictionary at its top",
      list("<dict><true/><key>a</key></dict>") => "it has no dictionary at its top",
      list("<dict></dict></dict></dict>") => "it isn't a property list in XML",
      list("<dict><key>a</key></dict>") => "it has a key with no value, or the same key twice",
      list("<dict><key>a</key><key>b</key><true/></dict>") => "it has a key with no value, or the same key twice",
      list("<dict><key>a</key><array><dict><key>b</key><true/><key>b</key><true/></dict></array></dict>") => "it has a key with no value, or the same key twice",
      list("<dict><key>a</key><nonsense/></dict>") => "it isn't a property list in XML",
      list("<dict><key>a</key><date>never</date></dict>") => "it isn't a property list in XML",
      "bplist00\xD1\x01\x02".b => "it isn't UTF-8 text",
      "a" * (Fledge::PropertyList::LIMIT + 1) => "it is larger than 1048576 bytes",
      list("#{'<array>' * 40_000}#{'</array>' * 40_000}") => "it isn't a property list in XML",
    }.each do |bytes, why|
      error = assert_raises(Fledge::PropertyList::Unreadable, bytes[0, 80]) { Fledge::PropertyList.read(bytes) }
      assert_equal why, error.message, bytes[0, 80]
    end
  end
end
