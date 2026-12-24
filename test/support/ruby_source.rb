# frozen_string_literal: true

require "prism"

# What a Ruby file defines, refers to, and requires, read without running
# it. A constant's name in a reference is as written, beside the modules
# and classes around it, innermost last.
class RubySource < Prism::Visitor
  Reference = Data.define(:name, :nesting, :line) do
    # The names this reference may mean, the innermost first, as Ruby looks
    # a constant up.
    def candidates = [*nesting.reverse.map { |outer| "#{outer}::#{name}" }, name]
  end

  attr_reader :path, :definitions, :references

  # The Ruby files that loading +path+ loads, +path+ among them. The block
  # inside <tt>if $PROGRAM_NAME == __FILE__</tt> requires for +path+ alone,
  # which is the one Ruby was started on.
  def self.loaded_by(path, sources, found = {})
    return found.keys if found.key?(path)

    source = sources[path]
    found[path] = true
    source.requires(started: found.size == 1).each { |required| loaded_by(required, sources, found) }
    found.keys
  end

  # +library+ is the folder a require by name, such as
  # <tt>require "fledge"</tt>, finds its file in.
  def initialize(path, library:)
    super()
    @path = path
    @library = library
    @nesting = []
    @definitions = []
    @references = []
    @requires = []
    @program_requires = []
    @in_program = false
    visit(Prism.parse_file(path).value)
  end

  def requires(started:) = started ? @requires + @program_requires : @requires

  def visit_module_node(node) = define_scope(node)

  def visit_class_node(node)
    node.superclass&.accept(self)
    define_scope(node)
  end

  def visit_constant_write_node(node)
    @definitions << qualified(node.name.to_s)
    super
  end

  def visit_constant_read_node(node) = refer(node.name.to_s, node)

  def visit_constant_path_node(node) = refer(node.slice.delete_prefix("::"), node)

  def visit_if_node(node)
    outer = @in_program
    @in_program ||= node.predicate.slice.include?("$PROGRAM_NAME")
    super
    @in_program = outer
  end

  def visit_call_node(node)
    required = required_file(node)
    (@in_program ? @program_requires : @requires) << required if required
    super
  end

  private def define_scope(node)
    name = qualified(node.constant_path.slice)
    @definitions << name
    @nesting.push(name)
    node.body&.accept(self)
    @nesting.pop
  end

  private def qualified(name) = [@nesting.last, name].compact.join("::")

  private def refer(name, node)
    @references << Reference.new(name:, nesting: @nesting.dup, line: node.location.start_line)
  end

  # The file of this checkout that +node+ requires, or nil.
  private def required_file(node)
    feature = node.arguments&.arguments&.first
    return unless node.receiver.nil? && feature.is_a?(Prism::StringNode)

    folder = { require_relative: File.dirname(path), require: @library }[node.name]
    return unless folder

    file = File.expand_path("#{feature.unescaped.delete_suffix('.rb')}.rb", folder)
    file if File.file?(file)
  end
end
