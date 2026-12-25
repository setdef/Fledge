# frozen_string_literal: true

require "yaml"
require_relative "../command"
require_relative "../error"
require_relative "ios_host_spec"

module Fledge
  class MobileProject
    # Has XcodeGen write an iOS project's Xcode project from its
    # <tt>project.yml</tt>, once a host's <tt>project.yml</tt> is one that
    # keeps Fledge's part, IOS::SPEC.
    #
    # XcodeGen (https://github.com/yonaskolb/XcodeGen) merges a
    # <tt>project.yml</tt> over IOS::SPEC without a word of what it left
    # out (IOSHostSpec), so this class looks first, and refuses a host
    # whose app would be built otherwise than Fledge wrote it.
    #
    # Use it from MobileProject::IOS, once the marks are filled.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   xcodegen = Fledge::MobileProject::IOSXcodeGen.new("dist/Hello-ios", app_name: "Hello", spec_name: "host/ios/project.yml")
    #   xcodegen.call # writes dist/Hello-ios/Hello.xcodeproj
    #--
    # SPDX-SnippetEnd
    #++
    class IOSXcodeGen
      # How to get XcodeGen, for the message when it is missing.
      INSTALL = "Install XcodeGen, which writes the Xcode project of a host with a project.yml: brew install xcodegen, or its " \
        "release from https://github.com/yonaskolb/XcodeGen/releases. It publishes XcodeGen for macOS alone, so write such a " \
        "project on a Mac."

      # [project] The folder of the project Fledge wrote.
      # [app_name] The app's name, which names its target.
      # [spec_name] What a message calls the project's <tt>project.yml</tt>,
      #             such as the host's.
      def initialize(project, app_name:, spec_name:)
        @project = project
        @app_name = app_name
        @spec_name = spec_name
      end

      # Checks <tt>project.yml</tt> and has XcodeGen write the Xcode
      # project. Raises Fledge::Error when the file would leave out a part
      # of IOS::SPEC or a framework of Ruby's, or XcodeGen fails or is
      # missing.
      def call
        check_host_spec
        check_ruby_frameworks
        Command.run("xcodegen", "generate", "--quiet", "--spec", File.join(@project, "project.yml"), "--project", @project, install: INSTALL)
      end

      # Raises Fledge::Error when a target of <tt>project.yml</tt> lists
      # <tt>FledgeRuby.xcframework</tt>, which the runtime does not hold
      # (#refuse_xcframework); or builds IOS::FRAMEWORK into an app without
      # embedding IOS::OUTFIT_FRAMEWORK, which FledgeRuby links: the app
      # would stop as it starts, since iOS's loader would find no
      # OutfittedRuby in it.
      private def check_ruby_frameworks
        spec = load_spec("project.yml")
        targets = spec.is_a?(Hash) ? spec["targets"] : nil
        listed = targets.is_a?(Hash) ? targets : {} # : Hash[untyped, untyped]
        nothing = {} # : Hash[String, untyped]
        included = IOSHostSpec.new(spec, fledge: nothing).includes?
        listed.each { |name, target| check_target_frameworks(name.to_s, target, included:) if target.is_a?(Hash) }
      end

      private def check_target_frameworks(name, target, included:)
        listed = Array(target["dependencies"]).grep(Hash) # : Array[Hash[String, untyped]]
        refuse_xcframework(name, included:) if listed.any? { |dependency| dependency["framework"] == "#{IOS::FRAMEWORK}.xcframework" }
        return unless target["type"] == "application" && listed.any? { |dependency| dependency["target"] == IOS::FRAMEWORK }

        outfit = listed.select { |dependency| dependency["framework"] == IOS::OUTFIT_FRAMEWORK }
        return if outfit.any? && outfit.all? { |dependency| dependency["embed"] == true }

        raise Error, "#{@spec_name} builds #{IOS::FRAMEWORK}, which links #{IOS::OUTFIT_FRAMEWORK}, into an app that does not embed it: add " \
          "- framework: #{IOS::OUTFIT_FRAMEWORK} with embed: true to the app's target"
      end

      # Refuses the dependency of the target +name+ on FledgeRuby.xcframework,
      # which a host from before FledgeRuby was a target of the project
      # lists, with the line to write: a <tt>project.yml</tt> that includes
      # IOS::SPEC (+included+) names the target IOS::FRAMEWORK in its place,
      # but for the app's own target, which IOS::SPEC gives it already, and
      # one that doesn't is a copy of Fledge's template, whose build phase
      # would make no framework of any extension.
      private def refuse_xcframework(name, included:)
        old = "- framework: #{IOS::FRAMEWORK}.xcframework"
        start = "#{@spec_name}: #{name} depends on #{IOS::FRAMEWORK}.xcframework, which the runtime does not hold."
        unless included
          raise Error, "#{start} This file is a copy of fledge's template: in its place, write a project.yml with " \
            "include: [#{IOS::SPEC}] and only what your host adds"
        end

        raise Error, "#{start} Take the line #{old} out: #{IOS::SPEC} gives #{name} #{IOS::FRAMEWORK} already" if name == @app_name

        raise Error, "#{start} In place of the line #{old}, write - target: #{IOS::FRAMEWORK}"
      end

      # Raises Fledge::Error when <tt>project.yml</tt> includes IOS::SPEC
      # and gives a list or mapping of IOS::SPEC's as another kind of value,
      # or with <tt>:REPLACE</tt>, which XcodeGen would take in place of
      # Fledge's (IOSHostSpec).
      private def check_host_spec
        replaced = IOSHostSpec.new(load_spec("project.yml"), fledge: load_spec(IOS::SPEC)).replaced
        return if replaced.empty?

        raise Error, "#{@spec_name} gives #{replaced.join(', ')} in place of #{IOS::SPEC}'s, and XcodeGen would leave out fledge's " \
          "values: give a list where #{IOS::SPEC} has a list, and a mapping where it has a mapping, without :REPLACE, so that " \
          "XcodeGen adds yours to fledge's"
      end

      # The spec at +path+ in the project, as YAML reads it, anchors and
      # aliases included, which XcodeGen reads too; or +nil+ for a file
      # that isn't YAML or isn't a file, as a host's folder, or link to
      # nothing, at +path+ isn't, which XcodeGen then refuses with its own
      # message.
      private def load_spec(path)
        YAML.safe_load_file(File.join(@project, path), aliases: true)
      rescue Psych::SyntaxError, SystemCallError
        nil
      end
    end
  end
end
