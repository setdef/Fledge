# frozen_string_literal: true

require "digest"
require "prism"

# The digests of one Ruby file's code, for the check before a push
# (tasks/integration_passes.rb): one of its outline, which is every token
# outside its methods' definitions and the name of each method it defines,
# and one of each method's definition, with the names of the classes and
# modules around it. The names count for the outline because Ruby calls
# a method by its name: a method added can override one that a test ran,
# and Minitest runs every method whose name starts with test_, so adding,
# removing, or renaming a method can change what any test that loaded the
# file runs, though no method it ran changed. Comments and
# blank lines count for neither, except the magic comments Ruby reads,
# so a test that ran a method depends on that method's digest, and a test
# that only loaded the file on the outline's.
class SourceDigest
  # Tokens that change nothing Ruby runs. A comment counts as a newline (#digest).
  IGNORED = %i[IGNORED_NEWLINE EMBDOC_BEGIN EMBDOC_LINE EMBDOC_END EOF].freeze

  # The digests of +source+, a Ruby file's text.
  def initialize(source)
    @source = source
  end

  # The digest of every token outside the definitions of methods, with the
  # magic comments and the name of each method, in the order they appear.
  def outline
    @outline ||= digest(parse.magic_comments.map { |comment| "#{comment.key}:#{comment.value}" } + definitions.map(&:last), owned.fetch(nil, []))
  end

  # The digest of each method's definition, by the line and column where
  # it starts, as Ruby's Coverage reports a method.
  def methods
    @methods ||= definitions.to_h do |node, nesting|
      location = node.location
      within = owned.fetch(outermost(location.start_offset)).select { |token, _| inside?(token, location) }
      [[location.start_line, location.start_column], digest([nesting], within)]
    end
  end

  private def parse = @parse ||= Prism.parse(@source)

  private def tokens
    @tokens ||= Prism.lex(@source).value.reject { |token, _| IGNORED.include?(token.type) }
  end

  private def inside?(token, location) = token.location.start_offset.between?(location.start_offset, location.end_offset - 1)

  # The tokens in lexing order, by the outermost method definition each is
  # in, or nil, so that a file of many methods takes one pass over its
  # tokens and not a pass for each method.
  private def owned
    @owned ||= tokens.group_by { |token, _| outermost(token.location.start_offset) }
  end

  # The index among the outermost definitions (#outer) of the one around
  # +offset+, or nil.
  private def outermost(offset)
    index = outer.bsearch_index { |location| location.end_offset > offset }
    index if index && outer[index].start_offset <= offset
  end

  # Where each definition that no other contains is, in order: two
  # definitions are apart or one holds the other, so these never overlap.
  private def outer
    @outer ||= definitions.map { |node, _| node.location }.sort_by(&:start_offset).each_with_object([]) do |location, kept|
      kept << location unless kept.last && location.start_offset < kept.last.end_offset
    end
  end

  # Each method's definition and the names of what it is defined in.
  private def definitions
    @definitions ||= [].tap { |found| collect(parse.value, [], found) }
  end

  private def collect(node, nesting, found)
    case node
    when Prism::DefNode
      found << [node, (nesting + [node.receiver ? ".#{node.name}" : "##{node.name}"]).join]
    when Prism::ClassNode, Prism::ModuleNode
      nesting += ["::#{node.constant_path.slice}"]
    when Prism::SingletonClassNode
      nesting += ["<<#{node.expression.slice}"]
    end
    node.compact_child_nodes.each { |child| collect(child, nesting, found) }
  end

  # Prism 1.9 ends a comment's token with the newline after it, where a
  # statement ends, and Prism 2 gives that newline a separate token, so
  # a comment counts as a newline, and a run of newlines as one.
  private def digest(heads, tokens)
    words = tokens.map { |token, _| (token.type == :COMMENT || token.type == :NEWLINE) ? "NEWLINE" : "#{token.type} #{token.value}" }
    words = words.chunk_while { |a, b| a == "NEWLINE" && b == "NEWLINE" }.map(&:first)
    words.shift while words.first == "NEWLINE"
    words.pop while words.last == "NEWLINE"
    Digest::SHA256.hexdigest([*heads, *words].join("\n"))
  end
end
