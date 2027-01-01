# frozen_string_literal: true

module Fledge
  class Linkage
    class LibraryList # :nodoc:
      def initialize(names)
        @names = names
      end

      def to_s
        *rest, last = @names
        case rest.size
        when 0 then last.to_s
        when 1 then "#{rest.first} and #{last}"
        else "#{rest.join(', ')}, and #{last}"
        end
      end

      def them
        one_or_many("it", "them")
      end

      def are
        one_or_many("is", "are")
      end

      def they_are
        one_or_many("it is", "they are")
      end

      def the_libraries
        one_or_many("the library", "the libraries")
      end

      private def one_or_many(one, many)
        @names.one? ? one : many
      end
    end
  end
end
