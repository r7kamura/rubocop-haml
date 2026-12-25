# frozen_string_literal: true

require 'hamli'
require 'hamli/template_error'
require 'prism'

module RuboCop
  module Haml
    class RubyGenerator
      BLOCK_REGEXP = /
        \A(?:[\w@,\s]+(?:&&|\|\|)?=\s*)?(?:begin|case|if|unless)\b |
        \A(?:else|elsif|ensure|for|in|rescue|until|when|while)\b |
        \bdo\s*(?:\|[^|]*\|)?\s*(?:\#.*)?\z
      /x
      BRANCH_REGEXP = /\A(?:else|elsif|ensure|in|rescue|when)\b/
      DIRECTIVE_REGEXP = /\A\s*rubocop:/
      PIPE_REGEXP = /(?<=[ \t])\|(?=[ \t]*$)/

      # @return [Array<Array(Integer, Integer)>] Positions of Ruby in the template.
      attr_reader :chunks

      # @return [String]
      attr_reader :code

      # @return [RuboCop::Haml::SourceMap]
      attr_reader :source_map

      # @return [Array<String>] Inserted keywords, and `#` for comments that break the rendering.
      attr_reader :structure

      # @param [String] template
      def initialize(template)
        @template = template
        @chunks = []
        @directives = []
        @insertions = []
        @pipes = []
        @unsafe_comments = []
        result = ::Hamli.parse(template)
        raise ::Hamli::TemplateError, result.errors.first unless result.success?

        walk_multi(result.document.body)
        @chunks = @chunks.uniq.sort
        @structure = @insertions.map { |_, text| text[/\w+/] } + @unsafe_comments
        @code, @source_map = generate
      end

      private

      def add_attribute_expressions(
        begin_,
        end_
      )
        prefix = 'a('
        code = "#{prefix}#{@template[(begin_ + 1)...(end_ - 1)]}\n)"
        call = ::Prism.parse(code).value.statements.body.first
        return unless call.is_a?(::Prism::CallNode) && call.arguments

        call.arguments.arguments.flat_map { |node| expressions_in(node) }.each do |node|
          @chunks << [node.location.start_character_offset, node.location.end_character_offset].map do |offset|
            begin_ + 1 + offset - prefix.length
          end
        end
      end

      def add_pipes(
        begin_,
        end_,
        count: nil
      )
        @template[begin_...end_].scan(PIPE_REGEXP) do
          @pipes << (begin_ + ::Regexp.last_match.begin(0))
          break if count && (count -= 1).zero?
        end
      end

      # @return [String]
      def blanked_template
        result = @template.gsub(/[^\n]/, ' ')
        @chunks.each { |begin_, end_| result[begin_...end_] = @template[begin_...end_] }
        @pipes.each { |position| result[position] = ' ' }
        @directives.each { |begin_, text| result[begin_, text.length + 1] = "##{text}" }
        result
      end

      def ends_with_comment?(
        begin_,
        end_
      )
        line = @template[begin_...end_].lines.last.to_s
        line.include?('#') &&
          ::Prism.parse_comments(line).any? { |comment| comment.location.end_offset == line.bytesize }
      end

      # @return [Array<Prism::Node>]
      def expressions_in(node)
        case node
        when ::Prism::AssocNode
          node.value.is_a?(::Prism::ImplicitNode) ? [] : [node.value]
        when ::Prism::KeywordHashNode
          node.elements.flat_map { |element| expressions_in(element) }
        when ::Prism::AssocSplatNode
          [node.value].compact
        else
          [node]
        end
      end

      def generate
        ruby = blanked_template
        insert_separators(ruby)
        insertions = @insertions.each_with_index.sort_by { |(position, _), index| [position, index] }.map(&:first)
        SourceMap.build(ruby, insertions)
      end

      def hash?(code)
        ::Prism.parse_success?("def a\n#{code}\nend")
      end

      def insert_end(index)
        chunk = @chunks.drop(index).max_by(&:last)
        @insertions << [chunk.last, ends_with_comment?(*chunk) ? "\nend" : '; end']
      end

      def insert_separators(ruby)
        inserted = @insertions.to_h
        @chunks.each do |begin_, end_|
          next if inserted.key?(end_) || ends_with_comment?(begin_, end_)

          if ruby[end_] == ' '
            ruby[end_] = ';'
          else
            @insertions << [end_, ruby[end_] == "\n" ? ';' : '; ']
          end
        end
      end

      # @return [Boolean]
      def interpolation?(begin_)
        @template[[begin_ - 2, 0].max...begin_] == '#{'
      end

      # @param [String, nil] code
      # @return [Boolean]
      def opens_block?(code)
        code.to_s.match?(BLOCK_REGEXP) && !::Prism.parse_success?(code)
      end

      def bounds(location)
        [location.start_character_offset, location.end_character_offset]
      end

      def walk(node)
        case node
        when ::Hamli::HashAttributesNode
          walk_attributes(node)
        when ::Hamli::FilterNode
          node.name == 'ruby' ? walk_ruby_filter(node) : node.each_child { |child| walk(child) }
        when ::Hamli::InterpolatedTextNode
          add_pipes(*bounds(node.location)) if node.multiline
          walk_multi(node.body)
        when ::Hamli::ObjectReferenceNode
          @chunks << bounds(node.location)
        when ::Hamli::RubyExpressionNode
          walk_position(node)
        when ::Hamli::TagNode
          node.attributes.each { |attribute| walk(attribute) }
          walk_multi(node.body)
        when ::Hamli::ContainerNode
          walk(node.content) if node.is_a?(::Hamli::HtmlCommentNode) && node.content
          walk_multi(node.body)
        else
          node.each_child { |child| walk(child) }
        end
      end

      def walk_attributes(node)
        begin_, end_ = bounds(node.location)
        code = node.slice
        if hash?(code)
          @chunks << [begin_, end_]
        elsif code.match?(PIPE_REGEXP) && hash?(code.gsub(PIPE_REGEXP, ' '))
          add_pipes(begin_, end_)
          @chunks << [begin_, end_]
        else
          add_attribute_expressions(begin_, end_)
        end
      end

      def walk_comment(node)
        text = node.slice.lines.first.chomp[2..]
        @directives << [node.location.start_character_offset + 1, text] if text.match?(DIRECTIVE_REGEXP)
      end

      def walk_multi(nodes)
        block_index = nil
        nodes.each do |node|
          next walk_comment(node) if node.is_a?(::Hamli::HamlCommentNode)

          branch = node.is_a?(::Hamli::ControlNode) && node.ruby_source.match?(BRANCH_REGEXP)
          if block_index && !branch
            insert_end(block_index)
            block_index = nil
          end
          next walk(node) unless node.is_a?(::Hamli::ScriptNode)

          index = block_index || @chunks.length
          walk_position(node)
          block_index = opens_block?(node.ruby_source) && (block_index || !branch) ? index : nil
        end
        insert_end(block_index) if block_index
      end

      def walk_position(node)
        begin_, end_ = bounds(node.content_location)
        end_ -= 1 while end_ > begin_ && @template[end_ - 1].match?(/\s/)
        @chunks << [begin_, end_]
        @unsafe_comments << '#' if interpolation?(begin_) && ends_with_comment?(begin_, end_)
        return unless node.is_a?(::Hamli::ScriptNode)

        if @template[end_ - 1] == '|'
          count = node.slice.count('|') - node.ruby_source.count('|')
          add_pipes(begin_, end_, count:) if count.positive?
        end
        walk_multi(node.body)
      end

      def walk_ruby_filter(node)
        begin_, end_ = bounds(node.location)
        newline = @template.index("\n", begin_)
        @chunks << [newline + 1, end_] if newline && newline < end_
      end
    end
  end
end
