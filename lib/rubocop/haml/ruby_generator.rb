# frozen_string_literal: true

require 'hamli'
require 'prism'

module RuboCop
  module Haml
    class RubyGenerator
      BLOCK_REGEXP = /
        \A(?:[\w@,\s]+=\s*)?(?:begin|case|if|unless)\b |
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
      # @param [String] path
      def initialize(
        template,
        path
      )
        @template = template
        @chunks = []
        @directives = []
        @insertions = []
        @pipes = []
        @unsafe_comments = []
        walk(::Hamli::Filters::Interpolation.new.call(::Hamli::Parser.new(file: path).call(template)))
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
        end_
      )
        @template[begin_...end_].scan(PIPE_REGEXP) { @pipes << (begin_ + ::Regexp.last_match.begin(0)) }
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

      # @return [Array, nil] Node of `- a` or `= a`.
      def script_in(node)
        node[4] if node[0..1] == %i[hamli position] && node[4].is_a?(::Array)
      end

      def walk(node)
        return unless node.is_a?(::Array)

        if node[0] == :multi
          walk_multi(node.drop(1))
        elsif node[0..1] == %i[hamli position]
          index = @chunks.length
          walk_position(node)
          insert_end(index) if opens_block?(script_in(node)&.at(3))
        elsif node[0..1] == %i[hamli ruby_attributes]
          walk_attributes(node[2])
        elsif node[0..2] == [:hamli, :filter, 'ruby']
          walk_ruby_filter(node[3])
        else
          node.each { |child| walk(child) }
        end
      end

      def walk_attributes(node)
        _, _, begin_, end_, code = node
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
        @directives << [node[2] - 1, node[4]] if node[4].match?(DIRECTIVE_REGEXP)
      end

      def walk_multi(nodes)
        block_index = nil
        nodes.each do |node|
          next walk_comment(node) if node[0..1] == %i[hamli comment]

          script = script_in(node)
          branch = script && script[1] == :control && script[3].match?(BRANCH_REGEXP)
          if block_index && node[0] != :newline && !branch
            insert_end(block_index)
            block_index = nil
          end
          next walk(node) unless script

          index = block_index || @chunks.length
          walk_position(node)
          block_index = opens_block?(script[3]) && (block_index || !branch) ? index : nil
        end
        insert_end(block_index) if block_index
      end

      def walk_position(node)
        _, _, begin_, end_, inner = node
        end_ -= 1 while end_ > begin_ && @template[end_ - 1].match?(/\s/)
        add_pipes(begin_, end_) if inner.is_a?(::Array) && @template[end_ - 1] == '|' && !inner[3].end_with?('|')
        @chunks << [begin_, end_]
        @unsafe_comments << '#' if interpolation?(begin_) && ends_with_comment?(begin_, end_)
        walk(inner[4]) if inner.is_a?(::Array)
      end

      def walk_ruby_filter(node)
        lines = node.grep(::Array).select { |child| child[1] == :interpolate }
        return if lines.empty?

        begin_ = (@template.rindex("\n", lines.first[2] - 1) || -1) + 1
        @chunks << [begin_, lines.last[3]]
      end
    end
  end
end
