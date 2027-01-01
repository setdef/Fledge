# frozen_string_literal: true

require_relative "refusals"

module Fledge
  class Linkage
    class PassedOverRefusals < Refusals # :nodoc:
      RPATH = "@rpath/"

      def initialize(os, loaded)
        super(os)
        @loaded = loaded
      end

      def of(label, path, failures)
        failures.group_by(&:first).values.flat_map do |alike|
          told = passed_over(alike.map { |_, library| library.to_s })
          super(label, path, alike).map { |refusal| [refusal, *told].join(" ") }
        end
      end

      # Files that one dependency has to change in the same way are one
      # sentence, as the copies of a DLL for other Rubies are.
      private def passed_over(needs)
        found = needs.flat_map { |need| @loaded.passed_over(need).map { |file| [file, advice(file, need)] } } # : Array[[PassedOver, [String, String]]]
        found.group_by { |file, (fault, remedy)| [file.label, fault, remedy] }.map do |(label, fault, remedy), files|
          "The gem depends on #{label}, but fledge doesn't accept its #{LibraryList.new(files.map { |file, _| file.path })}#{fault}. Or #{remedy}."
        end
      end

      # Why +file+ doesn't count for +need+, and what would make it count.
      private def advice(file, need)
        case Binary::LOADED_BY.fetch(@os)
        when :pe then [", built for another Ruby", "use a version of #{file.gem} with DLLs for the app's Ruby"]
        when :elf then soname(file, need)
        else install_name(file, need)
        end
      end

      private def soname(file, need)
        [file.name ? ", whose SONAME is #{file.name}" : " without a SONAME", "build #{file.gem} so that the library's SONAME is #{need}"]
      end

      # dyld goes by an install name only for a need that begins with @rpath/,
      # so either the library or the file that needs it may have the wrong one.
      private def install_name(file, need)
        given = file.name
        fault = given ? ", whose install name is #{given}" : " without an install name"
        rename = "build #{file.gem} so that the library's install name is"
        return [fault, "#{rename} #{need}"] if need.start_with?(RPATH)
        return [fault, "build the gem so that the file needs #{given}"] if given&.start_with?(RPATH)

        fault = ", whose install name doesn't begin with #{RPATH}" if given
        [fault, "#{rename} #{RPATH}#{File.basename(need)}, and the gem so that the file needs that name"]
      end
    end
  end
end
