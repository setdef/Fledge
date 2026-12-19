# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require "fileutils"

# .github/scripts/app-ruby.sh, which the delivery scripts run to learn the
# Ruby an app was built on, so that none of them holds a version that a move
# of Ruby leaves behind.
class AppRubyScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../.github/scripts/app-ruby.sh", __dir__)

  def rbconfig(major: "4", minor: "1", teeny: "0", patchlevel: "-1")
    <<~RUBY
      module RbConfig
        CONFIG["MAJOR"] = "#{major}"
        CONFIG["MINOR"] = "#{minor}"
        CONFIG["TEENY"] = "#{teeny}"
        CONFIG["PATCHLEVEL"] = "#{patchlevel}"
        CONFIG["RUBY_PROGRAM_VERSION"] = "$(MAJOR).$(MINOR).$(TEENY)"
      end
    RUBY
  end

  def app(files)
    Dir.mktmpdir do |folder|
      files.each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
        File.write(File.join(folder, path), text)
      end
      yield folder
    end
  end

  def ask(folder)
    out, err, status = Open3.capture3("sh", SCRIPT, folder)
    [out, err, status.success?]
  end

  def test_it_prints_the_version_of_the_ruby_in_the_app
    { %w[4 1 0] => "4.1.0", %w[4 1 1] => "4.1.1", %w[4 2 10] => "4.2.10" }.each do |(major, minor, teeny), version|
      app("lib/ruby/#{version}/x86_64-linux/rbconfig.rb" => rbconfig(major:, minor:, teeny:)) do |folder|
        assert_equal ["#{version}\n", "", true], ask(folder), version
      end
    end
  end

  # A preview's RUBY_VERSION is its release's, and its folder is named for
  # more than that.
  def test_a_previews_folder_is_named_for_more_than_its_version
    app("lib/ruby/4.1.0+8/arm64-darwin27/rbconfig.rb" => rbconfig) do |folder|
      assert_equal ["4.1.0\n", "", true], ask(folder)
    end
  end

  def test_a_gems_own_rbconfig_is_not_the_apps
    app("lib/ruby/4.1.0/x86_64-linux/rbconfig.rb" => rbconfig,
      "lib/ruby/gems/4.1.0/gems/odd-1.0.0/rbconfig.rb" => rbconfig(teeny: "9"),
      "lib/ruby/4.1.0/x86_64-linux/deeper/rbconfig.rb" => rbconfig(teeny: "8")) do |folder|
      assert_equal ["4.1.0\n", "", true], ask(folder)
    end
  end

  def test_it_fails_when_the_app_has_no_rbconfig
    app("lib/ruby/4.1.0/x86_64-linux/other.rb" => "") do |folder|
      out, err, success = ask(folder)

      assert_equal ["", false], [out, success]
      assert_includes err, "holds no one rbconfig.rb"
    end
  end

  def test_it_fails_when_the_app_has_two
    app("lib/ruby/4.1.0/x86_64-linux/rbconfig.rb" => rbconfig, "lib/ruby/4.1.1/x86_64-linux/rbconfig.rb" => rbconfig(teeny: "1")) do |folder|
      out, err, success = ask(folder)

      assert_equal ["", false], [out, success]
      assert_includes err, "holds no one rbconfig.rb"
    end
  end

  def test_it_fails_when_rbconfig_lacks_a_part_of_the_version
    app("lib/ruby/4.1.0/x86_64-linux/rbconfig.rb" => "module RbConfig\n  CONFIG[\"MAJOR\"] = \"4\"\n  CONFIG[\"MINOR\"] = \"1\"\nend\n") do |folder|
      out, err, success = ask(folder)

      assert_equal ["", false], [out, success]
      assert_includes err, "has no TEENY"
    end
  end
end
