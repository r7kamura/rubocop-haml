# frozen_string_literal: true

require 'open3'
require 'tmpdir'

RSpec.describe RuboCop::Haml::HamlSource do
  let(:directory) do
    Dir.mktmpdir
  end

  before do
    File.write("#{directory}/.rubocop.yml", <<~YAML)
      plugins:
        - rubocop-haml
      AllCops:
        NewCops: enable
        SuggestExtensions: false
        TargetRubyVersion: 3.3
    YAML
  end

  after do
    FileUtils.remove_entry(directory)
  end

  def autocorrect(
    template,
    *
  )
    inspect_template(template, '-A', *)
    File.binread("#{directory}/dummy.haml").force_encoding(Encoding::UTF_8)
  end

  # @return [Array<String>] Lines, columns and names of offenses.
  def inspect_template(
    template,
    *options
  )
    File.binwrite("#{directory}/dummy.haml", template)
    output, = Open3.capture2e(
      'rubocop',
      '--cache',
      'false',
      '--format',
      'emacs',
      *options,
      'dummy.haml',
      chdir: directory
    )
    output.scan(%r{haml:(\d+:\d+): \w: (?:\[[\w ]+\] )?([\w/]+):}).map { |values| values.join(' ') }
  end

  it 'reports offenses at their positions in the template' do
    expect(
      inspect_template(<<~HAML)
        - if a
          %p= "日本語"
        - else
          = foo(:b => 1)
        = "c"
      HAML
    ).to eq(
      [
        '2:7 Style/StringLiterals',
        '4:9 Style/HashSyntax',
        '5:3 Style/StringLiterals'
      ]
    )
  end

  it 'closes conditional assignments across Haml comments' do
    expect(
      inspect_template(<<~HAML)
        - @first ||= if ready
          = "yes"
        -# fallback
        - else
          no
        - @second &&= if ready
          = "again"
      HAML
    ).to eq(
      [
        '2:5 Style/StringLiterals',
        '7:5 Style/StringLiterals'
      ]
    )
  end

  it 'reports a misaligned end only when it appears in the template' do
    expect(
      inspect_template(<<~HAML)
        - begin
          - raise
        - rescue
          yes
        - ensure
          done
        :ruby
          begin
            foo
          ensure
            bar
            end
      HAML
    ).to eq(
      [
        '3:3 Style/RescueStandardError',
        '12:5 Layout/BeginEndAlignment'
      ]
    )
  end

  it 'reports offenses about the relation of codes' do
    expect(
      inspect_template(<<~HAML)
        - used = 1
        - unused = 2
        - if !a
          = used
      HAML
    ).to eq(
      [
        '2:3 Lint/UselessAssignment',
        '3:3 Style/NegatedIf'
      ]
    )
  end

  it 'does not report variables used in HTML-style attributes' do
    expect(inspect_template("- a = b\n%p(c=a)\n")).to be_empty
  end

  it 'respects directives in Ruby comments' do
    expect(
      inspect_template(<<~HAML)
        = "a" # rubocop:disable Style/StringLiterals
        = "b"
        - # rubocop:disable Style/StringLiterals
        = "c"
        = "d"
        - # rubocop:enable Style/StringLiterals
        = "e"
      HAML
    ).to eq(
      [
        '2:3 Style/StringLiterals',
        '7:3 Style/StringLiterals'
      ]
    )
  end

  it 'respects directives in Haml comments' do
    expect(
      inspect_template(<<~HAML, '--only', 'Style/StringLiterals')
        = "a"
        -# rubocop:disable Style/StringLiterals
        - if b
          = "c"
        -# rubocop:enable Style/StringLiterals
        - else
          = "d"
          -# rubocop:disable Style/StringLiterals
          = "e"
          -# rubocop:enable Style/StringLiterals
        = "f"
      HAML
    ).to eq(
      [
        '1:3 Style/StringLiterals',
        '7:5 Style/StringLiterals',
        '11:3 Style/StringLiterals'
      ]
    )
  end

  it 'does not respect text like directives' do
    expect(
      inspect_template(<<~HAML)
        :plain
          -# rubocop:disable Style/StringLiterals
        / rubocop:disable Style/StringLiterals
        -# See rubocop:disable Style/StringLiterals
        = "a"
      HAML
    ).to eq(['5:3 Style/StringLiterals'])
  end

  it 'reports unnecessary directives in Haml comments without changing them' do
    template = <<~HAML
      -# rubocop:disable Style/StringLiterals
      = a
      -# rubocop:enable Style/StringLiterals
    HAML
    expect(inspect_template(template)).to include('1:2 Lint/RedundantCopDisableDirective')
    expect(autocorrect(template)).to eq(template)
  end

  it 'respects directives after a block' do
    expect(
      inspect_template(<<~HAML)
        - foo("a").each do |b| # rubocop:disable Style/StringLiterals
          = b
      HAML
    ).to be_empty
  end

  it 'autocorrects the template' do
    expect(
      autocorrect(<<~HAML)
        - if !a
          %p{ class: foo(:b=>1) }(data="\#{"c"}")= "日本語"
        - array.each do |element|
          = render "d", element:
        :ruby
          e = "e"
          puts(e)
      HAML
    ).to eq(<<~HAML)
      - unless a
        %p{ class: foo(b: 1) }(data="\#{'c'}")= '日本語'
      - array.each do |element|
        = render 'd', element:
      :ruby
        e = 'e'
        puts(e)
    HAML
  end

  it 'accepts corrections by Symbol' do
    processed_source = described_class.new(RuboCop::ProcessedSource.new("= foo\n", 3.3, 'dummy.haml'))
    corrector = RuboCop::Cop::Corrector.new(processed_source)
    corrector.replace(processed_source.ast, :bar)
    expect(corrector).not_to be_empty
  end

  it 'understands the type of variables on autocorrection' do
    expect(
      autocorrect(<<~HAML)
        - count = 3
        = count -1
      HAML
    ).to eq(<<~HAML)
      - count = 3
      = count - 1
    HAML
  end

  it 'autocorrects the template with CRLF' do
    expect(autocorrect("- if a\r\n  = \"b\"\r\n")).to eq("- if a\n  = 'b'\n")
  end

  it 'inspects and autocorrects the first line after a byte order mark' do
    template = "\uFEFF%p{ class: \"猫\" }= foo(\"b\")\r\n%p= \"c\"\r\n"
    expect(inspect_template(template)).to eq(
      ['1:13 Style/StringLiterals', '1:24 Style/StringLiterals', '2:5 Style/StringLiterals']
    )
    expect(autocorrect(template)).to eq("\uFEFF%p{ class: '猫' }= foo('b')\n%p= 'c'\n")
  end

  it 'reports variables embedded in multibyte texts with CRLF at their positions' do
    template = "%p 日本🍣\r\n%p 値 \#$foo と \#{\"b\"}\r\n"
    expect(inspect_template(template)).to eq(['2:7 Style/GlobalVars', '2:16 Style/StringLiterals'])
  end

  it 'autocorrects variables embedded in texts only when they remain embedded' do
    expect(
      autocorrect(<<~'HAML')
        - "a" =~ /(a)/
        %p 値 #$0 と #$1
        %p #{$1}
      HAML
    ).to eq(<<~'HAML')
      - 'a' =~ /(a)/
      %p 値 #$PROGRAM_NAME と #$1
      %p #{Regexp.last_match(1)}
    HAML
  end

  it 'inspects interpolations in pipe-continued HTML comments' do
    template = "/ first \#{foo(\"a\")} |\n  second \#{bar(\"b\")} |\n%p hi\n"
    expect(inspect_template(template, '--only', 'Style/StringLiterals')).to eq(
      ['1:15 Style/StringLiterals', '2:16 Style/StringLiterals']
    )
    expect(autocorrect(template, '--only', 'Style/StringLiterals')).to eq(
      "/ first \#{foo('a')} |\n  second \#{bar('b')} |\n%p hi\n"
    )
  end

  it 'inspects templates with blank lines of mixed indentation' do
    template = "%div\n  %p a\n \t\n  %p= foo(\"b\")\n"
    expect(inspect_template(template, '--only', 'Style/StringLiterals')).to eq(['4:11 Style/StringLiterals'])
    expect(autocorrect(template, '--only', 'Style/StringLiterals')).to eq("%div\n  %p a\n \t\n  %p= foo('b')\n")
  end

  it 'reports an orphan else and a missing shorthand ID as syntax errors' do
    expect(inspect_template("- else\n  %p hi\n")).to eq(['1:3 Lint/Syntax'])
    expect(inspect_template("#\n%p hi\n")).to eq(['1:1 Lint/Syntax'])
  end

  it 'does not apply corrections which break the template' do
    template = <<~HAML
      - if !a.nil?
        = b
      - else
        = c
    HAML
    expect(inspect_template(template)).to eq(['1:3 Style/NegatedIfElseCondition'])
    expect(autocorrect(template)).to eq(template)
  end

  it 'adds todo comments only where they do not break the rendering' do
    expect(
      autocorrect(<<~HAML, '--disable-uncorrectable')
        - eval(a)
        = eval(b)
        %p{ class: eval(c) } d \#{eval(d)}
        - eval(e) do
          = f
      HAML
    ).to eq(<<~HAML)
      - eval(a) # rubocop:todo Security/Eval
      = eval(b) # rubocop:todo Security/Eval
      %p{ class: eval(c) } d \#{eval(d)}
      - eval(e) do # rubocop:todo Security/Eval
        = f
    HAML
  end

  it 'reports syntax errors of Ruby in the template' do
    expect(inspect_template("%p\n= foo(\n").map { |offense| offense.split.last }.uniq).to eq(['Lint/Syntax'])
  end

  it 'reports syntax errors of Haml and continues to inspect other templates' do
    File.write("#{directory}/other.haml", "= \"a\"\n")
    expect(
      inspect_template(<<~HAML, 'other.haml')
        %div
            %p 日本語
          = "b"
      HAML
    ).to contain_exactly('3:3 Lint/Syntax', '1:3 Style/StringLiterals')
  end

  it 'does not change templates with syntax errors of Haml' do
    template = "%div\r\n    %p a\r\n  = \"b\"\r\n"
    expect(autocorrect(template, '--disable-uncorrectable')).to eq(template)
  end

  it 'ignores spacing and blank lines that belong to the template' do
    template = "%p Hello  \n%p  Hello\n\n%p a\n- items.each do |item|\n\n  = item\n"
    expect(inspect_template(template)).to eq([])
  end

  it 'reports spacing offenses in Ruby without changing neighboring HTML' do
    template = "%p Hello  \n= foo  +  1\n"
    cops = 'Layout/ExtraSpacing,Layout/TrailingWhitespace'
    expect(inspect_template(template, '--only', cops)).to eq(
      ['2:6 Layout/ExtraSpacing', '2:9 Layout/ExtraSpacing']
    )
    expect(autocorrect(template, '--only', cops)).to eq("%p Hello  \n= foo + 1\n")
  end

  it 'reports trailing whitespace after Ruby and extra blank lines in a ruby filter' do
    template = [
      "= foo  \n",
      ":ruby\n",
      "  foo  +  1\n",
      "  bar = 1  \n",
      "\n",
      "\n",
      "  baz = 2\n",
      "  items.each do |item|\n",
      "\n",
      "    puts item\n",
      "  end\n"
    ].join
    cops = [
      'Layout/TrailingWhitespace',
      'Layout/EmptyLines',
      'Layout/EmptyLinesAroundBlockBody',
      'Layout/ExtraSpacing'
    ].join(',')
    expect(inspect_template(template, '--only', cops)).to eq(
      [
        '1:7 Layout/TrailingWhitespace',
        '3:6 Layout/ExtraSpacing',
        '3:9 Layout/ExtraSpacing',
        '4:10 Layout/TrailingWhitespace',
        '6:1 Layout/EmptyLines',
        '9:1 Layout/EmptyLinesAroundBlockBody'
      ]
    )
  end

  it 'reports array and parenthesis layout in Ruby and keeps the template valid' do
    template = <<~HAML
      = [1,
          2]
      = foo(1,
        )
    HAML
    cops = 'Layout/ArrayAlignment,Layout/ClosingParenthesisIndentation'
    expect(inspect_template(template, '--only', cops)).to eq(
      ['2:5 Layout/ArrayAlignment', '4:3 Layout/ClosingParenthesisIndentation']
    )
    expect(autocorrect(template, '--only', cops)).to eq(<<~HAML)
      = [1,
         2]
      = foo(1,
           )
    HAML
  end

  it 'reports a mis-indented hash brace in a ruby filter' do
    template = <<~HAML
      :ruby
        foo = { a: 1,
          b: 2
          }
    HAML
    expect(inspect_template(template, '--only', 'Layout/MultilineHashBraceLayout')).to eq(
      ['4:5 Layout/MultilineHashBraceLayout']
    )
    expect(autocorrect(template, '--only', 'Layout/MultilineHashBraceLayout')).to eq(<<~HAML)
      :ruby
        foo = { a: 1,
          b: 2}
    HAML
  end

  it 'reports an empty template' do
    expect(inspect_template('', '--only', 'Lint/EmptyFile')).to eq(['1:1 Lint/EmptyFile'])
  end

  it 'keeps RuboCop directives in Haml comments effective' do
    expect(
      inspect_template(<<~HAML, '--only', 'Layout/ExtraSpacing,Layout/CommentIndentation')
        -# rubocop:disable Layout/ExtraSpacing
        = foo + 1
        -# rubocop:enable Layout/ExtraSpacing
        = bar  +  1
      HAML
    ).to eq(['4:6 Layout/ExtraSpacing', '4:9 Layout/ExtraSpacing'])
  end
end
