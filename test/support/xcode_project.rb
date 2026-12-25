# frozen_string_literal: true

require "json"

# What a test reads of an Xcode project's file, in the form Xcode writes
# it: an object a line or a block of its own, and a setting a line.
module XcodeProjectFile
  # The build settings of the target +target+ of the project file +text+,
  # by its configuration's name, a setting's value a String or an Array.
  def xcode_settings(text, target)
    listed = text[%r{/\* Begin XCBuildConfiguration section \*/.*}m] || text
    objects = xcode_objects(text)
    found = objects.values.find { |body| body.include?("isa = PBXNativeTarget;") && body.match?(/^\t+name = "?#{Regexp.escape(target)}"?;/) }
    configurations = objects.fetch(found[/buildConfigurationList = (\w+)/, 1])
    configurations[/buildConfigurations = \((.*?)\);/m, 1].scan(/\b\h{24}\b/).to_h do |id|
      body = objects.fetch(id)
      [body[/name = "?(\w+)"?;\n/, 1], xcode_build_settings(body)]
    end
  end

  # Each object of +text+ by its ID.
  def xcode_objects(text)
    text.scan(%r{^\t\t(\h{24})(?: /\*.*?\*/)? = (\{[^\n]*\}|\{\n.*?\n\t\t\});$}m).to_h
  end

  private def xcode_build_settings(body)
    block = body[/buildSettings = \{\n(.*?)\n\t+\};/m, 1]
    block.scan(/^\t+("[^"]*"|[^\s=]+) = (\(.*?\n\t+\)|.*?);$/m).to_h do |key, value|
      [xcode_value(key), value.start_with?("(") ? value.scan(/^\t+(.*),$/).map { |(item)| xcode_value(item) } : xcode_value(value)]
    end
  end

  private def xcode_value(text)
    text.start_with?('"') ? JSON.parse(text) : text
  end
end
