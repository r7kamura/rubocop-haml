# frozen_string_literal: true

module RuboCop
  module Haml
    autoload :HamlSource, 'rubocop/haml/haml_source'
    autoload :InvalidHamlSource, 'rubocop/haml/invalid_haml_source'
    autoload :RubyExtractor, 'rubocop/haml/ruby_extractor'
    autoload :RubyGenerator, 'rubocop/haml/ruby_generator'
    autoload :SourceMap, 'rubocop/haml/source_map'
  end
end

require_relative 'haml/cop'
require_relative 'haml/corrector'
require_relative 'haml/plugin'
require_relative 'haml/syntax'
require_relative 'haml/version'
