# Changelog

## [Unreleased]

## [0.2.2] - 2026-12-31

### Fixes

- Fences marked `escape` or `esc` keep their delimiter characters, and a reused lexer no longer holds the text of earlier documents (#57).
- Documents with non-ASCII text lex in time proportional to their length (#57).
- Code spans, emphasis and comments may go on in the next line and no longer leave their block or table cell. Nested brackets in labels and balanced parentheses in link destinations are read as one label or destination (#58).
- A code fence closes at any indentation and ends with the list item that holds it. A list marker may be followed by any block, and files with CRLF line ends are read like files with LF (#59).
- A `+` line is an operator only where it continues a list item or a blockquote. A caption needs its block directly above it, which can be a `::: >` quote, and an include directive alone on its line is a block (#60, #70).
- `Rouge::Lexer.find('carve').demo` returns the packaged demo instead of raising an error (#61).
- Inline markup in a blockquote runs over all lines of the quoted paragraph. A term ends at the first line that is not indented, and an unindented `+` that attaches code to a list item no longer ends the fence of that item (#63).
- A line below a quoted paragraph that lacks its quote marks is lexed as part of that paragraph, so `# N` there is no heading and emphasis and code spans run over both lines (#64, #65).
- A comment-only line ends an open `{>>`, `{#` or `{%`, and no longer keeps a `+` row or the caption of an image from the block above it (#64, #65).
- A blockquote with indented marks opens headings, tables and fences, and a definition line in a blockquote is text (#64, #65).
- A caption line that the item of its table, code block or quote does not own is text (#64, #65).
- A quoted paragraph goes on over the marked lines of the next piece when a host passes a document to `continue_lex` in pieces (#64, #65).
- Braces that Carve prints as text have no color: `{#id}` behind a heading, `{x}` in running text and the 0.1 comment form `{>> n <<}` (#66).
- Every line of a line block (`::: |`) is text apart from its closer and comment blocks. Headings, lists and comments in it had block colors, and a line of three backticks turned the rest of the document into code (#68).
- `+-` behind an escaped hyphen, and a `^` cell in the footer of a table that ends at a quoted comment, are text (#67, #68).
- A code fence or comment block with more than 100,000 marks in its opener no longer raises a `RegexpError` (#68).

### Improvements

- Cell prefixes such as `|={>}`, the span marks `^` and `<` where they join another cell, raw inline formats such as `{=html}`, `(tm)` and `+-`, and a link definition's title and attributes on lines of their own are highlighted (#66).

## [0.2.1] - 2026-12-12

### Fixes

- Highlight all twelve exact Carve 0.2.1 arrows and standalone comparison signs without coloring prefixes of longer runs (#54).
- The lexer no longer claims `*.carve` files; `.crv` is the only Carve file extension (#50).

## [0.2.0] - 2026-12-04

The `carve` lexer highlights Carve 0.2 syntax.

### Breaking

- Replace the 0.1 `carve` lexer with the 0.2 rule graph. `carve` and `crv` (`*.crv`, `*.carve`) now highlight Carve 0.2 syntax (#40, #41, #42).

### Fixes

- Documents with many unclosed openers highlight in linear time (#44).

### Improvements

- Snippet definitions (`{$name}: value`) and uses (`{{ $name }}`) are highlighted (#47).
- Leaf extension lines, glued div names, continued heading and caption labels and typed metadata blocks after line 1 are highlighted (#48).

## [0.1.5] - 2026-11-12

- Braced cell alignment (`|={>} Price |`, `|={<^ .x} Name |`, `|{~} 1 |`) lexes as an attribute with its alignment run as an operator, like the deprecated `|=>` prefix; cell pipes and escaped pipes stay outside it (#37).
- `->`, `<-`, `<->` and `=>` are text, and `-->` and `<--` need their exact hyphen run (#38).
- A mention or tag name needs an ASCII letter (#38).
- A first-line `---` opens frontmatter through the end of the document when no closer follows; a mid-document `---` never does (#38).
- A letter or roman marker with a dot needs two spaces, and a definition term is one line (#38).
- A code fence opener and a `%%%` comment span open without a closer lookahead, and a multiline attribute block continues only on lines indented past its `{` (#38).

## [0.1.4] - 2026-10-23

- `csv` and `tsv` fence bodies are highlighted: every field has its own token type and the separator is an operator, colored apart from the fields in the default styles (#25, #26, #27, #28).
- A lone `+` is a continuation marker, tokenized as an operator, only where the engine reads one: at an open container's marker column with a non-list block below, or as the first block after an opener (#29, #30, #32). A prose line ending in `+` is not scoped (#31).
- A quote-prefixed `+` needs one space after each `>`: `>+`, `>>+` and `>> +` are paragraph text (#33).
- A quote opened on a list item line (`- > q`) scopes its `>`, and `- > +` is a marker when the next line starts a non-list block at column 0, at the line's column or at the owning quote's column (markup-carve/carve#3421). A stacked `> > +` takes its follower only at column 0 or the first quote's column (#34).
- A `:` left of the `::` column of the definition list it would continue is paragraph text (markup-carve/carve#3458) (#34).

## [0.1.3] - 2026-10-14

0.1.2 was tagged without its `RougeCarve::VERSION` bump, so it never reached RubyGems. 0.1.3 is the first published release with its change.

- An include selector whose id starts with a digit is lexed as a selector. `{{ ch.crv #2024-plan }}` used to fall through to plain text (#15, #16).
- A footnote or abbreviation definition ends with its line. It used to turn the rest of the file into plain text, so no later heading, list or fence was recognized (#22).
- An inline footnote `^[` or extension `:name[` with no closing `]` in its block stays text instead of swallowing the blocks after it. A `]` inside a code span does not count, and a heading, caption or table cell keeps the body on its line (#22, #24).
- A blockquote line can open a block: `> # Heading`, `> - item`, and a fence whose lines carry the `>` prefix (#22).
- A `>` marks a quote only when a space or the line end follows it, so `>> x` is paragraph text and `> > x` nests, as in the engine (#22).
- A comment fence closes only on a `%` run of its own length, which may be followed by text. An opener with no such closer is a one-line comment, as in the engine (#22).
- A standalone attribute block no longer runs across a blank line (#22).
- Bare delimiters follow Carve's flanking rules, so `snake_case_name`, `/usr/local/bin`, `x=1 and y=2`, `2*3*4` and the text between `==>` arrows stay text (#23).
- Emphasis content is lexed inline: an escape, a code span, a link or another kind of emphasis inside a run keeps its own token, and `*a \* b*` closes where the engine closes it (#23). A run opened inside another must close before it, so `*a /b* c/` is strong `a /b` (#24).
- A list marker or a caption under a paragraph line stays text, as in the engine; headings, quotes, tables, containers and closed fences still interrupt it. A wrapped definition term keeps its definition (#23).
- A table row needs its closing pipe, `+` is no longer read as a bullet, and an alphabetic ordered marker is one letter or a roman numeral, so `Body.` is a word (#23).
- Lexing a long line of unclosed openers (`*a *a *a ...`, `{{ a {{ a ...`) is linear in its length; it used to be quadratic (#23).
- The gem now requires Rouge 3.30 or later. Rouge 3.0, which the old constraint admitted, cannot load the lexer (#23).

## [0.1.2] - 2026-10-08

- An include selector whose id starts with a digit is lexed as a selector. `{{ ch.crv #2024-plan }}` used to fall through to plain text, because the lexer required a letter or underscore first while the spec's `explicit_identifier` has admitted a leading digit since carve 0.1.8 (#15).

## [0.1.1] - 2026-09-21

- The reserved include directive `{{ path #section @key:value }}` (PART 9
  section 19, markup-carve/carve#291) is lexed BY PART: the path as
  `Name.Namespace`, the selector as `Name.Label`, and each option as
  `Name.Attribute` plus its value. It used to shred into the constructs its own
  selector is spelled with, so `#intro` in a path was colored as a hashtag.

## [0.1.0] - 2026-08-27

First release.

- Every Carve construct: headings, containers, fenced and raw blocks, tables
  with alignment and per-row attributes, definition lists, footnotes,
  citations, cross-references, attribute blocks, task items, critic markup,
  symbol shortcodes, mentions, tags and typographic runs.
- Fenced code is delegated to a lexer for its declared language; a `=FORMAT`
  raw block stays opaque, because a format is not a language.
- Fence widths are closed over per block, so a shorter inner fence does not
  end a wider one.
- Input preservation is gated: concatenating the token values reproduces the
  source exactly, checked over every document in the Carve corpus.
- Construct parity with the sibling grammars is gated against the same
  inventory the highlight.js definition answers to.
