# frozen_string_literal: true

require 'hamli'
require 'hamli/template_error'
require 'prism'

module RuboCop
  module Haml
    class RubyGenerator
      BLOCK_REGEXP = /
        (?:\A|[=;]\s*)(?:begin|case|if|unless)\b |
        \A(?:else|elsif|ensure|for|in|rescue|until|when|while)\b |
        \bdo\s*(?:\|[^|]*\|)?\s*(?:;\s*)?(?:\#.*)?\z
      /x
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
        @continuation_commas = []
        @directives = []
        @insertions = []
        @pipes = []
        @line_continuations = []
        @heredoc_ends = []
        @unsafe_comments = []
        result = ::Hamli.parse(template)
        raise ::Hamli::TemplateError, result.errors.first unless result.success?

        walk_children(result.document)
        @chunks = @chunks.uniq.sort
        @structure = @insertions.map { |_, text| text[/\w+/] } + @unsafe_comments
        @code, @source_map = generate
      end

      def continuation_comma?(position)
        @continuation_commas.include?(position)
      end

      private

      def add_attribute_expressions(
        begin_,
        end_
      )
        prefix = 'a('
        code = "#{prefix}#{@template[(begin_ + 1)...(end_ - 1)]}\n)"
        if code.match?(PIPE_REGEXP) && !::Prism.parse_success?(code)
          joined = code.gsub(PIPE_REGEXP, ' ')
          if ::Prism.parse_success?(joined)
            add_pipes(begin_, end_)
            code = joined
          end
        end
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
        @line_continuations.each { |position| result[position] = '\\' }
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

      def line_ending_required?(begin_, end_)
        @heredoc_ends.include?(end_) || ends_with_comment?(begin_, end_)
      end

      def insert_end(index)
        chunk = @chunks.drop(index).max_by(&:last)
        @insertions << [chunk.last, line_ending_required?(*chunk) ? "\nend" : '; end']
      end

      def insert_separators(ruby)
        inserted = @insertions.to_h
        @chunks.each do |begin_, end_|
          next if inserted.key?(end_) || line_ending_required?(begin_, end_)

          if ruby[end_] == ' '
            ruby[end_] = ';'
          else
            @insertions << [end_, ruby[end_] == "\n" ? ';' : '; ']
          end
        end
      end

      # @param [String, nil] code
      # @return [Boolean]
      def opens_block?(code)
        code.to_s.match?(BLOCK_REGEXP) && !::Prism.parse_success?(code)
      end

      def bounds(location)
        [location.start_character_offset, location.end_character_offset]
      end

      def script?(node)
        node.is_a?(::Hamli::ControlNode) || node.is_a?(::Hamli::OutputNode)
      end

      def walk(node)
        case node
        when ::Hamli::HashAttributesNode
          walk_attributes(node)
        when ::Hamli::FilterNode
          node.name == 'ruby' ? walk_ruby_filter(node) : walk_children(node)
        when ::Hamli::InterpolatedTextNode
          add_pipes(*bounds(node.location)) if node.multiline
          walk_children(node)
        when ::Hamli::ObjectReferenceNode
          @chunks << bounds(node.location)
        when ::Hamli::InterpolationNode, ::Hamli::RubyExpressionNode
          walk_position(node)
        else
          walk_children(node)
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

      def walk_children(parent)
        block_index = nil
        parent.each_child do |node|
          next walk_comment(node) if node.is_a?(::Hamli::HamlCommentNode)

          branch = node.is_a?(::Hamli::ControlNode) && node.continuation?
          if block_index && !branch
            insert_end(block_index)
            block_index = nil
          end
          next walk(node) unless script?(node)

          index = block_index || @chunks.length
          walk_position(node)
          walk_children(node)
          block_index = opens_block?(node.ruby_source) && (block_index || !branch) ? index : nil
        end
        insert_end(block_index) if block_index
      end

      def walk_position(node)
        begin_, end_ = bounds(node.content_location)
        end_ -= 1 while end_ > begin_ && @template[end_ - 1].match?(/\s/)
        @chunks << [begin_, end_]
        @unsafe_comments << '#' if node.is_a?(::Hamli::InterpolationNode) && ends_with_comment?(begin_, end_)
        return unless script?(node)

        @template[begin_...end_].scan(/,[ \t]*\n/) do
          @continuation_commas << (begin_ + ::Regexp.last_match.begin(0))
        end
        count = node.slice.count('|') - node.ruby_source.count('|')
        return unless count.positive?

        add_pipes(begin_, end_, count:)
        protect_continuation_comma(begin_, end_)
        if (match = @template[begin_...end_].match(/\A[\w.]+[ \t]+\|[ \t]*\n/))
          @line_continuations << (begin_ + match.end(0) - 2)
        end
      end

      def protect_continuation_comma(begin_, end_)
        return if @template[end_ - 1] == '|'

        match = @template[begin_...@pipes.last].match(/,[ \t]+\z/)
        @continuation_commas << (begin_ + match.begin(0)) if match
      end

      def walk_ruby_filter(node)
        begin_, end_ = bounds(node.location)
        newline = @template.index("\n", begin_)
        return unless newline && newline < end_

        @chunks << [newline + 1, end_]
        code = @template[(newline + 1)...end_]
        return unless code.include?('<<')

        @heredoc_ends << end_ if ::Prism.lex(code).value.any? do |token,|
          token.type == :HEREDOC_END && token.location.end_offset == code.bytesize
        end
      end
    end
  end
end
