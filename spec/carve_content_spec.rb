# frozen_string_literal: true

require 'spec_helper'

# Where inline constructs start and end inside the text of one block.
RSpec.describe Rouge::Lexers::Carve do
  def lex(source)
    tokens = described_class.new.lex(source).map { |token, value| [token.qualname, value] }
    expect(tokens.map(&:last).join).to eq source
    tokens
  end

  def scoped(source, name)
    lex(source).select { |token, _| token == name }.map(&:last)
  end

  it 'closes a label at its own bracket (C2-B-238, C2-I-006)' do
    tokens = lex("::embed[one [two] three]{.a}\n# Next\n")
    expect(tokens).to include(['Name.Function', 'one [two] three'], ['Name.Attribute', '{.a}'], %w[Generic.Heading Next])
    expect(tokens.map(&:first)).not_to include 'Error'
    expect(scoped("x ^[one [two] three] end.\n", 'Generic.Emph')).to eq ['one [two] three']
    expect(scoped("x :kbd[one [two] three] end.\n", 'Name.Function')).to eq ['kbd', 'one [two] three']
    expect(scoped("x ^[one [two] end.\n", 'Generic.Emph')).to be_empty
    expect(scoped("x ^[\\```] end.\n", 'Generic.Emph')).to eq ['``']
  end

  it 'keeps inline markup inside its table cell (C2-B-223)' do
    expect(scoped("| *a | < | b* |\n", 'Punctuation')).to eq %w[| | | |]
    expect(scoped("| [a | b](u) | {=c | d=} |\n", 'Punctuation')).to eq %w[| | | | |]
    expect(scoped("| `a|b` | c\\|d *e* |\n", 'Literal.String.Backtick')).to eq ['a|b']
    expect(scoped("| `a|b` | c\\|d *e* |\n", 'Generic.Strong')).to eq ['e']
  end

  it 'reads a table row with a comment, a literal equals sign and a continuation row' do
    tokens = lex("|= a |= b | %% head\n|=x | t |\n+ extra | 2 |\n+ more | 3 |\n")
    expect(tokens.count(['Operator', '|='])).to eq 2
    expect(tokens).to include(['Comment', ' head'], ['Text', '=x '], ['Text', ' extra '], ['Text', ' 3 '])
    expect(tokens.count(%w[Operator +])).to eq 2
    expect(scoped("| a |\n\n+ b |\n", 'Operator')).to be_empty
    expect(scoped("text\n+ b |\n", 'Punctuation')).to be_empty
  end

  it 'continues code, emphasis and comments on the next line' do
    expect(scoped("a `x\n*y*` z\n", 'Literal.String.Backtick')).to eq ["x\n*y*"]
    expect(scoped("a `x\n*y*` z\n", 'Generic.Strong')).to be_empty
    expect(scoped("*a\nb* and /c\nd/\n", 'Generic.Strong')).to eq %w[a b]
    expect(scoped("*a\nb* and /c\nd/\n", 'Generic.Emph')).to eq %w[c d]
    expect(scoped("A {% off\n*y* %} end\n", 'Comment')).to eq [" off\n*y* "]
    expect(scoped("- *a\n  b*\n", 'Generic.Strong').join).to eq 'a  b'
    expect(scoped("= A *b\n  c*\n", 'Generic.Strong').join).to eq 'b  c'
  end

  it 'reads a Carve fence as one document' do
    source = "```carve\npara *a\nb*\n- lazy\n```\n"
    expect(scoped(source, 'Generic.Strong')).to eq %w[a b]
    expect(lex(source)).to include(['Text', "\n- lazy\n"])
  end

  it 'ends an open form with its block' do
    ["a `x\n\ny` z\n", "*a\n\nb*\n", "*a\n| b* |\n", "- *a\n- b*\n", "= *a\nb*\n"].each do |source|
      expect(lex(source).map(&:first) & %w[Generic.Strong Literal.String.Backtick]).to be_empty, source
    end
  end

  it 'reads an attribute block before an editorial comment (C2-I-043)' do
    tokens = lex("[ok]{#id} then {#note#}\n")
    expect(tokens).to include(['Name.Attribute', '{#id}'], ['Text', ' then '], %w[Comment note])
  end

  it 'starts a comment only behind whitespace or at the start (C2-I-023)' do
    expect(scoped("50%% off *today*\n", 'Generic.Strong')).to eq ['today']
    expect(scoped("50%% off *today*\n", 'Comment')).to be_empty
    expect(scoped("a *b %% c* d\ne* f\n", 'Generic.Strong').join).to eq 'b e'
    expect(scoped("a %% b\n", 'Comment')).to eq [' b']
  end

  it 'opens and closes bare emphasis at Unicode word boundaries (C2-I-047 to C2-I-053)' do
    expect(scoped("é*bold* _*ok* 中/字/\n", 'Generic.Strong')).to eq ['ok']
    expect(scoped("é*bold* _*ok* 中/字/\n", 'Generic.Emph')).to be_empty
    ["*foo** and /a//\n", "**foo*\n", "*a b*c d*\n", "/usr/local/bin/\n"].each do |source|
      expect(lex(source)).to eq([['Text', source]]), source
    end
  end

  it 'balances parentheses in a destination and reads escaped label brackets' do
    expect(scoped("[ref](a(b)c) d)\n", 'Name.Tag')).to eq ['a(b)c']
    expect(scoped("![ref](a\\)c \"t (1)\")\n", 'Name.Tag')).to eq ['a\\)c "t (1)"']
    expect(scoped("A [^a\\]b].\n\n[^a\\]b]: Note.\n", 'Name.Label')).to eq ['a\\]b', 'a\\]b']
    expect(scoped("[a\\]b]: /u\n", 'Name.Tag')).to eq ['/u']
  end

  it 'skips brackets in comments, attributes and destinations, and ends open forms with their label' do
    { ':kbd[x {% b] c %} y] z' => ' y', ':kbd[x {# b] c #} y] z' => ' y', ':kbd[x [a](b]c) y] z' => ' y',
      ':kbd[x <a:b]c> y] z' => ' y', ':kbd[x ![@user](b]c) y] z' => ' y', ':kbd[x [@](b]c) y] z' => ' y',
      ':kbd[x \\^[a](b]c) y] z' => ' y', ':kbd[x ::i[a](b]c) y] z' => ' y',
      ':kbd[x [^n][t](b]c) y] z' => ' y', ':kbd[x [a][b][t](b]c) y] z' => ' y', ':kbd[x \\][t](b]c) y] z' => ' y', ':kbd[x [a]{t="]"} y] z' => ' y' }.each do |source, last|
      expect(scoped(source, 'Name.Function').last).to eq(last), source
      expect(lex(source).last).to eq(['Text', ' z']), source
    end
    [':kbd[x ^[n](b] y) z', ':kbd[x :i[n](b] y) z', ':kbd[x [^n](b] y) z',
     ':kbd[x \\![@u](b] y) z', ':kbd[x !![^n](b] y) z', ':kbd[x [a][@](b] y) z'].each do |source|
      expect(lex(source).last).to eq(['Text', ' y) z']), source
    end
    expect(scoped("See [a\nb][press :kbd[X]]", 'Name.Function')).to eq %w[kbd X]
    expect(scoped("See [a{>> ]\nb<<}][press :kbd[X]]", 'Name.Function')).to eq %w[kbd X]
    expect(scoped(':kbd[See [{>>](url)] {>> note <<}', 'Name.Function')).to eq ['kbd', 'See ']
    expect(scoped('![@x\\] :kbd[X]]{.a}', 'Name.Function')).to eq %w[kbd X]
    expect(scoped('{>> [ <<}][^[note]]', 'Generic.Emph')).to eq ['note']
    expect(lex("^[x {=y] z\nmore =} after").last).to eq ['Text', " z\nmore =} after"]
  end

  it 'takes an empty attribute block on a span or an extension only, and an empty comment' do
    expect(lex('[a]{} b')).to eq [['Name.Entity', '[a]'], ['Name.Attribute', '{}'], ['Text', ' b']]
    expect(scoped("::embed[a]{}\n# Next\n", 'Generic.Heading')).to eq ['Next']
    expect(scoped("::embed[a]{}\n", 'Name.Attribute') + scoped(':kbd[a]{}', 'Name.Attribute')).to eq %w[{} {}]
    expect(lex('^[a]{} b').last).to eq ['Text', '{} b']
    expect(lex('a {} b')).to eq [['Text', 'a {} b']]
    expect(scoped('a {%%} *b* {% c %} end', 'Generic.Strong')).to eq ['b']
    expect(scoped('a {##} b {# c #} end', 'Comment')).to eq [' c ']
  end

  it 'continues a row in its own blockquote only, and leaves pipes in a row attribute alone' do
    ["> | a |\n+ b |\n", "| a |\n> + b |\n", "| a |\n+ x \\|\n+ y |\n"].each do |source|
      expect(scoped(source, 'Operator')).to be_empty, source
    end
    expect(scoped("> | a |\n> + b |\n", 'Operator')).to eq ['+']
    expect(scoped("| a | {title=\"x|y\"}\n", 'Name.Attribute')).to eq ['{title="x|y"}']
  end

  it 'goes on with a paragraph handed over in pieces' do
    lexer = described_class.new
    tokens = ["intro\n", "- lazy\n", "\n", "- item\n"].flat_map.with_index do |line, index|
      (index.zero? ? lexer.lex(line) : lexer.continue_lex(line)).to_a
    end
    expect(tokens.map { |token, value| [token.qualname, value] })
      .to eq [['Text', "intro\n"], ['Text', "- lazy\n"], ['Text', "\n"], %w[Punctuation -], ['Text', " item\n"]]
  end

  it 'counts blockquotes anew in each piece' do
    lexer = described_class.new
    lexer.lex("> top\n").to_a
    tokens = lexer.continue_lex("> | a |\n> + b |\n").to_a
    expect(tokens.map { |token, value| [token.qualname, value] }).to include %w[Operator +]
  end

  it 'reads a heading behind any indentation' do
    expect(scoped("#{' ' * 100_001}# x\n", 'Generic.Heading')).to eq ['x']
  end

  it 'ends an open form at a blank line of a CRLF file' do
    expect(lex("a *one\r\n\r\ntwo* `x\r\n\r\ny` end")).to eq [['Text', "a *one\r\n\r\ntwo* `x\r\n\r\ny` end"]]
  end
end
