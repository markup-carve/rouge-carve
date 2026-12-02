# frozen_string_literal: true

require 'spec_helper'

# Forms ruled after the first 0.2 grammar sync (carve#7271, carve#7274).
RSpec.describe Rouge::Lexers::Carve do
  def lex(source)
    described_class.new.lex(source).map { |token, value| [token.qualname, value] }
  end

  def scoped(source, name)
    lex(source).select { |token, _| token == name }.map(&:last)
  end

  it 'scopes the leaf extension line' do
    tokens = lex(%(::youtube[dQw4w9WgXcQ]{title="T" width=640}\n))
    expect(tokens.first(4)).to eq [%w[Punctuation ::], %w[Name.Function youtube], %w[Punctuation []],
                                   %w[Name.Function dQw4w9WgXcQ]].map { |t, v| [t, v == '[]' ? '[' : v] }
    expect(tokens).to include(['Name.Attribute', '{title="T" width=640}'])
  end

  it 'hides a bracket in a code span of a leaf label' do
    expect(scoped("::embed[`a]b`]\n", 'Name.Function')).to eq ['embed']
    expect(scoped("::embed[`a]b`]\n", 'Literal.String.Backtick')).to eq ['a]b']
    expect(scoped("::embed[a\\]b n]\n", 'Name.Function').first).to eq 'embed'
    expect(lex("::embed[a\\]b n]\n").first).to eq %w[Punctuation ::]
    expect(scoped("::embed[`a]b`]\n", 'Punctuation').last).to end_with(']')
  end

  it 'leaves names that end in - or _ and a colon behind a colon as text' do
    ["std::vec[0]\n", "x :a-[x] y\n", "x :a_[x] y\n", "::a[x] y\n"].each do |source|
      expect(scoped(source, 'Name.Function')).to be_empty, source
    end
  end

  it 'keeps the extension behind an escaped colon' do
    expect(scoped("a \\::name[x] b\n", 'Name.Function')).to eq %w[name x]
  end

  it 'scopes a glued div name' do
    expect(scoped(":::note\nBody.\n:::\n", 'Keyword.Namespace')).to eq ['note']
  end

  it 'continues a heading label on lines indented past its marker' do
    expect(scoped("= Release notes for the\n  spring update\n\nText.\n", 'Generic.Heading'))
      .to eq ['Release notes for the', '  spring update']
    expect(scoped("= A\nB\n", 'Generic.Heading')).to eq ['A']
    expect(scoped("  = A\n  B\n", 'Generic.Heading')).to eq ['A']
  end

  it 'continues a caption label on indented lines' do
    expect(scoped("| a |\n^ Cap that\n  runs on\n", 'Generic.Subheading').join).to include('runs on')
  end

  it 'opens a typed metadata block after line 1' do
    tokens = lex("Text.\n\n---yaml\nauthor: Ada\n---\n")
    expect(tokens).to include(%w[Keyword.Type yaml])
    expect(tokens).to include(['Comment.Special', "author: Ada\n"])
    expect(scoped("Text.\n---yaml\nauthor: Ada\n---\n", 'Keyword.Type')).to be_empty
    expect(scoped("= heading}\n---yaml\na: b\n---\n", 'Keyword.Type')).to be_empty
    expect(scoped("Text.\n\n{#ch1}\n---yaml\na: b\n---\n", 'Keyword.Type')).to eq ['yaml']
  end

  it 'scopes an ordered task box and every header cell mark' do
    expect(lex("1. [x] a\n")).to include(['Name.Constant', '[x]'])
    expect(scoped("|= x |= y |={<} z |\n", 'Operator').count('|=')).to eq 3
  end
end
