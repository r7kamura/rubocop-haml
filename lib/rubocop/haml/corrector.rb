# frozen_string_literal: true

require 'rubocop'

module RuboCop
  module Haml
    module Corrector
      def initialize(source)
        processed_source = source.respond_to?(:processed_source) ? source.processed_source : source
        @haml_source = processed_source if processed_source.is_a?(HamlSource)
        super
      end

      def empty?
        super || (!@haml_source.nil? && !@haml_source.correctable?(self))
      end

      def import!(
        other,
        offset: 0
      )
        haml_source = other.haml_source
        return super unless haml_source
        return self if other.as_replacements.empty?

        correction = haml_source.template_corrector(other, source_buffer)
        raise ::Parser::ClobberingError unless correction
        raise ::Parser::ClobberingError unless haml_source.safe?(merge(correction).as_replacements)

        merge!(correction)
      end

      def merge!(other)
        return import!(other) if other.haml_source && !source_buffer.equal?(other.source_buffer)

        super
      end

      protected

      attr_reader :haml_source
    end
    ::RuboCop::Cop::Corrector.prepend(Corrector)
  end
end
