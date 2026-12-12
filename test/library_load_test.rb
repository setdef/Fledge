# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "rbconfig"

# CI's runtime build runs .github/scripts/fetch_pin.rb with a Ruby that
# has no bundle, and that script loads Fledge's lib/ through
# tasks/runtime_builder.rb. Only a build that rewrites a file needs
# patchelf, so loading lib/ must never require it. Each test runs a
# fresh Ruby in which requiring patchelf raises LoadError, as it does
# where its gem isn't installed.
class LibraryLoadTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  WITHOUT_PATCHELF = <<~RUBY
    Kernel.prepend(Module.new do
      def require(name) = (name == "patchelf") ? raise(LoadError, "cannot load such file -- patchelf") : super
    end)
  RUBY

  def load_without_patchelf(file)
    Open3.capture2e(RbConfig.ruby, "-e", "#{WITHOUT_PATCHELF}require #{File.join(ROOT, file).dump}")
  end

  def test_loading_the_library_does_not_require_patchelf
    out, status = load_without_patchelf("lib/fledge.rb")

    assert_predicate status, :success?, out
  end

  def test_loading_the_runtime_builder_does_not_require_patchelf
    out, status = load_without_patchelf("tasks/runtime_builder.rb")

    assert_predicate status, :success?, out
  end
end
