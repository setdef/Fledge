# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "test_helper"

# A project with a fledge.yml and no fledge.kdl is read from the YAML file,
# as the nodes fledge.kdl would hold for it.
class ConfigYamlTest < Minitest::Test
  def load(yaml)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "fledge.yml"), yaml)
      Fledge::Config.load(dir)
    rescue Fledge::Error => e
      e.message.sub(File.join(dir, "fledge.yml"), "fledge.yml")
    end
  end

  def test_reads_every_key_as_its_node
    config = load(<<~YAML)
      name: Cool App
      version: "1.2.3"
      long_description: More.
      installers: [dmg, msix]
      programs:
        - path: gui.rb
          kind: windowed
          identifier: com.example.Cool
        - bin/cli
      file_associations:
        - name: Note
          role: editor
          extensions: [note]
          mime_types: text/x-note
      linux:
        system_libraries: [libgtk-3.so.0]
        deb_changelog: CHANGELOG.md
      ios:
        host: host/ios
      windows:
        visual_c_runtime: central
        msix_publisher: CN=Example
        msix_allow_unsigned: false
        msix_dependencies:
          - name: Example.Framework
            publisher: CN=Example
            min_version: 1.0.0.0
      build_tools: true
    YAML

    assert_equal ["Cool App", "1.2.3", "More.", %w[dmg msix], true], [config.name, config.version, config.long_description, config.installers, config.build_tools]
    assert_equal [["gui.rb", "windowed", "com.example.Cool"], ["bin/cli", nil, nil]], config.programs.map { |program| [program.path, program.kind, program.identifier] }
    assert_equal [["Note", "editor", ["note"], ["text/x-note"]]], config.file_associations.map { |file| [file.name, file.role, file.extensions, file.mime_types] }
    assert_equal [["libgtk-3.so.0"], "CHANGELOG.md", "host/ios"], [config.linux.system_libraries, config.linux.deb_changelog, config.ios.host]
    assert_equal Fledge::Config::Windows.new(msix_name: nil, msix_publisher: "CN=Example", msix_allow_unsigned: false, visual_c_runtime: "central",
      msix_dependencies: [Fledge::Config::Windows::Dependency.new(name: "Example.Framework", publisher: "CN=Example", min_version: "1.0.0.0")]), config.windows
  end

  def test_refuses_what_fledge_kdl_would_refuse_naming_the_file
    assert_equal Fledge::Config.none, load("")
    assert_match(/\Afledge\.yml is not valid YAML: /, load("name: ["))
    assert_equal "fledge.yml must be a mapping of keys, such as name: Cool App", load("- name\n")
    assert_match(/\Afledge\.yml: Fledge does not know the node nmae\./, load("nmae: x\n"))
    assert_equal "fledge.yml: version takes a string; quote it, as in version \"1.2\"", load("version: 1.2\n")
    assert_equal "fledge.yml: name takes a string, such as name \"Cool App\", not #null", load("name: { a: 1 }\n")
    assert_equal "fledge.yml: macos takes no value; write its nodes in braces, such as macos { build \"42\" }", load("macos: \"42\"\n")
    assert_equal "fledge.yml: windows takes no value; write its nodes in braces, such as windows { visual-c-runtime central }", load("windows: x\n")
    assert_match(/\Afledge\.yml: dependency takes the name/, load("windows:\n  msix_dependencies: [3]\n"))
    assert_match(/\Afledge\.yml: program takes one value/, load("programs:\n  - name: cli\n"))
  end
end
