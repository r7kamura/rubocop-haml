# frozen_string_literal: true

require 'hamli'
require 'rubocop'

module RuboCop
  module Haml
    # Extract Ruby codes from Haml template.
    class RubyExtractor
      class << self
        # @param [RuboCop::ProcessedSource] processed_source
        # @return [Array<Hash>, nil]
        def call(processed_source)
          return unless processed_source.path&.end_with?('.haml')

          [
            {
              offset: 0,
              processed_source: haml_source(processed_source)
            }
          ]
        end

        private

        # @return [RuboCop::ProcessedSource]
        def haml_source(processed_source)
          HamlSource.new(processed_source)
        rescue ::Hamli::Errors::HamlSyntaxError => e
          InvalidHamlSource.new(processed_source, e)
        end
      end
    end
  end
end
