# frozen_string_literal: true

RSpec.describe RuboCop::Haml::RubyExtractor do
  describe '.call' do
    subject do
      described_class.call(processed_source)
    end

    let(:processed_source) do
      RuboCop::ProcessedSource.new(
        source,
        3.3,
        file_path
      )
    end

    let(:file_path) do
      'dummy.haml'
    end

    let(:source) do
      <<~HAML
        a
        = b
      HAML
    end

    shared_examples 'generates' do |expected|
      it 'generates a valid Ruby program at the same position' do
        expect(subject.length).to eq(1)
        expect(subject[0][:offset]).to eq(0)
        expect(subject[0][:processed_source].file_path).to eq(file_path)
        expect(subject[0][:processed_source].raw_source.gsub(/ +$/, '')).to eq(expected.gsub(/^ {6}/, ''))
        expect(subject[0][:processed_source]).to be_valid_syntax
      end
    end

    context 'with other file' do
      let(:file_path) do
        'dummy.rb'
      end

      it { is_expected.to be_nil }
    end

    context 'with an explicit parser engine' do
      let(:processed_source) do
        RuboCop::ProcessedSource.new('= foo', 3.3, file_path, parser_engine: :parser_whitequark)
      end

      it 'uses the same parser engine for the extracted Ruby' do
        expect(subject.first[:processed_source].parser_engine).to eq(:parser_whitequark)
      end
    end

    context 'with output' do
      it_behaves_like 'generates', <<-RUBY

        b;
      RUBY
    end

    context 'with a semicolon after block parameters' do
      let(:source) do
        <<~HAML
          = helper do |i|;
            = i
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        helper do |i|;;
          i; end
      RUBY

      it 'maps the body to the template and prevents corrections to the inserted end' do
        ruby = subject.first[:processed_source]
        body = ruby.template_range(ruby.ast.body.source_range, processed_source.buffer)
        expect(body.source).to eq('i')
        expect([body.line, body.column]).to eq([2, 4])

        corrector = RuboCop::Cop::Corrector.new(ruby.buffer)
        corrector.remove(ruby.ast.loc.end)
        expect(ruby).not_to be_correctable(corrector)
      end
    end

    context 'with sibling branches inside a tag and a helper block' do
      let(:source) do
        <<~HAML
          %p(title=title)
            = link_to url do
              - if visible
                = label
              -# hidden
              - else
                = fallback
          = after
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
               title;
          link_to url do;
            if visible;
              label;

            else;
              fallback; end; end
        after;
      RUBY
    end

    context 'with interpolation in an HTML comment after CRLF' do
      let(:source) do
        "%p 日本語\r\n/ 日本語 \#{name}\r\n"
      end

      it_behaves_like 'generates', <<-RUBY

              name;
      RUBY
    end

    context 'with invalid indentation after Japanese text and CRLF' do
      let(:source) do
        "%div\r\n    %p 日本語\r\n  = b\r\n"
      end

      it 'reports the character range in the normalized template' do
        location = subject.first[:processed_source].diagnostics.first.location
        expect(source.gsub("\r\n", "\n")[location.begin_pos...location.end_pos]).to eq('=')
      end
    end

    context 'with block' do
      let(:source) do
        <<~HAML
          - array.each do |element| # comment
            = element
          %p
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        array.each do |element| # comment
          element; end

      RUBY
    end

    context 'with block of tag' do
      let(:source) do
        <<~HAML
          %p= foo do
            = b
          = c
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
          foo do;
          b; end
        c;
      RUBY
    end

    context 'with `if`, `elsif` and `else`' do
      let(:source) do
        <<~HAML
          - if a
            %p b
          - elsif c
            = d
          - else
            = e # comment
          = f
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        if a;

        elsif c;
          d;
        else;
          e # comment
      end
        f;
      RUBY
    end

    context 'with an attribute assignment and a comment before else' do
      let(:source) do
        <<~HAML
          - x.y = if a
            = b
          -# note
          - else
            = c
          = d
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        x.y = if a;
          b;

        else;
          c; end
        d;
      RUBY
    end

    context 'with an indexed assignment inside another condition' do
      let(:source) do
        <<~HAML
          - if a
            - x[0] = if b
              = c # tail
          = d
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        if a;
          x[0] = if b;
            c # tail
      end
      end
        d;
      RUBY
    end

    context 'with complete indexed assignments' do
      let(:source) do
        <<~HAML
          - x[0] = b if a
          - x[1] = if a then b else c end
          - x[2] = b # x[3] = if a
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        x[0] = b if a;
        x[1] = if a then b else c end;
        x[2] = b # x[3] = if a
      RUBY
    end

    context 'with `if` in one line' do
      let(:source) do
        <<~HAML
          - a = if b then c else d end
          = a
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        a = if b then c else d end;
        a;
      RUBY
    end

    context 'with nested `when`' do
      let(:source) do
        <<~HAML
          - case a
            - when b, c
              d
            - when e then f
          = g
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        case a;
          when b, c;

          when e then f; end
        g;
      RUBY
    end

    context 'with output of `if`' do
      let(:source) do
        <<~HAML
          = if a
            - b
          - else
            - c
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        if a;
          b;
        else;
          c; end
      RUBY
    end

    context 'with attributes and interpolations' do
      let(:source) do
        <<~HAML
          %a[b]{ c: yield }(e="\#{f}")= g
          あ \#{h} \#{{ i: 1 }}
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        [b]; { c: yield };     f;    g;
          h;   { i: 1 };
      RUBY
    end

    context 'with instance and global variables embedded in texts' do
      let(:source) do
        <<~'HAML'
          あ #@a と #{b}#$c
          %p{ d: e }#@f
          / #@g
          :javascript
            "#@h"
          \#@i
          あ \#@j
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
         @a;    b; $c;
        { d: e };@f;
         @g;

          @h;
        @i;

      RUBY
    end

    context 'with attributes by method call' do
      let(:source) do
        <<~HAML
          %p{ foo(1), a: b, **c }
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
          foo(1);    b;   c;
      RUBY
    end

    context 'with a conditional after a semicolon' do
      let(:source) do
        "- x = (b); if a\n  = c\n"
      end

      it_behaves_like 'generates', <<-RUBY
        x = (b); if a;
          c; end
      RUBY
    end

    context 'with arguments following a pipe after a method name' do
      let(:source) do
        "= foo |\n  a, |\n  b |\n"
      end

      it_behaves_like 'generates', <<-RUBY
        foo \\
        a,
        b  ;
      RUBY
    end

    context 'with a continued method call in attributes' do
      let(:source) do
        "%p{attrs( |\n  a: 1) } |\n"
      end

      it_behaves_like 'generates', <<-RUBY
         attrs(
        a: 1);
      RUBY
    end

    context 'with a heredoc at the end of a Ruby filter' do
      let(:source) do
        ":ruby\n  x = <<-TEXT\n    body\n  TEXT\n= x\n"
      end

      it_behaves_like 'generates', <<-RUBY

        x = <<-TEXT
          body
        TEXT
        x;
      RUBY
    end

    context 'with pipe multi-line' do
      let(:source) do
        <<~HAML
          = foo + |
            bar |
          = baz
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        foo +
        bar  ;
        baz;
      RUBY
    end

    context 'with a pipe followed by comma continuation' do
      let(:source) do
        <<~HAML
          = [1, |
            2]
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        [1,
        2];
      RUBY
    end

    context 'with a pipe continuation inside interpolation' do
      let(:source) do
        <<~'HAML'
          = "a"
          %p #{["b", |
            "c"]} |
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        "a";
           ["b",
        "c"];
      RUBY
    end

    context 'with a pipe continuation after block parameters' do
      let(:source) do
        <<~HAML
          = "a"
          = [1, |
            2].map do |x| |
            = x
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        "a";
        [1,
        2].map do |x|  ;
          x; end
      RUBY
    end

    context 'with Ruby pipes in a continued expression' do
      let(:source) do
        <<~HAML
          = [a | b, |
            c || d].map do |x |
            = x
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        [a | b,
        c || d].map do |x |;
          x; end
      RUBY
    end

    context 'with `:ruby` filter' do
      let(:source) do
        <<~HAML
          :ruby
            if a
              b
            end
          = c
        HAML
      end

      it_behaves_like 'generates', <<-RUBY

        if a
          b
        end;
        c;
      RUBY
    end

    context 'with omitted hash value at the end of a line' do
      let(:source) do
        <<~HAML
          = render a, b:
          = c
        HAML
      end

      it_behaves_like 'generates', <<-RUBY
        render a, b:;
        c;
      RUBY
    end
  end
end
