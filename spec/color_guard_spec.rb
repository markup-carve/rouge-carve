# frozen_string_literal: true

require 'spec_helper'

# Every mark of a construct gets a token of its own, and text gets none.
RSpec.describe Rouge::Lexers::Carve do
  text_tokens = %w[Text Generic.Heading Generic.Subheading Generic.Emph Generic.Strong Generic.Deleted Generic.Inserted]

  constructs = {
    'heading' => ['== A {#id .c}', 'A {#id .c}'],
    'caption' => ["| a |\n^ Cap {#id}", 'a Cap {#id}'],
    'caret on the first line' => ['^ x', '^ x'],
    'free braces' => ["a {x} c {.d}\n\n- {.b} x{.c}", 'a {x} c {.d} {.b} x{.c}'],
    'braces behind text' => ['(x){.a} \\*{.b} @ann{.c} #tag{.d} a@b{.e} ...{.f}', '(x){.a} {.b} {.c} {.d} a@b{.e} {.f}'],
    'attributes' => ['*a*{.x}{.y} [b]{.y} `c`{.z} <https://a.b>{.q} :sym:{.s} ![i](/u){.e} [H][]{.g} {=h=}{.t} {# c #}{.u}', 'a h'],
    'attributes of bodies' => [':kbd[a {.x}]{.r} ^[n]{.s} */a/*{.b}', 'n a'],
    'attributes of a label over two lines' => ["[a\nb]{.c} a]{.d}", '[a b] a]{.d}'],
    'attributes of markers' => ["-{.a}{.b} x\n\n1.{.a}{.b} y", 'x y'],
    'definitions' => ["[a]: /u {.c}\n[b]: /u\n  \"T\" {.c}\n[c]: /u\n  'T'\n  {.c}\n[d]: /u \"T\"\n  \"U\"", '"U"'],
    'definition with no part left' => ["[a]: /u {.c}\n  \"T\"\n\n[b]: /u \"T\"  \n  \"U\"\n\n[c]: \"T\"\n  \"U\"", '"T" "U"'],
    'definition with braces in the destination' => ["[a]: <foo>{.c}\n  \"T\"", ''],
    'attributes behind an empty block' => ['[s]{}{.b} :x[a]{}{.b} [a](u){}{.b}', '{}{.b}'],
    'comment shape of 0.1' => ['x {>> *n* <<} y', 'x {>> n <<} y'],
    'typography' => ['a(tm) +- b ++- -+- +-+ (TM) c -- d ... x--+-y', 'a b ++- -+- +-+ (TM) c d xy'],
    'typography behind an escaped dash' => ["x\\--+-y\n\nx\\\\--+-y\n\nx\\---+-y", 'x-+-y xy xy'],
    'raw inline' => ['x `<b>`{=html} `a`{=html .x} !`a`{=html} {=html}', 'x {=html .x} {=html} {=html}'],
    'cell prefixes' => ["|={>}{.c} B |={>}C |\n|{>.c} b |{?^}{.d} c |\n|{.c}{>} d |{>}{<} e |", 'B C b c {>} d {<} e'],
    'row attributes' => ["| a | {.x}{.y}\n| b |{.z}\n\n| c |  {.z}", 'a b | c | {.z}'],
    'spans' => ["| a | b | < |\n%% c\n| ^ | c | d |", 'a b c d'],
    'span marks that join nothing' => ["| < | ^ |\n\n| a | < |\n| ^ | b |", '< ^ a ^ b'],
    'span behind a prefix' => ["|{>} a | b |\n|{>}^|{.c} < |", 'a b <'],
    'span below the head' => ["|= a |\n| ^ |", 'a ^'],
    'span in a declared head' => ["{header-rows=2}\n|= a |\n| ^ |", 'a'],
    'span into a declared foot' => ["{.a}\n{footer-rows}\n%% c\n| a |\n| ^ |", 'a ^'],
    'span into a declared body' => ["{body-rows=\"1,1\"}\n| a |\n| ^ |", 'a ^'],
    'span into a foot above a quoted table' => ["{footer-rows}\n| a |\n| ^ |\n> | x |", 'a ^ x'],
    'span into a foot in an item' => ["- {footer-rows}\n  | a |\n  | ^ |\n| x |", 'a ^ x'],
    'span into a foot in an item of a quote' => ["> - {footer-rows}\n>   | a |\n>   | ^ |\n> | x |", 'a ^ x'],
    'span into a foot below an empty body' => ["{footer-rows=1 body-rows}\n|= A |\n|= ^ |", 'A ^'],
    'span into a foot below a quoted comment' => ["> {footer-rows}\n> | a |\n> %% c\n> | ^ |", 'a ^'],
    'span into a foot above a quoted comment' => ["{footer-rows}\n| a |\n| ^ |\n> %% c\n| b |\n\n> {footer-rows}\n> | c |\n> | ^ |\n> > %% d\n> | e |", 'a ^ b c ^ e'],
    'span above a comment outside the quote of its table' => ["> {footer-rows}\n> | a |\n> | ^ |\n%% c\n> | b |", 'a b'],
    'span below an empty body with an empty column entry' => ["{body-rows footer-rows body-header-cols=\"\"}\n|= A |\n|= ^ |", 'A'],
    'span below an invalid empty body' => ["{body-rows footer-rows body-header-cols=\"1\"}\n|= A |\n|= ^ |", 'A'],
    'span below an invalid partition' => ["{body-rows=\"1,1\" body-header-cols=\"1\"}\n| a |\n| ^ |\n\n{body-rows=\"1,1,\"}\n| a |\n| ^ |", 'a a'],
    'span below a quoted key' => ["{title=\"a footer-rows=1 b\"}\n| a |\n| ^ |", 'a'],
    'span below a cell of a plus row' => ["| a |\n+ b | c |\n| ^ | ^ |", 'a b c'],
    'span in items' => ["- | a |\n  | ^ |\n- | ^ |", 'a ^'],
    'span in a quote' => ["> | a |\n> | ^ |\n| ^ |", 'a ^'],
    'plus' => ["- a\n+\nb\n\n- +\n# H", 'a b H']
  }

  constructs.each do |name, (source, text)|
    it "colors the marks of #{name} and nothing else" do
      tokens = described_class.new.lex("#{source}\n").to_a
      expect(tokens.map(&:last).join).to eq "#{source}\n"
      plain = tokens.map { |token, value| text_tokens.include?(token.qualname) ? value : (value =~ /\s\z/ ? ' ' : '') }
      expect(plain.join.split.join(' ')).to eq text
    end
  end

  it 'emits only tokens that a bundled theme colors' do
    themes = Rouge::Theme.registry.values.uniq
    tokens = constructs.values.flat_map { |source, _| described_class.new.lex("#{source}\n").to_a.map(&:first) }.uniq
    # The themes of Rouge 3 give `Literal` no color.
    tokens -= [Rouge::Token::Tokens::Text, Rouge::Token::Tokens::Literal]
    plain = tokens.select { |token| themes.none? { |theme| token.token_chain.any? { |part| part != Rouge::Token::Tokens::Text && theme.styles.key?(part) } } }
    expect(plain.map(&:qualname)).to be_empty
  end

  it 'lexes rows, braces and typography in linear time' do
    seconds = lambda do |source|
      start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
      described_class.new.lex(source).each {}
      Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - start
    end
    { 'a (' => '', '+' => '', '| a ' => '|', "{footer-rows}\n| a |\n| ^ |\n\n" => '', '|{>.a ' => '|', 'a {.b}' => '', '`a`{=h}' => '', "{.a}\n" => '| a |' }.each do |unit, tail|
      small, large = [500, 4_000].map { |count| seconds.call("#{unit * count}#{tail}\n") }
      expect(large).to be < [small, 0.01].max * 20, unit
    end
    small, large = [500, 4_000].map { |count| seconds.call("{body-rows=\"#{(['1'] * count).join(',')}\"}\n#{"| a |\n" * count}") }
    expect(large).to be < [small, 0.01].max * 20
  end
end
