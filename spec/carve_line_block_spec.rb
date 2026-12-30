# frozen_string_literal: true

require 'spec_helper'

# The body of a line block is text apart from its closer and comment blocks (C2-B-123).
RSpec.describe Rouge::Lexers::Carve do
  def lex(*pieces)
    lexer = described_class.new
    tokens = pieces.each_with_index.flat_map { |piece, index| (index.zero? ? lexer.lex(piece) : lexer.continue_lex(piece)).to_a }
    expect(tokens.map(&:last).join).to eq pieces.join
    tokens.map { |token, value| [token.qualname, value] }
  end

  def headings(*pieces)
    lex(*pieces).select { |name, _| name == 'Generic.Heading' }.map(&:last)
  end

  body = ['# a', '= a', '- a', '1. a', '```', '| a |', '^ a', '{.x}', '::: note', '%% a', 'a %% b', '***', '> a', '[r]: /u', ':: a', '*a', 'b*']

  { 'the document' => '', 'a quote' => '> ', 'an item' => '  ', 'a quoted item' => '>   ' }.each do |place, margin|
    it "reads every line in #{place} as text" do
      opener = { '  ' => '- ', '>   ' => '> - ' }.fetch(margin, margin)
      tokens = lex("#{opener}::: |\n#{body.map { |line| "#{margin}#{line}\n" }.join}#{margin}:::\n#{margin}# end\n")
      inside = tokens.drop_while { |_, value| value != '|' }.drop(1).take_while { |_, value| value != ':::' }
      inside -= [%w[Punctuation >]]
      expect(inside.map(&:first).uniq - %w[Text Generic.Emph]).to be_empty
      expect(tokens).to include %w[Generic.Heading end]
    end
  end

  it 'reads inline markup within one line' do
    expect(lex("::: |\n# *a* `b`\n:::\n")).to include %w[Generic.Strong a], ['Literal.String.Backtick', 'b']
  end

  it 'hides a comment block, which the closer of the line block ends too' do
    expect(lex("::: |\n%%%\n# a\n%%%\n# b\n:::\n# c\n")).to include ['Comment', "# a\n"], %w[Generic.Heading c]
    expect(headings("::: |\n%%%\n# a\n:::\n# b\n")).to eq ['b']
    expect(headings("> ::: |\n> %%%\n> # a\n> :::\n> # b\n")).to eq ['b']
    expect(headings("- ::: |\n  %%%\n\n# b\n")).to eq ['b']
  end

  it 'closes at a run of its own width or longer' do
    expect(headings(":::: |\n:::\n# a\n::::\n# b\n")).to eq ['b']
    expect(headings("::: |\n# a\n    :::::\n# b\n")).to eq ['b']
  end

  it 'takes a line that its item does not own into an open stanza only' do
    expect(headings("- ::: |\n  a\nb\n  # c\n")).to be_empty
    expect(headings("- ::: |\n  a\nb\n# c\n")).to eq ['c']
    expect(headings("- ::: |\n  a\n\nb\n\n# c\n")).to eq ['c']
    expect(headings("- ::: |\n  a\n%% x\n  # b\n")).to be_empty
    expect(headings("1. ::: |\n   a\n> # b\n")).to eq ['b']
    expect(headings("> ::: |\n> a\nb\n> # c\n# d\n")).to eq ['d']
  end

  it 'takes what a plus attaches below its opener' do
    ['> ', '- '].each do |marker|
      expect(headings("#{marker}::: |\n+\n> b\n\n# c\n:::\n# d\n")).to eq ['d']
    end
    expect(headings("> ::: |\n> a\n+\n# b\n")).to eq ['b']
  end

  it 'attaches a plus to a list item or a quote only' do
    expect(headings(":: term\n: ::: |\n+\n```\n# a\n```\n# b\n")).to eq %w[term b]
  end

  it 'takes a line without its quote marks into an open stanza' do
    expect(headings("> ::: |\n> a\n- b\n> :::\n# c\n")).to eq ['c']
    expect(headings("> - ::: |\n>   # a\n> b\n>   # c\n")).to be_empty
  end

  it 'ends at a line that its description or quoted item does not own' do
    expect(headings(":: t\n: ::: |\n  a\n:: t2\n: b\n")).to eq %w[t t2]
    expect(headings("> > - ::: |\n> > # b\n")).to eq ['b']
  end

  it 'leaves the line block of a quote that has ended' do
    expect(headings("> :::: |\n:::\n> ::::\n> # a\n")).to eq ['a']
  end

  it 'goes on in the next piece of a document' do
    ["- ::: |\n+\n# h\n:::\n# d\n", "::: |\n# a\n\n%%%\n# b\n%%%\n# c\n:::\n# d\n", "- ::: |\n  # a\n  :::\n# d\n", "> ::: |\n> # a\n> :::\n# d\n"].each do |source|
      source.length.times.select { |at| at.positive? && source[at - 1] == "\n" }.each do |cut|
        expect(headings(source[0...cut], source[cut..-1])).to eq(['d']), [source, cut].inspect
      end
    end
  end

  it 'goes on in the next piece within a quote' do
    source = "> ::: |\n> one %% two\n- b %% c\n> - d\n> :::\n# e\n"
    (source.index('one')..source.index("> :::\n#")).each do |cut|
      next if source[0...cut].match?(/\n[> ]+\z/)

      expect(headings(source[0...cut], source[cut..-1]).last.to_s).to end_with('e'), cut.inspect
      expect(lex(source[0...cut], source[cut..-1]).map(&:first)).not_to include('Comment') unless source[cut - 1] == '%'
    end
  end

  it 'leaves an empty line block when its quote has ended' do
    expect(headings("> ::: |\n%% c\n> # a\n")).to eq ['a']
    expect(lex("> ::: |\n- > ::: |\nb\n").count { |token| token == %w[Operator |] }).to eq 2
  end

  it 'keeps blocks in the other layout forms' do
    expect(headings("::: \\\n# a\n:::\n\n::: >\n# b\n:::\n")).to eq %w[a b]
  end

  it 'lexes in linear time' do
    seconds = lambda do |source|
      start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
      described_class.new.lex(source).each {}
      Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - start
    end
    percent = "::: |\n%s\n:::\n"
    small, large = [500, 4_000].map { |count| seconds.call(format(percent, '%% ' * count)) }
    expect(large).to be < [small, 0.01].max * 20
    [['::: |', '# a'], ['::: |', '%%%'], ['', "::: |\na\n:::"], ['> ::: |', '> a'], ['- ::: |', "  a\nb"], ['', "> ::: |\n+\nb\n:::\n"]].each do |opener, line|
      small, large = [500, 4_000].map { |count| seconds.call("#{opener}\n#{"#{line}\n" * count}") }
      expect(large).to be < [small, 0.01].max * 20, line
    end
  end
end
