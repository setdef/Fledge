# frozen_string_literal: true

require_relative "test_helper"
require "fledge/obligations_report"

# What a build says of accept-additional-license-obligations
# (Fledge::ObligationsReport): one block, for each choice, what the app
# contains and whose license it is.
class ObligationsReportTest < Minitest::Test
  Holder = Struct.new(:sbom)
  Bill = Struct.new(:opt_in_only)
  LINUX = Fledge::Platform.find("x86_64-linux")
  MAC = Fledge::Platform.find("arm64-darwin")
  HEADER = "fledge.kdl's accept-additional-license-obligations puts this in the app or its installers:"

  def config(*choices)
    Fledge::Config.new(**Fledge::Config.none.to_h, accept_additional_license_obligations: choices.empty? ? nil : Fledge::Config::AdditionalLicenseObligations.new(opt_in_components: choices.include?(:opt_in) || nil, libraries: (choices.include?(:libraries) ? ["libz.1.dylib"] : nil), visual_c_runtime: choices.include?(:dlls) || nil))
  end

  def test_a_project_that_chose_nothing_gets_no_block
    assert_empty Fledge::ObligationsReport.new(config:, platform: LINUX).lines
    assert_empty Fledge::ObligationsReport.new(config: config(:libraries), platform: LINUX).lines
  end

  def test_the_opt_in_components_come_from_the_runtimes_bill_of_materials
    holder = Holder.new(Bill.new([Fledge::Sbom::Component.new(name: "libfuse", license: "LGPL-2.1-only")]))

    assert_equal [HEADER, "  opt-in-components: x86_64-linux's opt-in runtime, with libfuse (LGPL-2.1-only), whose licenses and sources are in the app's notices folder"],
      Fledge::ObligationsReport.new(config: config(:opt_in), platform: LINUX, holder:).lines
  end

  def test_an_opt_in_runtime_with_no_component_under_an_opt_in_only_license_says_so
    holder = Holder.new(Bill.new([]))

    assert_equal [HEADER, "  opt-in-components: arm64-darwin's opt-in runtime, which holds no component under a license Outfit rules \"opt-in only\""],
      Fledge::ObligationsReport.new(config: config(:opt_in), platform: MAC, holder:).lines
  end

  def test_what_is_copied_from_the_computer_names_its_source_and_leaves_the_license_to_the_developer
    report = Fledge::ObligationsReport.new(config: config(:libraries, :dlls), platform: MAC,
      libraries: { "libz.1.dylib" => "/opt/lib/libz.1.dylib", "libpng.dylib" => "/opt/lib/libpng.dylib" }, dlls: { "msvcp140.dll" => "C:/Windows/System32/msvcp140.dll" })

    assert_equal [
      HEADER,
      "  libraries: libz.1.dylib from /opt/lib/libz.1.dylib and libpng.dylib from /opt/lib/libpng.dylib; their licenses are yours to check",
      "  visual-c-runtime: msvcp140.dll from C:/Windows/System32/msvcp140.dll; its license is yours to check",
], report.lines
  end

  def test_the_opt_in_line_waits_for_a_holder
    assert_empty Fledge::ObligationsReport.new(config: config(:opt_in), platform: LINUX).lines
  end
end
