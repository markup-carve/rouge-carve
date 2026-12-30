# frozen_string_literal: true

require 'spec_helper'
require 'objspace'

# What a host relies on for any input: the tokens hold the whole source, and a
# finished document leaves nothing behind in the lexer.
RSpec.describe Rouge::Lexers::Carve do
  def cpu_seconds(source)
    2.times.map do
      start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
      described_class.new.lex(source).each {}
      Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - start
    end.min
  end

  %w[escape esc].each do |language|
    it "keeps the delimiters in an #{language} fence" do
      source = "```#{language}\nA <!B!> C\n```\n"
      tokens = described_class.new.lex(source).to_a
      expect(tokens.map(&:last).join).to eq source
      expect(tokens.map { |token, _| token.qualname }).not_to include 'Escape'
    end
  end

  it 'reads a string that changed between two continued calls' do
    source = +"*a*\n\n"
    lexer = described_class.new
    lexer.lex(source).each {}
    source.replace("*😀*\n\n")
    expect(lexer.continue_lex(source).to_a.map(&:last).join).to eq source
  end

  it 'holds no text of an earlier document after the next one' do
    sources = ['*bold*', '^[note]', "= T\n:: term\n: description", ":: a\n: b\n\n: c", "```ruby\nx = 1\n```"]
    lexer = described_class.new
    sources.each { |source| lexer.lex("#{source}\n\n#{'x' * 1_000}").each {} }
    lexer.lex("# After\n").each {}

    seen = {}.compare_by_identity
    queue = [lexer]
    while (object = queue.pop)
      next if seen[object] || object.is_a?(Module)

      seen[object] = true
      queue.concat(ObjectSpace.reachable_objects_from(object).to_a.reject { |o| o.is_a?(ObjectSpace::InternalObjectWrapper) })
    end
    expect(seen.keys.grep(String).select { |text| text.include?('x' * 1_000) }).to be_empty
  end

  {
    'emphasis' => "A café *bold* word.\n", 'separate paragraphs' => "A café *bold* word.\n\n",
    'notes and extensions' => "é ^[note] :kbd[x]\n\n", 'fences' => "é\n\n```\nx\n```\n\n",
    'braced forms' => "é {=mark=} {#note#}\n\n"
  }.each do |name, line|
    it "lexes #{name} in a non-ASCII document in linear time" do
      small = cpu_seconds(line * 500)
      large = cpu_seconds(line * 4_000)
      expect(large).to be < [small, 0.01].max * 20
    end
  end

  it 'reads a fence, comment or line block opener of any length' do
    ["`" * 200_000 + "\na\n", "%" * 200_000 + "\na\n", ":" * 200_000 + " |\n%%%\na\n"].each do |source|
      expect(described_class.new.lex(source).map { |_, value| value }.join).to eq source
    end
  end

  it 'closes a very long fence at a run of its own length only' do
    source = "#{'`' * 100_001}\n#{'`' * 100_000}\n#{'`' * 100_001}\n# a\n"
    tokens = described_class.new.lex(source).map { |token, value| [token.qualname, value.length] }
    expect(tokens).to include ['Literal.String.Backtick', 100_002], ['Generic.Heading', 1]
  end
end
