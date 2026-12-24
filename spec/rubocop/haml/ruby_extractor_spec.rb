# frozen_string_literal: true

RSpec.describe RuboCop::Haml::RubyExtractor do
  describe '.call' do
    subject do
      described_class.call(processed_source)
    end

    let(:processed_source) do
      RuboCop::ProcessedSource.new(
        source,
        3.1,
        file_path
      )
    end

    let(:file_path) do
      'dummy.haml'
    end

    context 'with a hash literal in an interpolation' do
      let(:source) do
        "%p \#{{a: 1}}"
      end

      it 'extracts the hash including both braces at its original offset' do
        result = subject.first
        expect(result[:processed_source].raw_source).to eq('{a: 1}')
        expect(result[:offset]).to eq(5)
      end
    end

    context 'with CRLF line endings' do
      let(:source) do
        "= foo\r\n= a+1\r\n"
      end

      it 'reports offsets relative to the normalized source buffer' do
        result = subject.last
        expect(result[:offset]).to eq(8)
        expect(result[:processed_source].raw_source).to eq('a+1')
      end
    end

    context 'with valid condition' do
      let(:source) do
        <<~HAML
          a
          = b
          - array.each do |element|
            = element
        HAML
      end

      it 'returns Ruby codes with offset' do
        result = subject
        expect(result.length).to eq(3)
        expect(result[0][:processed_source].raw_source).to eq('b')
        expect(result[0][:offset]).to eq(4)
        expect(result[0][:processed_source].file_path).to eq(file_path)
        expect(result[1][:processed_source].raw_source).to eq('array.each')
        expect(result[1][:offset]).to eq(8)
        expect(result[2][:processed_source].raw_source).to eq('element')
        expect(result[2][:offset]).to eq(36)
      end
    end

    context 'with an explicit parser engine' do
      let(:processed_source) do
        RuboCop::ProcessedSource.new('= foo', 3.3, file_path, parser_engine: :parser_whitequark)
      end

      it 'uses the same parser engine for the extracted Ruby' do
        expect(subject.first[:processed_source].parser_engine).to eq(:parser_whitequark)
      end
    end

    context 'with trailing code comments after do block' do
      let(:source) do
        <<~HAML
          - array.each do |element| # code comment
            = element
        HAML
      end

      it 'returns Ruby codes with offset' do
        result = subject
        expect(result.length).to eq(2)
        expect(result[0][:processed_source].raw_source).to eq('array.each')
        expect(result[0][:offset]).to eq(2)
        expect(result[1][:processed_source].raw_source).to eq('element')
        expect(result[1][:offset]).to eq(45)
      end
    end

    context 'with `foo(bar)do`' do
      let(:source) do
        <<~HAML
          - foo(bar)do
        HAML
      end

      it 'returns `foo(bar)` part' do
        result = subject
        expect(result.length).to eq(1)
        expect(result[0][:processed_source].raw_source).to eq('foo(bar)')
      end
    end

    context 'with `else`' do
      let(:source) do
        <<~HAML
          - else
        HAML
      end

      it 'returns Ruby codes with offset' do
        result = subject
        expect(result.length).to eq(1)
        expect(result[0][:processed_source].raw_source).to eq('')
        expect(result[0][:offset]).to eq(6)
      end
    end
  end
end
