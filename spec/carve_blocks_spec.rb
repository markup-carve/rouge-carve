# frozen_string_literal: true

require 'spec_helper'

# Where blocks start and end, and which container owns them.
RSpec.describe Rouge::Lexers::Carve do
  def lex(source)
    tokens = described_class.new.lex(source).map { |token, value| [token.qualname, value] }
    expect(tokens.map(&:last).join).to eq source
    tokens
  end

  # The tokens of a document handed over in pieces, joined as #lex gives them.
  def lex_pieces(pieces)
    lexer = described_class.new
    tokens = pieces.flat_map.with_index { |piece, index| (index.zero? ? lexer.lex(piece) : lexer.continue_lex(piece)).to_a }
    tokens.slice_when { |one, two| one.first != two.first }.map { |run| [run.first.first.qualname, run.map(&:last).join] }
  end

  def scoped(source, name)
    lex(source).select { |token, _| token == name }.map(&:last)
  end

  def headings(source)
    scoped(source, 'Generic.Heading')
  end

  it 'reads CRLF line ends as line ends and keeps them' do
    [
      "```\nplain\n```\n\n# Next\n", "One\n\n# Next\n", "| a |\n| b |\n", "- a\n- b\n",
      "```ruby\nx = 1\n```\n\n# Next\n", "> ```\n> x\n> ```\n", "*a\n\nb*\n", "a \\\nb\n"
    ].each do |source|
      crlf = source.gsub("\n", "\r\n")
      expect(lex(crlf)).to eq(lex(source).map { |name, value| [name, value.gsub("\n", "\r\n")] }), source
    end
    expect(lex("One\r\n\n# Next\r\n").last(2)).to eq [['Generic.Heading', 'Next'], ['Text', "\r\n"]]
  end

  it 'closes a fence at any indentation' do
    ["```\nx\n  ```\n\n# After\n", "  ```\n  x\n```\n\n# After\n", "> ```\n> x\n>    ```\n>\n> # After\n"].each do |source|
      expect(headings(source)).to eq(['After']), source
    end
    expect(headings("````\nx\n  ```\n\n# After\n")).to be_empty
  end

  it 'ends a fence with the item that owns it' do
    expect(headings("- a\n\n  ```\n  x\n\n# After\n")).to eq ['After']
    expect(headings("- ```\n  x\n# After\n")).to eq ['After']
    expect(headings("- a\n\n  b\n\n  ```\n  x\n# After\n")).to eq ['After']
    expect(headings("- ```\n  x\n```\n\n# After\n")).to be_empty
    expect(headings("- - ```\n    x\n  # Inner\n")).to eq ['Inner']
    expect(headings("> - ```\n>   x\n> # After\n")).to eq ['After']
    expect(headings("> - a\n>\n>   ```\n>   x\n> # After\n")).to eq ['After']
    expect(headings("- a\n\n\t```\n\tx\n# After\n")).to eq ['After']
    expect(headings("[^a]: n\n\n  ```\n  x\n# After\n")).to eq ['After']
    expect(headings("- %%%\n  x\n# After\n")).to eq ['After']
    expect(headings("- a\n\npara\n\n```\nx\n# In\n```\n")).to be_empty
  end

  it 'opens a block directly after a list marker' do
    expect(headings("- # H\n- [x] # I\n1. # J\n- - # K\n> - # L\n")).to eq %w[H I J K L]
    expect(scoped("- ```\n  x\n  ```\n\n# After\n", 'Literal.String.Backtick')).to eq ["\n  x\n"]
    expect(scoped("- ```js\n  x\n  ```\n", 'Name.Builtin')).to eq ['js']
    expect(scoped("- | a | b |\n", 'Punctuation')).to eq %w[- | | |]
    expect(scoped("- > q\n- ::: note\n  :::\n", 'Punctuation')).to eq %w[- > - ::: :::]
    expect(headings(":: t\n: # H\n")).to eq %w[t H]
    expect(headings("> :: t\n")).to eq ['t']
  end

  it 'keeps the text of an item that opens no block' do
    expect(lex("- [a]: b\n- [^a]: b\n- ^ x\n").map(&:first)).not_to include('Name.Tag', 'Generic.Subheading')
    expect(lex("- #tag\n- ... x\n").map(&:first)).not_to include 'Generic.Heading'
    expect(scoped("- # H\n  text\n", 'Text')).to eq [' ', ' ', "\n  text\n"]
  end

  it 'reads a backtick in an info string as a code span' do
    ["```foo```\n\n# After\n", "```=html a`b\n\n# After\n", "> ```foo```\n\n# After\n"].each do |source|
      expect(headings(source)).to eq(['After']), source
    end
    expect(scoped("```foo```\n", 'Literal.String.Backtick')).to eq ['foo']
  end

  it 'reads a quoted Carve fence as one document and keeps the quote marks' do
    tokens = lex("> ```carve\n> *a\n> b*\n>\n> | a |\n> ```\n")
    expect(tokens.select { |name, _| name == 'Generic.Strong' }.map(&:last)).to eq %w[a b]
    expect(tokens.count { |name, value| name == 'Punctuation' && value.start_with?('>') }).to eq 6
    expect(lex("> ```js\n>").last).to eq %w[Punctuation >]
  end

  it 'ends a heading at a fence below it' do
    expect(headings("# H\n  ```\n  x\n  ```\n")).to eq ['H']
    expect(headings("# H\n  more\n").join).to eq 'H  more'
  end
  it 'reads a lone include directive as a block of its own (C2-N-001)' do
    ["{{ a.crv }}\n# Next\n", "{{ a.crv #s @shift:1 }}  \n# Next\n", "- {{ \"a b.crv\" }}\n  # Next\n"].each do |source|
      expect(headings(source)).to eq(['Next']), source
    end
    ["{{ a.crv }} x\n# Next\n", "{{ a.crv foo }}\n# Next\n", "x\n{{ a.crv }}\n# Next\n"].each do |source|
      expect(headings(source)).to be_empty, source
    end
  end

  it 'attaches a line of valid attribute blocks only' do
    ["{.a}{.b}\n# H\n", "{ .lead }\n# H\n", "- {.a}\n  # H\n"].each do |source|
      expect(headings(source)).to eq(['H']), source
    end
    ["{.a bad?}\n# H\n", "{.a}{bad?}\n# H\n", "{.a} {.b}\n# H\n"].each do |source|
      expect(headings(source)).to be_empty, source
    end
    expect(scoped("{.a}{.b}\n\n# H\n", 'Name.Attribute')).to be_empty
  end

  it 'continues an item or a blockquote with a plus line (C2-B-240 to C2-B-253)' do
    [
      "- a\n+\n# H\n", "1. a\n+\n%% c\n# H\n", "> a\n+\n# H\n", "> a\nb\n+\n# H\n", "- +\n# H\n", "- [x] +\n# H\n",
      "- a\n\n  b\n+\n# H\n", "- a\n  - b\n+\n{.x}\n# H\n", "::: note\n- a\n+\n# H\n:::\n"
    ].each do |source|
      expect(lex(source)).to include(%w[Operator +], ['Generic.Heading', 'H']), source
    end
    ["- a\n+\n:::\nx\n:::\n+\n# H\n", "- a\n+\n| b |\n| c |\n^ d\n+\n# H\n", "- a\n+\n```\nb\n\nc\n```\n+\n# H\n"].each do |source|
      expect(scoped(source, 'Operator')).to eq(%w[+ +]), source
    end
  end

  it 'reads any other plus line as text' do
    [
      "a\n+\n# H\n", "- a\n\n+\n# H\n", "- a\n+\n\n# H\n", "- a\n +\n# H\n", "- a\n+\n  # H\n", "- a\n+\nb\n+\n# H\n",
      "> a\n>\n+\n# H\n", "> - a\n> +\n> # H\n", ":: t\n: d\n+\n# H\n", "- +\n- a\n", "1. +\n2. a\n", "- +\n{.x}\n# H\n"
    ].each do |source|
      expect(scoped(source, 'Operator').length).to eq(source.include?("b\n+") ? 1 : 0), source
    end
  end

  it 'reads an uppercase dotted marker and a task box by the list rules' do
    expect(scoped("A. Smith\n", 'Literal.Number.Integer')).to be_empty
    expect(scoped("IV. Smith\n", 'Literal.Number.Integer')).to be_empty
    expect(scoped("A.  Smith\n\nb. x\n\nC) x\n", 'Literal.Number.Integer')).to eq %w[A. b. C)]
    expect(scoped("- [a] Apple\n- [<] b\n", 'Name.Constant')).to be_empty
    boxes = " !-/>?Xx_".chars.map { |state| "[#{state}]" }
    expect(scoped(boxes.map { |box| "- #{box} a\n" }.join, 'Name.Constant')).to eq boxes
  end

  it 'attaches a caption to the block directly above it (C2-B-147)' do
    [
      "| a |\n", "```\nx\n```\n", "![a](b)\n", "$$`x`\n", "> q\n", "> q\nlazy\n", "> ```\n> x\n> ```\n", "::: figure\na\n:::\n", "::: >\na\n:::\n",
      "{{ a.rb @code }}\n", "| a |\n%% c\n"
    ].each do |host|
      expect(scoped("#{host}^ cap\n", 'Generic.Subheading')).to eq(['cap']), host
      expect(scoped("#{host}\n^ cap\n", 'Generic.Subheading')).to be_empty, host
    end
    ["", "a\n", "# a\n", "- a\n", "***\n", "::: note\na\n:::\n", "```=html\nx\n```\n", "a ![a](b)\n"].each do |host|
      expect(scoped("#{host}^ cap\n", 'Generic.Subheading')).to be_empty, host
    end
    expect(scoped("> | a |\n> ^ cap\n", 'Generic.Subheading')).to eq ['cap']
    expect(scoped("> ![a](b)\n> ^ cap\n", 'Generic.Subheading')).to eq ['cap']
    expect(scoped("- | a |\n  ^ cap\n", 'Generic.Subheading')).to eq ['cap']
    expect(scoped("| a |\n^ first\n  ^ second\n", 'Generic.Subheading')).to eq ['first', '  ^ second']
  end

  it 'keeps a fence open over the pieces of a document' do
    [["```\n", "# In\n```\n\n# Out\n"], ["> ```", "\n> # In\n> ```\n\n# Out\n"], ["- ```\n  a\n", "  # In\n# Out\n"],
     ["```\nabc", "```\n# In\n```\n\n# Out\n"], ["> ```\n> a", "b\n> # In\n> ```\n# Out\n"],
     ["%%%\nx\n  ", "%%%\n# Out\n"],
     ["> %%%\n> ", "# In\n> %%%\n# Out\n"], ["%%%\n>", "%%%\n# In\n%%%\n# Out\n"], ["- %%%\n  a\n", " ", " # In\n# Out\n"],
     ["> %%%\n> a", "> b\n> %%%\n# Out\n"], ["%%%\n%%", "%\n# Out\n"],
     ["%%%\nabc", "  ", "%%%\n# In\n%%%\n# Out\n"]].each do |first, *others|
      lexer = described_class.new
      tokens = lexer.lex(first).to_a + others.flat_map { |piece| lexer.continue_lex(piece).to_a }
      expect(tokens.map(&:last).join).to eq [first, *others].join
      expect(tokens.select { |token, _| token.qualname == 'Generic.Heading' }.map(&:last)).to eq ['Out']
    end
  end

  it 'reads a closer that began in the last piece' do
    lexer = described_class.new
    lexer.lex("%%%\n  ").to_a
    expect(lexer.continue_lex("  %%%  \n").map { |token, value| [token.qualname, value] }.first(3))
      .to eq [['Text', '  '], ['Comment.Preproc', '%%%'], ['Comment', '  ']]
    lexer.lex("%%%\n ").to_a
    expect(lexer.continue_lex(" " * 100_001 + "%%%\n").map { |_, value| value }.join.length).to eq 100_005
  end

  it 'closes an item with its quote, at a quote outside it and at an attribute line' do
    expect(headings("> - a\n\n   ```\n# x\n   ```\n\n# After\n")).to eq ['After']
    expect(headings("- > ```\n  > x\n> # After\n")).to eq ['After']
    expect(headings("- a\n\n{#id}\n  ```\n# x\n  ```\n\n# After\n")).to eq ['After']
  end

  it 'opens a list below the heading of an item' do
    expect(headings("- # H\n    - child\n")).to eq ['H']
    expect(headings("# H\n    - more\n").join).to eq 'H    - more'
    expect(headings("- # H\n    -\n").join).to eq 'H    -'
    lexer = described_class.new
    tokens = lexer.lex('- # H').to_a + lexer.continue_lex("    - more\n").to_a
    expect(tokens.select { |token, _| token.qualname == 'Generic.Heading' }.map(&:last)).to eq ['H', '    - more']
    tokens = lexer.lex("# H\n  >").to_a + lexer.continue_lex("text\n").to_a
    expect(tokens.select { |token, _| token.qualname == 'Generic.Heading' }.map(&:last).join).to eq 'H  >text'
    tokens = lexer.lex("- # H\n").to_a + lexer.continue_lex("\t- child\n").to_a
    expect(tokens.select { |token, _| token.qualname == 'Generic.Heading' }.map(&:last)).to eq ['H']
    expect(headings("\t# H\n\t more\n").join).to eq "H\t more"
  end

  it 'reads the task box behind several markers' do
    expect(scoped("- - [x] > q\n", 'Name.Constant')).to eq ['[x]']
    expect(scoped("- *{.tag} [x] # T\n", 'Name.Constant')).to eq ['[x]']
  end

  it 'reads an opener behind a very deep indentation' do
    expect(lex("\t" * 100_001 + "- ```\n").map(&:last).join.length).to eq 100_007
  end

  it 'reads one attachment per block' do
    expect(scoped("- a\n+\n- b\n+\n# H\n", 'Operator')).to eq ['+']
    expect(scoped("- a\n+\n- b\n- c\n+\n# H\n", 'Operator')).to eq %w[+ +]
    expect(scoped("- a\n+\n| a |\n| b |\n+\n# H\n", 'Operator')).to eq %w[+ +]
    expect(scoped("- | a |\n| b |\n+\n# H\n", 'Operator')).to be_empty
  end

  it 'reads the caption of an image, a code include, a quote and a wider div' do
    caption = ->(source) { scoped(source, 'Generic.Subheading') }
    expect(caption.call("- ![](a)\n^ cap\n")).to be_empty
    expect(caption.call("- ![](a)\n  ^ cap\n\n#{'é' * 510}")).to eq ['cap']
    expect(caption.call("- a\n+\n![x](a.png)\n^ cap\n- b\n")).to eq ['cap']
    expect(caption.call("- a\n+\n- ![x](a.png)\n^ cap\n")).to be_empty
    expect(caption.call("{{ a @code:.net }}\n^ cap\n")).to eq ['cap']
    expect(caption.call("{{ a @code:\"c\\+\\+\" }}\n^ cap\n")).to eq ['cap']
    expect(caption.call("> q\n%% c\n^ cap\n")).to eq ['cap']
    expect(caption.call(":::: figure\n:::\nb\n:::\n::::\n^ cap\n")).to eq ['cap']
    expect(caption.call("> ::: |\n> a\n> :::\n")).to be_empty
    expect(caption.call("{{ a@code:ruby }}\n^ cap\n")).to eq ['cap']
    expect(caption.call("{{ \"a @code b\" }}\n^ cap\n")).to be_empty
  end

  it 'reads a lone include by its grammar (C2-B-201 to C2-B-206)' do
    expect(headings("{{ a.csv @cols:\"first name,age\" }}\n# H\n")).to eq ['H']
    expect(headings("{{ \"\" }}\n# H\n")).to be_empty
    expect(headings("{{ a #s #t }}\n# H\n")).to be_empty
    expect(headings("{{ a“b }}\n# H\n")).to be_empty
  end

  it 'keeps the block above for a caption in the next piece' do
    lexer = described_class.new
    buffer = +"| a |\n"
    lexer.lex(buffer).to_a
    buffer.replace("^ cap\n")
    expect(lexer.continue_lex(buffer).map { |_, value| value }).to eq ['^', ' ', 'cap', "\n"]
    lexer.lex('- a').to_a
    lexer.continue_lex("\n").to_a
    expect(lexer.continue_lex("+\n# H\n").map { |token, _| token.qualname }).to include 'Operator'
    lexer.lex("- a\r\n\r").to_a
    lexer.continue_lex("\n").to_a
    expect(lexer.continue_lex("+\r\n# H\r\n").map { |token, _| token.qualname }).not_to include 'Operator'
    lexer.lex(">\n").to_a
    expect(lexer.continue_lex("+\n# H\n").map { |token, _| token.qualname }).not_to include 'Operator'
  end

  it 'ends a term at an unindented line (C2-B-069, C2-B-234)' do
    expect(headings(":: t\ntext\n")).to eq ['t']
    expect(headings(":: t\n# H\n")).to eq %w[t H]
    expect(scoped(":: t\n- a\n\n> b\n", 'Punctuation')).to eq %w[:: - >]
    expect(scoped(":: t\n1. a\n", 'Literal.Number.Integer')).to eq ['1.']
    expect(headings(":: t\n  - a\n  : b\n").join).to eq 't  - a  : b'
    expect(scoped(":: *t\n  a*\n", 'Generic.Strong')).to eq ['t', '  a']
    expect(scoped("- :: t\n    - a\n", 'Punctuation')).to eq %w[- :: -]
  end

  it 'reads the description below a wrapped term, blank lines and comments' do
    [
      ":: t\n  a\n: d\n", ":: t\n  a\n\n\n: d\n", ":: t\n%% c\n: d\n", ":: t\n\n%% c\n: d\n", "- :: t\n    a\n  : d\n",
      "> :: t\n>\n> : d\n"
    ].each do |source|
      expect(scoped(source, 'Punctuation')).to include(':'), source
    end
    [":: t\na\n: d\n", ":: t\n%%%\na\n%%%\n: d\n", ":: t\n  : d\n"].each do |source|
      expect(scoped(source, 'Punctuation')).not_to include(':'), source
    end
  end

  it 'reads the next term below a description' do
    [":: t\n: a\n:: b\n", ":: t\n: a\n  c\n:: b\n", ":: t\n: - a\n:: b\n", "- :: t\n  : a\n  :: b\n"].each do |source|
      expect(headings(source)).to eq(%w[t b]), source
    end
    [":: t\n: a\n  :: b\n", "- :: t\n  : a\n:: b\n", ":: t\n: a\n\npara\n:: b\n"].each do |source|
      expect(headings(source)).to eq(['t']), source
    end
  end

  it 'keeps the code that a plus line attaches in the fence of an item (C2-B-240 to C2-B-253)' do
    code = ->(source) { scoped(source, 'Literal.String.Backtick').join }
    expect(code.call("- ```\n  a\n+\nb\n\n# c\n  ```\n\n# H\n")).to eq "\n  a\n+\nb\n\n# c\n"
    expect(code.call("- ```\n  a\n+\nb\n+\n\nc\n```\n")).to eq "\n  a\n+\nb\n+\n\nc\n"
    expect(code.call("1. ```\n+\nb\n   ```\n")).to eq "\n+\nb\n"
    expect(code.call("- - x\n\n    ```\n    a\n+\n%% c\nb\n    ```\n")).to eq "\n    a\n+\n%% c\nb\n"
    expect(headings("- %%%\n  a\n+\n# b\n  %%%\n# H\n")).to eq ['H']
    lexer = described_class.new
    tokens = lexer.lex("- ```\n  a\n").to_a + lexer.continue_lex("+\n# b\n").to_a + lexer.continue_lex("# c\n  ```\n# H\n").to_a
    expect(tokens.select { |token, _| token.qualname == 'Generic.Heading' }.map(&:last)).to eq ['H']
  end

  it 'ends the fence of an item at any other plus line' do
    ["- ```\n  a\n+\n  b\n", "- ```\n  a\n+ y\n", "- ```\n  a\n\n+\nb\n", "- ```\n  a\n+\n\nb\n",
     "- ::: x\n  ```\n  a\n+\nb\n", ":: t\n: ```\n  a\n+\nb\n"].each do |source|
      expect(scoped(source, 'Literal.String.Backtick').join).not_to include('+'), source
    end
  end

  it 'reads inline markup over the lines of a quoted block' do
    strong = ->(source) { scoped(source, 'Generic.Strong').join }
    {
      "> a *b\n> c* d\n" => 'b c', "> > a *b\n> > c* d\n" => 'b c', "- > a *b\n  > c* d\n" => 'b c',
      "> - a *b\n>   c* d\n" => 'b   c', "> :: t\n> : a *b\n>   c*\n" => 'b   c', "> # a *b\n>   c*\n" => 'b   c',
      "> | a |\n> ^ *b\n>   c*\n" => 'b   c', "> a *b\n> - c*\n" => 'b - c', "> ::: note\n> *b\n> c*\n> :::\n" => 'b c'
    }.each { |source, text| expect(strong.call(source)).to eq(text), source }
    expect(lex("> a\n>  > b\n").map(&:first).count('Punctuation')).to eq 2
    ["> a *b\n>\n> c*\n", "> - a *b\n> - c*\n", "> a *b\n> | c* |\n", "> # a *b\n> c*\n", "> :: t\n> : a *b\n> :: c*\n"].each do |source|
      expect(strong.call(source)).to be_empty, source
    end
  end

  it 'reads a code span over quoted lines and an unclosed one as text' do
    code = ->(source) { scoped(source, 'Literal.String.Backtick').join }
    expect(code.call("> a `b\n> c` d\n")).to eq "b\n c"
    expect(lex("> a `b\n> c` d\n")).to eq [
      %w[Punctuation >], ['Generic.Emph', ' a '], %w[Punctuation `], ['Literal.String.Backtick', "b\n"],
      %w[Punctuation >], ['Literal.String.Backtick', ' c'], %w[Punctuation `], ['Generic.Emph', ' d'], ['Text', "\n"]
    ]
    expect(code.call("> a `b\n> c\n")).to be_empty
    expect(code.call("> a `b\nc` d\n")).to eq "b\nc"
  end

  it 'opens no heading or list inside a quoted paragraph' do
    expect(headings("> a\n> # b\n> - c\n>\n> # d\n")).to eq ['d']
    expect(scoped("> a\n> - b\n> - c\n", 'Punctuation')).to eq %w[> > >]
    expect(scoped("> - a\n>   - b\n", 'Punctuation')).to eq %w[> - > -]
    expect(scoped("> ![a](b)\n> c\n> ^ d\n", 'Generic.Subheading')).to be_empty
    expect(scoped("> a\n> b\n^ d\n", 'Generic.Subheading')).to eq ['d']
  end

  it 'continues a row of an item right of its marker only' do
    ["- | a |\n + b |\n", "1. | a |\n  + b |\n", "> - | a |\n>  + b |\n", "- a\n+\n| a |\n+ b |\n", ":: t\n: | a |\n + b |\n"].each do |source|
      expect(scoped(source, 'Operator')).to include('+'), source
      expect(scoped(source, 'Punctuation').count('|')).to eq(3), source
    end
    ["- | a |\n+ b |\n", "1. | a |\n+ b |\n", "> - | a |\n> + b |\n", ":: t\n: | a |\n+ b |\n", "- - | a |\n  + b |\n"].each do |source|
      expect(scoped(source, 'Operator')).to be_empty, source
      expect(scoped(source, 'Punctuation').count('|')).to eq(2), source
    end
    expect(headings("- | a |\n+ b |\n# c\n")).to be_empty
  end

  it 'ends a fence left of the content column of its item at a plus line (C2-B-256)' do
    ["- a\n\n ```\n+\n# N\n", "1. a\n\n  ```\n x\n+\n# N\n", "-   a\n\n  ```\n+\n# N\n", "- - a\n\n   ```\n+\n# N\n",
     "- - a\n\n ```\n+\n# N\n"].each do |source|
      expect(headings(source)).to eq(['N']), source
    end
    ["- a\n\n  ```\n+\n# N\n", "1. a\n\n   ```\n+\n# N\n", "-{.x} a\n\n  ```\n+\n# N\n", "- [x] a\n\n  ```\n+\n# N\n"].each do |source|
      expect(headings(source)).to be_empty, source
    end
  end

  it 'lets no code span cross a comment-only line (C2-B-138)' do
    ["a `b\n%% c\nd`\n", "> a `b\n> %% c\n> d`\n", "- a `b\n  %% c\n  d`\n", "> a `b\n> %% c\nd`\n"].each do |source|
      expect(scoped(source, 'Literal.String.Backtick')).to be_empty, source
      expect(scoped(source, 'Comment')).to eq([' c']), source
    end
    expect(scoped("> a `b\n> c` `d\n> %% e\n> `f`\n", 'Literal.String.Backtick').join).to eq "b\n cf"
  end

  it 'closes no comment across a comment-only line (C2-B-138)' do
    expect(lex("a {>> b\n%% c\nd <<}\n")).to eq [
      ['Text', "a {>> b\n"], ['Comment.Preproc', '%%'], ['Comment', ' c'], ['Text', "\nd <<}\n"]
    ]
    ["a {# b\n%% c\nd #}\n", "a {% b\n  %% c\nd %}\n", "a {>> b\n%% c <<}\nd\n", "> a {# b\n> %% c\n> d #}\n"].each do |source|
      expect(scoped(source, 'Comment').first).to start_with(' c'), source
    end
    expect(scoped("a {# b\nd #} e\n%% c\n", 'Comment')).to eq [" b\nd ", ' c']
    expect(scoped(":x[a {# ]\n%% c\nd #}]\n", 'Name.Function')).to eq ['x', 'a {# ']
  end

  it 'continues a row and a caption below comment lines (C2-B-175, C2-B-137)' do
    expect(lex("| a |\n%% c\n+ b |\n").last(5)).to eq [
      ['Text', "\n"], %w[Operator +], ['Text', ' b '], %w[Punctuation |], ['Text', "\n"]
    ]
    ["| a |\n%% c\n%% d\n+ b |\n", "- | a |\n%% c\n  + b |\n", "> | a |\n> %% c\n> + b |\n", "> | a |\n%% c\n> + b |\n",
     "- a\n+\n| x |\n%% c\n  + b |\n"].each do |source|
      expect(scoped(source, 'Operator')).to include('+'), source
      expect(scoped(source, 'Punctuation').last).to eq('|'), source
    end
    ["| a |\n%%%\nx\n%%%\n+ b |\n", "| a |\n%% c\n\n+ b |\n", "| a |\n- %% c\n+ b |\n", "| a |\n> %% c\n+ b |\n",
     "| a |\n%% #region x\n+ b |\n", "> | a |\n> %% #region x\n> + b |\n", "- > | a |\n> + b |\n"].each do |source|
      expect(scoped(source, 'Operator')).to be_empty, source
    end
    expect(scoped("- a\n+\n| x |\n%% c\n+ y |\n", 'Punctuation').count('|')).to eq 2

    ["![a](b)\n%% c\n^ cap\n", "$$`x`\n%% c\n  %% d\n^ cap\n", "- ![a](b)\n%% c\n  ^ cap\n", "- a\n+\n![a](b)\n%% c\n^ cap\n"].each do |source|
      expect(scoped(source, 'Generic.Subheading')).to eq(['cap']), source
    end
    ["![a](b)\n%% c\n\n^ cap\n", "![a](b)\n%% c\nd\n^ cap\n", "- ![a](b)\n%% c\n^ cap\n", "![a](b)\n%% #region x\n^ cap\n",
     "- | a |\n- %% c\n  ^ cap\n", "- a\n+\n| x |\n%% c\n^ cap\n"].each do |source|
      expect(scoped(source, 'Generic.Subheading')).to be_empty, source
    end
  end

  it 'reads a caption only where the item of its block goes on' do
    expect(lex("- | a |\n^ c\n").last).to eq ['Text', "\n^ c\n"]
    ["- | a |\n^ c\n", "1. ```\n   x\n   ```\n^ c\n", "- - | a |\n  ^ c\n", "> - | a |\n> ^ c\n", "- > | a |\n^ c\n", "- > a\n^ c\n",
     ":: t\n: | a |\n^ c\n", "- {{ a @code }}\n^ c\n", "- ::: figure\n  a\n  :::\n^ c\n", "- ::: >\n  a\n  :::\n^ c\n", "- a\n+\n- | x |\n^ c\n", "> - ![a](b)\n> ^ c\n",
     "- > | a |\n> ^ c\n", "| a |\n> ^ c\n"].each do |source|
      expect(scoped(source, 'Generic.Subheading')).to be_empty, source
    end
    ["- | a |\n ^ c\n", "- - | a |\n    ^ c\n", "> - | a |\n>   ^ c\n", "> - | a |\n^ c\n", "- > a\n  ^ c\n", "> > a\n> ^ c\n",
     "- a\n+\n| x |\n^ c\n", "- a\n+\n> b\n>\n> d\n^ c\n", "- a\n+\n::: x\n| a |\n^ c\n:::\n", "- a\n+\n::: figure\nx\n:::\n^ c\n",
     "- a\n\n| x |\n^ c\n"].each do |source|
      expect(scoped(source, 'Generic.Subheading')).to eq(['c']), source
    end
  end

  it 'reads a line without its quote marks as text of the quoted paragraph (C2-B-024)' do
    expect(lex("> a\n# N\n")).to eq [%w[Punctuation >], ['Generic.Emph', ' a'], ['Text', "\n# N\n"]]
    ["> a\n%% c\n# N\n", "> > a\n> # N\n", "- > a\n  # N\n", "> - a\n# N\n", "> a\n{.x}\n# N\n", "> ![a](b)\n# N\n", "> : a\n# N\n",
     "> a\n# N\n  more\n> # M\n", "> a\n:: t\n", "  > a\nb\n> # N\n"].each do |source|
      expect(headings(source)).to be_empty, source
    end
    ["> a\n>\n# N\n", "> a\n\n# N\n", "> | a |\n# N\n", "> ::: |\n> a\n# N\n", "> a\n+\n# N\n", "> a\n%%%\nx\n%%%\n# N\n", "> :: t\n# N\n"].each do |source|
      expect(headings(source).last).to eq('N'), source
    end
    lexer = described_class.new
    tokens = ["> a\n", "# N\n", "\n", "# M\n"].flat_map.with_index { |piece, index| (index.zero? ? lexer.lex(piece) : lexer.continue_lex(piece)).to_a }
    expect(tokens.select { |token, _| token.qualname == 'Generic.Heading' }.map(&:last)).to eq ['M']
  end

  it 'ends a quoted paragraph at a list, a term or a definition around the quote' do
    marks = ->(source) { lex(source).select { |name, _| %w[Punctuation Literal.Number.Integer].include?(name) }.map(&:last).drop(1) }
    {
      "- > a\n- b\n" => %w[> -], "- > a\n  - b\n" => %w[> -], "- > a\n2. b\n" => %w[> 2.], ":: t\n: > a\n: b\n" => %w[: > :],
      ":: t\n: > a\n:: b\n" => %w[: > ::], "- ::: x\n  > b\n- c\n" => %w[::: > -], "[^1]: > a\n[^2]: b\n" => ['1', ']:', '>', '[^', ']:'].drop(1),
      "- > ::: x\n  > a\n- b\n" => %w[> ::: > -]
    }.each { |source, expected| expect(marks.call(source)).to eq(expected), source }
    {
      "> a\n- b\n" => [], "> - a\n- b\n" => %w[-], "- > a\n  2. b\n" => %w[>], "- > a\n-\n" => %w[>], ":: t\n: > a\n- b\n" => %w[: >],
      ":: t\n: > a\n  : b\n" => %w[: >], "- a\n\n  ::: x\n  > b\n  - c\n" => %w[::: >], "- > a\n[^2]: b\n" => %w[> [^ ]],
      "- a\n+\n::: x\n> b\n- c\n:::\n" => %w[::: > :::]
    }.each { |source, expected| expect(marks.call(source)).to eq(expected), source }
    lexer = described_class.new
    expect(lexer.lex("- > a\n").to_a.length + lexer.continue_lex("- b\n").count { |token, _| token.qualname == 'Punctuation' }).to eq 6
  end

  it 'reads the blocks of a quote whose marks are indented' do
    ["> # a\n  > b\n", "> :: a\n  > b\n", "  > # a\n> b\n"].each { |source| expect(headings(source)).to eq(['a']), source }
    ["  > # a\n# b\n", "  > ***\n# b\n", "  > :: a\n# b\n", "  > | a |\n# b\n", "- a\n\n  > ```\n  > x\n  > ```\n# b\n"].each do |source|
      expect(headings(source).last).to eq('b'), source
    end
    expect(scoped("> > a\n> ^ c\n  > b\n", 'Generic.Subheading')).to eq ['c']
  end

  it 'attaches a caption to the fence, not to a block of another item' do
    ["> ```\n> x\n> ```\n> ^ c\n", "> ```ruby\n> x\n> ```\n> %% y\n> ^ c\n", "> > ```\n> > x\n> > ```\n> > ^ c\n",
     "> - ```\n>   x\n>   ```\n>   ^ c\n", "> ```\n> x\n^ c\n"].each do |source|
      expect(scoped(source, 'Generic.Subheading')).to eq(['c']), source
    end
    ["- > > a\n- > ^ b\n", "> | a |\n- > ^ b\n", "- > ![w](b)\n- > ^ W\n", "> - +\n^ c\n", ": ![w](b)\n%% w\n^ W\n", ": ![w](b)\n^ W\n"].each do |source|
      expect(scoped(source, 'Generic.Subheading')).to be_empty, source
    end
  end

  it 'keeps an item of a quote open around a nested quote' do
    ["> - a\n>\n>   > q\n> - b\n", "> - # h\n>   > q\n> - b\n", "> - | a |\n>   > q\n> - b\n", "> > - a\n> >\n> >   > q\n> > - b\n"].each do |source|
      expect(scoped(source, 'Punctuation').last).to eq('-'), source
    end
    expect(scoped("> :: t\n> : a\n>\n>   > q\n> : b\n", 'Punctuation').last).to eq ':'
    ["> - a\n>\n>   > q\n> ^ c\n", "> - | a |\n  > ^ c\n", "> - > a\n  > ^ c\n", "> - > | a |\n> > ^ c\n"].each do |source|
      expect(scoped(source, 'Generic.Subheading')).to be_empty, source
    end
    ["> > - | a |\n> %% z\n> ^ c\n", "> a\n>\n> > %% z\n> ^ c\n", "> a\n^ \tc\n", "> > a\n> ^ \tc\n", "> - | a |\n  >   ^ c\n"].each do |source|
      expect(scoped(source, 'Generic.Subheading').map(&:strip)).to eq(['c']), source
    end
    expect(scoped("> - > a\n  > > b\n", 'Punctuation')).to eq %w[> - > >]
    expect(scoped("> a\n+\n[w]: /x\n", 'Name.Label')).to be_empty
  end

  it 'keeps the blocks of an attached quote and of a quoted item apart' do
    ["- a\n+\n> b\n>\n> ```\n> x\n> ```\n", "- a\n+\n> # T\n> ```\n> x\n> ```\n", "- a\n+\n> - b\n>   ```\n>   x\n>   ```\n"].each do |source|
      expect(scoped(source, 'Literal.String.Backtick').join).to include('x'), source
    end
    ["- > > a\n  > - b\n", "1. > > a\n   > - b\n"].each { |source| expect(scoped(source, 'Punctuation').last).to eq('>'), source }
    ["> - a\n>\n>   : b\n> - c\n", "> - a\n>\n>   b\n> - c\n", "> - a\n>\n>   [r]: /u\n> - b\n", "> - - | a |\n>   ^ b\n> - c\n"].each do |source|
      expect(scoped(source, 'Punctuation').last).to eq('-'), source
    end
    lexer = described_class.new
    lexer.lex("> a\n").to_a
    expect(lexer.continue_lex("b\n> # N\n").map { |token, value| [token.qualname, value] })
      .to eq [['Text', "b\n"], %w[Punctuation >], ['Generic.Emph', ' # N'], ['Text', "\n"]]
  end

  it 'gives a quote its caption below an attached list and no unclosed fence below a comment' do
    expect(scoped("> b\n+\n- a\n\n- | t |\n^ c\n", 'Generic.Subheading')).to be_empty
    ["> b\n+\n- | t |\n^ c\n", "> b\n+\n- a\n- | t |\n^ c\n", "> b\n+\n- a\n  | t |\n^ c\n", "> b\n+\n- ```\n  x\n  ```\n^ c\n"].each do |source|
      expect(scoped(source, 'Generic.Subheading')).to eq(['c']), source
    end
    ["> ```\n> x\n%% z\n^ c\n", "> ```\n%% z\n^ c\n"].each { |source| expect(scoped(source, 'Generic.Subheading')).to be_empty, source }
    expect(scoped("- a\n+\n> b\n2. c\n", 'Literal.Number.Integer')).to be_empty
    expect(scoped("1. a\n+\n> b\n2. c\n", 'Literal.Number.Integer')).to eq %w[1. 2.]
  end

  it 'reads a definition in a quote as text and the block that a quoted item attaches' do
    ["> [a]: /u\n# h\n", "> *[a]: u\n# h\n", "> [^1]: a\n# h\n"].each { |source| expect(headings(source)).to be_empty, source }
    expect(headings("> - +\n# b\n")).to eq ['b']
    expect(scoped("> - +\n- a\n", 'Punctuation')).to eq %w[> - -]
    expect(scoped("> - +\nx\n- a\n", 'Punctuation')).to eq %w[> -]
    expect(scoped("- +\n> # a\n> b\n- c\n", 'Punctuation')).to eq %w[- > # > -]
    expect(headings("  > # a\n>   b\n").join).to eq 'a   b'
    lexer = described_class.new
    lexer.lex("> {.x}\n").to_a
    expect(lexer.continue_lex("# b\n").map { |token, _| token.qualname }).to include 'Generic.Heading'
  end

  it 'reads inline markup over a line without its quote marks' do
    expect(lex("> *e\nf*\n")).to eq [
      %w[Punctuation >], ['Generic.Emph', ' '], %w[Punctuation *], ['Generic.Strong', 'e'], ['Text', "\n"], ['Generic.Strong', 'f'],
      %w[Punctuation *], ['Text', "\n"]
    ]
    {
      "> *e\n%% c\nf*\n" => 'ef', "> > *e\n> f*\n" => 'e f', "> *e\nf\n> g* h\n" => 'ef g', "> - *e\nf*\n" => 'ef', "- > *e\n  f*\n" => 'e  f',
      "> *e\n\nf*\n" => '', "> *e\n^ f*\n" => '', "> # *e\nf*\n" => '', "> *e\n| f* |\n" => ''
    }.each { |source, text| expect(scoped(source, 'Generic.Strong').join).to eq(text), source }
    expect(lex("> a\r\n*b\r\nc*\r\n").map(&:last).join).to eq "> a\r\n*b\r\nc*\r\n"
  end

  it 'reads a code span on below a quote only where its paragraph goes on' do
    ["> a `b\n> c\n| t |\n", "> a `b\n> c\nd\n", "> a `b\nc\n%% x\nd`\n", "> a `b\n> c\n> ::: x\n> d`\n> :::\n", "> a `b\n\nc`\n"].each do |source|
      expect(scoped(source, 'Literal.String.Backtick').join).not_to include('b'), source
    end
  end

  it 'ends the fence of a nested quote where the item around that quote ends (C2-B-025)' do
    ["> - > ```\n> > | x |\n> > ^ cap\n", "> > - > ```\n> > > | x |\n> > > ^ cap\n"].each do |source|
      expect(scoped(source, 'Generic.Subheading')).to eq(['cap']), source
      expect(scoped(source, 'Literal.String.Backtick').join).not_to include('x'), source
    end
    expect(scoped("> - > ```\n>   > | x |\n>   > ```\n", 'Literal.String.Backtick').join).to include '| x |'
  end

  it 'counts a caption in a quote from its marks, not from the item that holds the quote' do
    ["- - a\n+\n> b\n> | t |\n> ^ cap\n", "- - a\n+\n> ![w](b)\n> ^ cap\n", "- - a\n+\n> ```\n> x\n> ```\n> ^ cap\n",
     "- - a\n+\n> | t |\n> %% c\n> ^ cap\n"].each do |source|
      expect(scoped(source, 'Generic.Subheading')).to eq(['cap']), source
    end
  end

  it 'reads on in a quoted paragraph whose next marked line comes in another piece' do
    ["> a\n> # N\n", "> a\nb\n> # N\n", "> > a\n> b\n> > - c\n", "- > a\n  > # N\n", "> ![w](b)\n> %% c\n> ^ cap\n",
     "> a\n>\n> # N\n", "> a\nb\n> | t |\n", "> * * *\n> {.x}\n> ![w](b)\n> * * *\n"].each do |source|
      expect(lex_pieces(source.lines)).to eq(lex(source)), source
    end
    [["> a\n", "\nb\n"], ["> a\n", "\n# b\n"], ["> a\r\n", "\r\n- b\r\n"], ["> ::: |\n>", " a\n> b\n# M\n"],
     ["- > ::: |\n ", " > a\nb\n# M\n"], ["> ::: |\n", " ", " ", "> a\n# M\n"], ["> ![w](b)\n", "\n", " ", " ", "^ c\n"],
     ["|t|\n", "\n", " ", " ", "^ c\n"], ["|t|\n", "\n", " ", "", "^ c\n"],
     ["> a\n", " ", " ", "b\n", "> # N\n"], ["> a\n", " ", "\n", "# N\n"]].each do |pieces|
      expect(lex_pieces(pieces)).to eq(lex(pieces.join)), pieces.inspect
    end
  end

  it 'closes a line block with the quote that holds it' do
    ["> ::: |\n> a\n\n> b\nc\n# M\n", "> > ::: |\n> > a\n>\n> > b\nc\n# M\n"].each do |source|
      expect(headings(source)).to be_empty, source
    end
    expect(headings("> ::: |\n> a\n>\n> b\n# M\n")).to eq ['M']
    expect(headings("> ::: |\n> a\n+\n> b\n# M\n")).to eq ['M']
  end

  it 'takes only a region line, not a comment that names one, for the end of a table' do
    expect(scoped("| a |\n%% note %% #region title\n^ cap\n", 'Generic.Subheading')).to eq ['cap']
    expect(scoped("| a |\n%% #region title\n^ cap\n", 'Generic.Subheading')).to be_empty
  end

  it 'finds the caption of a quoted image below comments' do
    expect(scoped("> ![a](b)\n> %% c\n> ^ cap\n", 'Generic.Subheading')).to eq ['cap']
    expect(scoped("> ![a](b)\n> %% c\n> d\n> ^ e\n", 'Generic.Subheading')).to be_empty
  end

  it 'ends a definition list at three blank lines and at a region line' do
    [":: t\n\n\n\n: d\n", ":: t\n\n\n%% c\n\n: d\n", ":: t\n%% #region r\n: d\n",
     "> :: t\n> a\n> : d\n"].each do |source|
      expect(scoped(source, 'Punctuation')).not_to include(':'), source
    end
    expect(scoped(":: t\n: *a\n::\tb*\n", 'Generic.Strong').join).to eq "a::\tb"
  end

  it 'counts the tab stops of a quoted heading from the start of the line' do
    expect(headings(">   # a\n> \tb\n")).to eq ['a']
    expect(headings(">   # a\n>    b\n").join).not_to eq 'a'
    expect(headings("> # a\n> \tb\n").join).not_to eq 'a'
  end

  it 'reads the next description below the last one' do
    expect(scoped(":: t\n: a\n\n: b\n%% x\n: c\n\n%% y\n: d\n", 'Punctuation').count(':')).to eq 4
    expect(scoped(":: t\n: a\n\n\n\n: b\n", 'Punctuation').count(':')).to eq 1
    expect(scoped(":kbd[a `` `b]\n%% c\nd`` e\n", 'Name.Function')).not_to be_empty
  end

  it 'lexes many descriptions of one term in linear time' do
    cost = lambda do |source|
      start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
      lex(source)
      Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - start
    end
    [": d\n", "%% x\n: d\n", "# h\n: d\n"].each do |unit|
      small, large = [500, 4000].map { |count| cost.call(":: t\n#{unit * count}") }
      expect(large).to be < 24 * small, unit
    end
  end
end
