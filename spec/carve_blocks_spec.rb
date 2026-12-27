# frozen_string_literal: true

require 'spec_helper'

# Where blocks start and end, and which container owns them.
RSpec.describe Rouge::Lexers::Carve do
  def lex(source)
    tokens = described_class.new.lex(source).map { |token, value| [token.qualname, value] }
    expect(tokens.map(&:last).join).to eq source
    tokens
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
end
