# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/fledge/mobile_project"

# A host's project.yml that includes fledge-spec.yml, against the parts
# of fledge-spec.yml that XcodeGen merges it over: a list or mapping of
# Fledge's survives the merge only when the host gives the same kind of
# value, without :REPLACE.
class IOSHostSpecTest < Minitest::Test
  FLEDGE = {
    "name" => "Hello",
    "targets" => {
      "Hello" => {
        "type" => "application",
        "dependencies" => [{ "framework" => "OutfittedRuby.xcframework" }],
        "settings" => { "base" => { "PRODUCT_NAME" => "Hello", "OTHER_LDFLAGS" => ["$(inherited)", "-Wl,-stack_size,0x4000000"] } },
      },
    },
  }.freeze

  def replaced(spec)
    Fledge::MobileProject::IOSHostSpec.new({ "include" => ["fledge-spec.yml"], **spec }, fledge: FLEDGE).replaced
  end

  def test_a_host_adds_lists_and_mappings_and_sets_single_values
    assert_empty replaced("targets" => {
      "Hello" => {
        "type" => "application",
        "dependencies" => [{ "sdk" => "GameController.framework" }],
        "settings" => { "base" => { "PRODUCT_NAME" => "Game", "OTHER_LDFLAGS" => ["-ObjC"], "ENABLE_BITCODE" => false } },
      },
      "HelloUITests" => { "type" => "bundle.ui-testing" },
    })
  end

  def test_a_single_value_in_place_of_fledges_list_is_named
    assert_equal ["targets.Hello.settings.base.OTHER_LDFLAGS"],
      replaced("targets" => { "Hello" => { "settings" => { "base" => { "OTHER_LDFLAGS" => "-ObjC" } } } })
  end

  def test_a_replace_of_fledges_list_or_mapping_is_named_and_of_a_single_value_is_not
    assert_equal %w[targets.Hello.dependencies targets.Hello.settings], replaced("targets" => {
      "Hello" => { "dependencies:REPLACE" => [], "settings:REPLACE" => {}, "type:REPLACE" => "framework" },
    })
  end

  def test_an_empty_or_other_kind_of_value_in_place_of_a_mapping_is_named
    assert_equal ["targets"], replaced("targets" => nil)
    assert_equal ["targets.Hello.settings"], replaced("targets" => { "Hello" => { "settings" => ["OTHER_LDFLAGS"] } })
  end

  # XcodeGen reads include as a path or a mapping with a path, or a list
  # of them, and merges nothing over a spec it doesn't include, as in a
  # host's copy of a template from before fledge-spec.yml.
  def test_only_a_spec_that_includes_fledges_is_checked
    copy = { "targets" => { "Hello" => { "settings" => { "base" => { "OTHER_LDFLAGS" => "-ObjC" } } } } }

    [["fledge-spec.yml"], "fledge-spec.yml", "./fledge-spec.yml", { "path" => "fledge-spec.yml" }, [{ "path" => "fledge-spec.yml" }]].each do |include|
      spec = Fledge::MobileProject::IOSHostSpec.new(copy.merge("include" => include), fledge: FLEDGE)

      assert_predicate spec, :includes?, include.inspect
      assert_equal ["targets.Hello.settings.base.OTHER_LDFLAGS"], spec.replaced
    end
    [copy, copy.merge("include" => ["other.yml"]), nil, "text"].each do |spec|
      assert_empty Fledge::MobileProject::IOSHostSpec.new(spec, fledge: FLEDGE).replaced, spec.inspect
    end
  end
end
