# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/checkout_runtimes"

# Which runtimes in a checkout's tmp/runtime the check before a push lets
# its integration tests take (tasks/checkout_runtimes.rb): those whose
# recorded key says a build made them from the checkout's files, in a
# checkout of its own with stand-ins for a build's archives.
class CheckoutRuntimesTest < Minitest::Test
  FILES = {
    "runtime/sources.yml" => "ruby: 4.1.0\n",
    "runtime/launcher/main.c" => "int main(void) { return 0; }\n",
    "tasks/runtime_builder.rb" => "# builder\n",
  }.freeze

  def setup
    @root = Dir.mktmpdir
    FILES.each { |name, text| write(name, text) }
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def write(name, text)
    path = File.join(@root, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  # Leaves an archive named +name+ in tmp/runtime, as a build of the
  # checkout's files as they are now does, with the record of its key.
  def leave_runtime(name, toolchain: { "cc --version" => "cc 14" })
    archive = "tmp/runtime/#{name}.tar.gz"
    write(archive, name)
    key = RuntimeBuilder::Key.new(root: @root, describing: "#{name} on this computer", toolchain:)
    write("tmp/runtime/#{name}#{RuntimeBuilder::Key::RECORD}", key.to_json)
    File.join(@root, archive)
  end

  def runtimes = CheckoutRuntimes.new(root: @root)

  def test_a_runtime_built_from_the_checkouts_files_is_in_the_folder
    archive = leave_runtime("fledge-runtime-1.0.0-x86_64-linux")

    runtimes.linked do |folder|
      assert_equal "fledge-runtime-1.0.0-x86_64-linux", File.read(File.join(folder, File.basename(archive)))
    end
    assert_empty runtimes.foreign
  end

  # The key's build and toolchain describe the computer: a Linux runtime
  # builds in a container whose compiler isn't the one this computer has.
  def test_a_runtime_built_with_another_toolchain_from_the_checkouts_files_is_in_the_folder
    archive = leave_runtime("fledge-runtime-1.0.0-x86_64-linux", toolchain: { "cc --version" => "gcc 12 in a container" })

    runtimes.linked { |folder| assert_path_exists File.join(folder, File.basename(archive)) }
  end

  # The case of #483: a launcher changed since the runtime was built, and
  # the runtime still holds the old one.
  def test_a_runtime_built_from_other_files_is_left_out_and_said_why
    stale = leave_runtime("fledge-runtime-1.0.0-x86_64-linux")
    write("runtime/launcher/main.c", "int main(void) { return 1; }\n")
    current = leave_runtime("fledge-runtime-1.0.0-x86_64-linux-optin")

    runtimes.linked do |folder|
      assert_equal [File.basename(current)], Dir.children(folder)
    end
    assert_equal({ stale => "its runtime sources changed since it was built" }, runtimes.foreign)
  end

  def test_the_folder_is_removed_and_the_runtimes_kept_once_the_block_ends
    archive = leave_runtime("fledge-runtime-1.0.0-x86_64-linux")

    folder = runtimes.linked { |linked| linked }

    refute_path_exists folder
    assert_path_exists archive
  end

  def test_a_record_whose_archive_is_gone_is_left_out
    File.delete(leave_runtime("fledge-runtime-1.0.0-x86_64-linux"))

    runtimes.linked { |folder| assert_empty Dir.children(folder) }
    assert_empty runtimes.foreign
  end

  def test_a_checkout_without_runtimes_has_an_empty_folder
    runtimes.linked { |folder| assert_empty Dir.children(folder) }
    assert_empty runtimes.foreign
  end
end
