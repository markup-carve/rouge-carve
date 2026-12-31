# -*- coding: utf-8 -*- #
# frozen_string_literal: true


module Rouge
  module Lexers
    # Rouge emits a flat stream of tokens, so nested inline constructs can
    # share a content scope while retaining their punctuation.
    class Carve < RegexLexer
      class DelimitedTable < RegexLexer
        # Unquoted fields are Name::Variable (colored in the default Rouge
        # styles, unlike a bare Name); the header record's unquoted fields are
        # Name::Attribute.
        start { @header = true }

        def field_token
          @header ? Name::Attribute : Name::Variable
        end

        state :root do
          rule /"/ do
            token Str
            push :unquoted
            push :quoted
          end
          rule /[,\t]/ do |m|
            if m[0] == self.class::SEPARATOR
              token Keyword
            else
              token field_token
              push :unquoted
            end
          end
          rule /[^,\t\n]+/ do
            token field_token
            push :unquoted
          end
          rule /\n/ do
            token Text
            @header = false
          end
        end

        state :unquoted do
          rule /[,\t]/ do |m|
            if m[0] == self.class::SEPARATOR
              token Keyword
              pop!
            else
              token field_token
            end
          end
          rule /[^,\t\n]+/ do
            token field_token
          end
          rule /\n/ do
            token Text
            @header = false
            pop!
          end
        end

        state :quoted do
          rule /""/, Str::Escape
          rule /"/, Str, :pop!
          rule /[^"]+/, Str
        end
      end

      class CsvTable < DelimitedTable
        SEPARATOR = ','.freeze
      end

      class TsvTable < DelimitedTable
        SEPARATOR = "\t".freeze
      end

      # Rouge looks in its own gem, and up to version 4 it ignores a path that was set.
      def self.demo_file(*args)
        return super unless args.empty?

        @demo_file || Pathname.new(File.expand_path('../demos/carve', __dir__))
      end

      title 'Carve 0.2'
      desc 'Carve, a lightweight markup language for documents and the web'

      tag 'carve'
      aliases 'crv'
      filenames '*.crv'
      mimetypes 'text/x-carve'

      # State read from one document, which a new one must neither see nor retain.
      start do
        @bytes_source = @bytes = @separator_source = @separator_below = nil
        @content = @row_end = @open_text = @open_fence = @unfinished = nil
        @piece_length = @text_above = @line_open = nil
        @items = []
        @divs = []
        @patterns = {}
        @stanza_start = @in_stanza = @stanza_open = nil
        @marked_line = @attached = @span_table = @table_attrs = @captionable = @caption_indent = @caption_depth = @quote_end = @lazy = nil
        @term_stream = @def_stream = nil
        @term_pos = @def_pos = @quote_line_start = @quote_attached = @quote_above = @lazy_owners = @quoted_list = nil
      end

      # A leading margin. A byte order mark at the start of a document is not
      # content, so a block opener behind one is still a block opener.
      MARGIN = /[ \t﻿]*/.freeze

      # One attribute block (C2-I-028 to C2-I-033): parts between spaces, on one
      # line. A part of any other shape makes the whole run text.
      ATTR_KEYS = /\.[A-Za-z0-9_-]+|:(?:[A-Za-z0-9]{1,8}(?:-[A-Za-z0-9]{1,8})*)?|[A-Za-z_][A-Za-z0-9_-]*=(?:"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|[^\s"'{}|\\]+)|[A-Za-z][A-Za-z0-9_-]*/.freeze
      ATTR_PART = /(?:#{ATTR_KEYS}|\#[A-Za-z0-9_-]+)/.freeze
      ATTRS = /\{ *#{ATTR_PART}(?: +#{ATTR_PART})* *\}/.freeze
      # An empty block attaches to a span or an extension only; elsewhere it is text.
      EMPTY_ATTRS = /\{ *\}/.freeze

      TYPED_OPENER = /(---)( ?)([A-Za-z0-9]+)([ \t]*(?:\n|\z))/.freeze
      ATTRS_ONLY = /\A(?:#{ATTRS})+[ \t]*\z/.freeze

      # An extension name never ends in `-` or `_` (C2-I-094).
      EXT_NAME = /[a-zA-Z](?:[\w-]*[a-zA-Z0-9])?/.freeze

      # The rest of a leaf extension line after its `[` (C2-B-238): a label
      # whose brackets nest, where an escape or a code span hides a bracket,
      # then glued attribute blocks and nothing else.
      LEAF_REST = begin
        inner = /`[^`\n]*`|[^\[\]\\\n]|\\./.source
        label = "(?:#{inner})*"
        3.times { label = "(?:#{inner}|\\[#{label}\\])*" }
        /(#{label})(\])((?:#{ATTRS}|#{EMPTY_ATTRS})*[ \t]*)$/
      end

      # The same block as a STANDALONE ATTRIBUTE LINE, which may span lines
      # but not a blank one: a blank line ends the block it would attach to.
      # The inline form cannot span lines at all, because an unclosed inline
      # `{` would otherwise swallow the rest of the document.
      LINE_BREAK = '\n(?![ \t]*(?:\n|\z))'
      ATTRS_LINE = %r/
        \{(?=[.:}'"]|\#[\w-]+[\s}]|[A-Za-z][\w-]*(?:[=\s}]|$))(?:
          "(?:[^"\\\n]|\\.|#{LINE_BREAK})*"
          |'(?:[^'\\\n]|\\.|#{LINE_BREAK})*'
          |\{(?:[^{}\n]|#{LINE_BREAK})*\}
          |[^{}\n]
          |#{LINE_BREAK}
        )*\}
      /x.freeze
      # The same block as an interrupting line, whose continuations must be
      # indented (carve#5080). Exact at column 0; an indented block is checked
      # against its own `{` column in the :block rule.
      ATTRS_INTERRUPT = Regexp.new(ATTRS_LINE.source.gsub(LINE_BREAK, '\n(?=[ \t]+[^ \t\n])'), Regexp::EXTENDED)

      # A bracketed label that may itself contain three levels of brackets. A
      # regex cannot match arbitrarily balanced brackets, and a link label in
      # practice nests a level or two (`[t[z]](/u)`). Bounding the nesting keeps
      # the common shapes matching instead of stopping at the first inner
      # bracket, which is what a naive \[[^\]]*\] does.
      LABEL = begin
        inner = '[^\[\]\\\\\n]|\\\\.'
        pattern = "(?:#{inner})*"
        3.times { pattern = "(?:#{inner}|\\[#{pattern}\\])*" }
        Regexp.new("\\[#{pattern}\\]").freeze
      end

      # A footnote or reference label, where an escape may hide a bracket.
      LABEL_TEXT = /(?:\\.|[^\[\]\\\n])+/.freeze

      # What stands in the parentheses of a link: a destination whose own
      # parentheses pair up or are escaped, then a title. Anything else runs to
      # the first closing parenthesis.
      LINK_TARGET = begin
        inner = '[^()\\\\\s]+|\\\\.'
        dest = "(?>#{inner})*"
        3.times { dest = "(?>#{inner}|\\(#{dest}\\))*" }
        title = %q((?: +(?:"(?:[^"\\\\\n]|\\\\.)*"|'(?:[^'\\\\\n]|\\\\.)*') *)?)
        Regexp.new("(?=[^)\\n]*\\))(?:#{dest}#{title}(?=\\))|[^)\\n]*)").freeze
      end

      # An ordered marker: a number, one letter, or a roman numeral. `Body.`
      # is a word, not a marker, and an uppercase one with `.` needs two spaces,
      # so `J. R. R. Tolkien` is prose (carve#4811).
      ORDERED = "(?:\\d{1,9}[.)]|(?:[a-z]|[ivxlcdm]+)(?:\\)|\\.(?=(?:#{ATTRS})* ))|(?:[A-Z]|[IVXLCDM]+)(?:\\)|\\.(?=(?:#{ATTRS})*  )))"
      # The nine states of a task item; any other box is the item's text.
      TASK_BOX = '\\[[ !\\-/>?Xx_]\\]'

      # A list marker at the start of a line, as the list rules below read it.
      LIST_MARKER = "(?:[-*]|#{ORDERED}|\\.)(?:#{ATTRS})*(?:[ \\t]|$)"
      OPENER_RUN = "(?:(?:[-*]|#{ORDERED}|\\.)(?:#{ATTRS})* +[ \\t]*|> )+"

      # What may open a block of its own behind the marker of an item. The openers
      # decide; anything else is known to be the item's text without trying them.
      ITEM_BLOCK = /(?=[\#=>|`:%{.\d-]|\*[ *{]|[A-Za-z]+[.)])/.freeze

      # A cell's alignment symbols: horizontal, then an optional vertical one.
      CELL_ALIGN = '(?:[<>~][\\^~v]?|\\?[\\^~v])'
      # The prefix of a cell behind its `|` or `|=`: a block that opens with
      # alignment, then attribute blocks (C2-B-171, C2-B-182).
      CELL_BRACES = /\A(?:({)(#{CELL_ALIGN})((?: *#{ATTR_PART}(?: +#{ATTR_PART})*)? *})((?:#{ATTRS})*)|((?:#{ATTRS})+))/.freeze
      SPAN_MARK = /\A([ \t]*)([<^])([ \t]*)\z/.freeze

      # A table row needs its closing pipe: `| not a table` is a paragraph. A
      # row attribute and a comment may follow it.
      ROW_END = /(?=(?:\\.|[^\\\n])*\|(?: ?(?:#{ATTRS})+)?(?:[ \t]+%%[^|\n]*)?[ \t]*$)/.freeze
      # A row up to its closing pipe; a pipe in the row attribute divides no cell.
      ROW_CELLS = /\A(?:\\.|[^\\\n])*?\|(?=(?: ?(?:#{ATTRS})+)?(?:[ \t]+%%[^|\n]*)?[ \t]*\z)/.freeze
      # An `=` marks a header cell only before one of these.
      HEADER_CELL = /\A\|=(?=[<>?~{ \t]|\z)/.freeze

      REGION = '%%[ \t]*\#(?:region[ \t]+[A-Za-z_][\w-]*|endregion(?:[ \t]+[A-Za-z_][\w-]*)?)[ \t]*$'

      COMMENT_LINE = /\A(?![ \t]*#{REGION})[ \t]*%%(?!%)/.freeze

      # The block openers that interrupt a paragraph. A list marker and a
      # caption do not. A fence opener does without looking for its closer
      # (carve#4018); a backtick in a backtick info string makes it a code span.
      INTERRUPT = %r/
        `{3,}[^`\n]*$ | :{3,} | %{3,}
        | \*{3,}[ \t]*$
        | \|#{ROW_END}
        | #{REGION}
      /x.freeze

      # What follows a `+` that continues the container above it (C2-B-240 to
      # C2-B-253): comment lines, which are skipped, then an unindented block.
      ATTACHES = /[ \t]*\n(?:(?!#{REGION})[ \t]*%%(?!%)[^\n]*\n)*(?=[^ \t\n])(?!%%(?!%))/.freeze
      # The same behind a list marker, where a comment or an attribute line is
      # no such block.
      ATTACHES_FIRST = /( +)(\+)([ \t]*\n)(?=[^ \t\n])(?!%%(?!%)|(?:#{ATTRS})+[ \t]*$)/.freeze

      # A heading may run on over indented lines, up to such a block.
      LABEL_END = /\n(?=#{MARGIN}(?:#{INTERRUPT}))/.freeze
      # The same in an item, where a list may interrupt it.
      ITEM_LABEL_END = /\n(?=#{MARGIN}(?:#{INTERRUPT}|(?:[-*]|#{ORDERED}|\.)(?:#{ATTRS})* +[ \t]*[^ \t\n]))/.freeze

      # The text of each block: the match that ends it, whose first character is
      # the line end, and the token of its plain characters. A paragraph ends at a
      # blank line or an interrupting block. An indented one sits in a container,
      # so a list marker below it opens a sublist or the next item. The text of an
      # item or a description also ends at the next description, and in an item at
      # a `+` line.
      TEXTS = {
        paragraph: [/\n(?=[ \t]*(?:\n|\z)|#{MARGIN}(?:#{INTERRUPT}))/, Text],
        indented: [/\n(?=[ \t]*(?:\n|\z)|#{MARGIN}(?:#{INTERRUPT}|#{LIST_MARKER}))/, Text],
        itemtext: [/\n(?=[ \t]*(?:\n|\z)|#{MARGIN}(?:#{INTERRUPT}|#{LIST_MARKER})|\+#{ATTACHES})/, Text],
        listitem: [/\n(?=[ \t]*(?:\n|\z)|#{MARGIN}(?:#{INTERRUPT}|#{LIST_MARKER}|:[ \t])|\+#{ATTACHES})/, Text],
        description: [/\n(?=[ \t]*(?:\n|\z)|#{MARGIN}(?:#{INTERRUPT}|#{LIST_MARKER}|:[ \t]))/, Text],
        heading: [:label, Generic::Heading], caption: [:label, Generic::Subheading],
        quoteline: [/\n/, Generic::Emph], defline: [/\n/, Text]
      }.freeze

      # A paragraph that is a lone image or display math: a caption under it
      # is that block's.
      IMAGE_LINE = %r/
        #{MARGIN}(?:!#{LABEL}(?:\(#{LINK_TARGET}\)|#{LABEL})?|\$\$(`+)[^\n]*?\1)(?:#{ATTRS})?[ \t]*$
      /x.freeze

      # One with its caption, whose margin is kept, below comment lines or none.
      CAPTIONED_LINE = /#{IMAGE_LINE}(?=(?:\n(?![ \t]*#{REGION})[ \t]*%%(?!%)[^\n]*)*\n(#{MARGIN})\^[ \t])/.freeze

      # The lines that may end a paragraph below its quote marks when a list, a
      # footnote or a line block is open there (C2-B-015, C2-B-016, C2-B-024).
      LAZY_ITEM = /\A[ \t]*(?:[-*]|(\.)|(#{ORDERED}))(?:#{ATTRS})* +[ \t]*[^ \t\n]/.freeze
      FIRST_MARKER = /\A(?:0*1|[aAiI])[.)]\z/.freeze
      DEFINITION = /\A(?:\[\^?#{LABEL_TEXT}|\*\[[^\]\n]+)\]: /.freeze
      STANZA_END = /\A[ \t]*(?:(?:\#{1,6}|={1,6}) +[^ \t\n]|(?:#{ATTRS})+[ \t]*\z)|#{DEFINITION}/.freeze

      # Snippets (C2-B-236, C2-B-237, C2-I-128). A use is `{{`, spaces, `$`
      # and a name, spaces, `}}`; a tab or any other shape is an include or
      # text. The marker of a definition holds attribute parts but no id.
      SNIPPET_NAME = '[A-Za-z0-9_][A-Za-z0-9_-]*'
      SNIPPET_USE = /(\{\{)( +)(\$#{SNIPPET_NAME})( +)(\}\})/.freeze
      SNIPPET_GLUED = /\{ *(?:#{ATTR_KEYS})(?: +(?:#{ATTR_KEYS}))* *\}/.freeze
      SNIPPET_DEF = %r/^(\{)(\$#{SNIPPET_NAME})((?: +(?:#{ATTR_KEYS}))* *)(\})((?:#{SNIPPET_GLUED})*)(:)( )(?=[ \t]*[^ \t\n])/.freeze
      # An include directive: a path, then options and at most one section
      # (C2-B-201 to C2-B-206).
      INCLUDE_OPTION = /@[A-Za-z_][A-Za-z0-9_-]*+(?::(?:"(?:[^"\\\n]|\\[^\n])*+"|'(?:[^'\\\n]|\\[^\n])*+'|(?!["'])[^@} \t\n]+))?/.freeze
      INCLUDE_PATH = /"(?:[^"\\\n]|\\[^\n])+"|“[^”\n]+”|[^ \t\#@}"“\n]+/.freeze
      INCLUDE = /\{\{ +(?:#{INCLUDE_PATH})(?: *#{INCLUDE_OPTION})*(?: *\#[A-Za-z0-9_][A-Za-z0-9_-]*(?: *#{INCLUDE_OPTION})*)? +\}\}/.freeze
      # One with a `code` option, which takes a caption.
      CODE_INCLUDE = /\{\{ +(?:#{INCLUDE_PATH})(?: *(?:#{INCLUDE_OPTION}|\#[A-Za-z0-9_][A-Za-z0-9_-]*))*? *@code(?::(?:[-\w+\#.\/]+|"(?:[-\w+\#.\/]|\\[+\#.\/_-])+"|'(?:[-\w+\#.\/]|\\[+\#.\/_-])+'))?(?=[ @\#])/.freeze
      # Either one alone on its line, which is a block of its own.
      DIRECTIVE_LINE = /(?:#{SNIPPET_USE}|#{INCLUDE})[ \t]*$/.freeze

      # The braced inline families: delimiter and content token.
      BRACED = {
        '*' => Generic::Strong, '/' => Generic::Emph, '_' => Generic::Emph,
        '~' => Generic::Deleted, '^' => Generic::Emph, ',' => Generic::Emph,
        '=' => Generic::Inserted, '+' => Generic::Inserted, '-' => Generic::Deleted
      }.freeze

      # Where a bare `*` or `/` can open, can close, and stands inside a word
      # (C2-I-047 to C2-I-053). A word character is a letter or a number.
      WORD = '\p{L}\p{N}'
      SPACE = ' \t\n\u00a0'
      MARK_OPENS = /(?<![#{WORD}])[*\/](?![#{SPACE}\p{M}\u200d]|\z)/.freeze
      MARK_CLOSES = /(?<=[^#{SPACE}])[*\/](?![#{WORD}\p{M}\u200d])/.freeze
      MARK_IN_WORD = /(?<=[#{WORD}])[*\/](?=[#{WORD}])/.freeze

      # Characters that can begin an inline construct. A run of anything else is
      # ordinary content and is emitted as ONE token - without this every
      # content character becomes its own token, which is both noisy and
      # unusable to a consumer asking whether a phrase carries a scope.
      INLINE_STARTERS = '\\\\%!`${\\[\\]\\^<>:@\\#*\\/_~=.\\-'

      # `(tm)` and `+-` render as one character each; `++-` and `+--` hold none.
      TITLE = /"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'/.freeze
      # A run of dashes before `+-` is typography of its own.
      TYPOGRAPHY = /\(tm\)|(?<!\+|[^-]-)(?<!\A-)\+-(?![+-])/.freeze
      PLAIN = Regexp.new("(?:(?>[^\n(+#{INLINE_STARTERS}]+)|(?!#{TYPOGRAPHY})[(+])+").freeze
      PLAIN_LINE = /\A#{PLAIN}\z/.freeze

      # What makes the code span before it raw (C2-I-021).
      RAW_MARKER = /(\{)(=[A-Za-z][A-Za-z0-9_-]*)(\})/.freeze

      VERBATIM = /(!|\$\$?)?(`+)/.freeze

      # The document start. Front matter opens only here: Rouge 3 and 4 scan
      # without a fixed anchor, so \A alone would also match mid-document.
      state :root do
        rule %r/\A(﻿?)(---)(?:( ?)([A-Za-z0-9]+))?([ \t]*(?:\n|\z))/ do
          groups Text, Punctuation, Text, Keyword::Type, Text
          goto :block
          push :frontmatter
        end
        rule(//) { goto :block }
      end

      # ------------------------------------------------------------------
      # Block level
      # ------------------------------------------------------------------

      # The openers a blockquote marker can introduce as well as a line start.
      # They are written once and instantiated twice: anchored at a line start
      # for the document, and unanchored for the rest of a line after `>`,
      # where the scanner already sits where the block would begin. Each one
      # enters its state through #open_block, which knows which of the two it
      # is running in.
      def self.block_openers(bol)
        proc do
          # A comment fence. Text after either run is comment.
          rule %r/#{bol}(#{MARGIN})(%{3,})([^\n]*)(?=\n)/ do |m|
            groups Text, Comment::Preproc, Comment
            lex_comment_block(m[2])
          end
          rule %r/#{bol}(#{MARGIN})(%%)([^\n]*)$/ do |m|
            groups Text, Comment::Preproc, Comment
            keep_above_comment if @marked_line != line_start_byte && m[0].match?(COMMENT_LINE)
            leave_marker
          end

          # A lone snippet use takes no attribute line, so the line above it is a
          # paragraph of its own (carve#6896).
          rule %r/#{bol}#{MARGIN}(?:#{ATTRS})+[ \t]*(?=\n#{MARGIN}#{SNIPPET_USE}[ \t]*$)/ do
            token Text
            open_block
          end

          # An include directive or a snippet use alone on its line is a block of
          # one line. An include of code takes a caption.
          rule %r/#{bol}(#{MARGIN})(?=#{DIRECTIVE_LINE})/ do
            token Text
            line = @current_stream.scan(/[^\n]+/)
            lex_inline(line, Text)
            open_block
            allow_caption(attached_line?) if line.match?(/\A#{CODE_INCLUDE}/o)
          end

          # A standalone attribute line attaches to the block below it.
          rule %r/#{bol}(#{MARGIN})((?:#{ATTRS})+)(?=[ \t]*\n(?![ \t]*\n)[ \t]*\S)/ do |m|
            groups Text, Name::Attribute
            above = @table_attrs&.last == line_start_byte - 1 ? @table_attrs[0] : +''
            @table_attrs = [above << m[2], line_end_byte]
            open_block
            @attached = line_end_byte + 1 if @attached == line_start_byte
          end

          # A raw block: the `=FORMAT` info string routes the payload to that
          # output format verbatim. Emitted as one token including the `=`,
          # because the format word without its sigil is not the construct.
          # The payload is never a language, so it is never delegated.
          rule %r/#{bol}(#{MARGIN})(`{3,})([ \t]*)(=[a-zA-Z][\w+.-]*)([^`\n]*)$/ do |m|
            groups Text, Punctuation, Text, Keyword::Type
            lex_info_string(m[5])
            lex_code(m[2], nil)
          end

          # A code fence. The first word of the info string names a language,
          # and a lexer for it highlights the payload - the one place this
          # lexer looks past Carve, because a reader of a `.crv` file expects
          # an embedded PHP sample to look like PHP. A backtick in the info
          # string makes the run a code span.
          rule %r/#{bol}(#{MARGIN})(`{3,})([ \t]*)([a-zA-Z][\w+#.-]*)?([^`\n]*)$/ do |m|
            groups Text, Punctuation, Text, Name::Builtin
            lex_info_string(m[5])
            attached = attached_line?
            allow_caption(attached) if lex_code(m[2], m[4])
          end

          # The leaf extension line `::name[label]{attrs}`, a block of one
          # line (C2-B-238).
          rule %r/#{bol}(#{MARGIN})(::)(#{EXT_NAME})(\[)#{LEAF_REST}/ do |m|
            groups Text, Punctuation, Name::Function, Punctuation
            lex_inline(m[5], Name::Function)
            token Punctuation, m[6]
            lex_info_string(m[7], /#{ATTRS}|#{EMPTY_ATTRS}/o)
            open_block
          end

          # Container divs. A reserved kind word (note, tip, figure, ...)
          # names a known container; `:::` followed by `|` is the layout form.
          rule %r/#{bol}(#{MARGIN})(:{3,})([ \t]*)([|>\\])([^\n]*)/ do |m|
            width = m[2].length
            groups Text, Punctuation, Text, Operator
            lex_info_string(m[5])
            kind = m[4]
            open_block
            open_div(width, kind)
            next unless kind == '|'

            @stanza_start = @current_stream.pos
            lex_stanzas if quote_depth_on_line.zero?
          end
          rule %r/#{bol}(#{MARGIN})(:{3,})([ \t]*)([a-zA-Z][\w-]*)?([^\n]*)/ do |m|
            groups Text, Punctuation, Text, Keyword::Namespace
            bare = m[4].nil? && m[5].strip.empty?
            width = m[2].length
            kind = m[4]
            lex_info_string(m[5])
            open_block
            bare && @divs.any? && width >= @divs.last.width ? close_div : open_div(width, kind)
          end

          # Headings. Carve has no setext form, so a `#` run is the only
          # spelling and a trailing `{...}` is NOT an attribute block here.
          rule %r/#{bol}(#{MARGIN})((?:\#{1,6}|={1,6}))( )(?=[^ \t\n])/ do |m|
            @label_indent = opener_column(m[1])
            groups Text, Punctuation, Text
            open_block :heading
          end

          # Thematic breaks, before the list rules so `---` is not a bullet.
          rule %r/#{bol}#{MARGIN}\*{3,}[ \t]*$/ do
            token Punctuation
            open_block
          end

          # A definition-list term (`::`) and its definition (`:`). A term goes
          # on over indented lines as a heading does (C2-B-069), and a
          # definition's text is an item's.
          rule %r/#{bol}(#{MARGIN})(::)( +)(?=[ \t]*[^ \t\n])/ do |m|
            @label_indent = opener_column(m[1])
            groups Text, Punctuation, Text
            remember_host(:term)
            open_block :heading
            @term_pos = @current_stream.pos
          end
          # A blockquote marker must be followed by a space or end the line;
          # `>foo` and `>> x` are paragraphs, and `> > x` nests. What follows
          # a marker may open a block of its own, so the openers are tried
          # again there.
          rule %r/#{bol}(#{MARGIN})(>)(?= |$)/ do |m|
            at = opener_column(m[1])
            groups Text, Punctuation
            record_quote_depth(quote_depth_on_line + 1, at)
            remember_host(:quote)
            if stanza_line?
              leave_marker
              lex_quoted_stanza(quote_depth_on_line)
            elsif state?(:itemstart)
              goto :quotestart
            elsif !state?(:quotestart)
              push :quotestart
            end
          end

          # Task items before plain bullets, so the state marker is its own
          # token: `[>]` is deferred and `[-]` is dropped. A `+` is not a bullet
          # in Carve; it continues a container.
          rule %r/#{bol}(#{MARGIN})((?:[-*]|#{ORDERED})(?:#{ATTRS})*)( +)(#{TASK_BOX})(?= +[ \t]*[^ \t\n])/ do |m|
            groups Text, Punctuation, Text, Name::Constant
            open_item(m[1])
          end

          # Bullets. A run of markers on one line opens nested lists at once
          # (`- - A`), and attributes may be glued straight onto the marker. The
          # marker of a task item is left to the rule above.
          rule %r/#{bol}(#{MARGIN})((?:[-*] +)*?[-*](?= +[-*](?:#{ATTRS})* +\[[^\]\n]\] +[ \t]*[^ \t\n])|(?:[-*] +)*[-*](?:#{ATTRS})*)(?= +[ \t]*[^ \t\n])/ do |m|
            groups Text, Punctuation
            open_item(m[1], run: m[2][/\A[-* ]+/])
          end

          # Ordered markers: numeric, alphabetic, roman, and the bare `.` that
          # continues the enclosing sequence.
          rule %r/#{bol}(#{MARGIN})(#{ORDERED}(?:#{ATTRS})*)(?= +[ \t]*[^ \t\n])/ do |m|
            groups Text, Num::Integer
            open_item(m[1])
          end
          rule %r/#{bol}(#{MARGIN})(\.(?:#{ATTRS})*)(?= +[ \t]*[^ \t\n])/ do |m|
            groups Text, Num::Integer
            open_item(m[1])
          end

          # Tables. A row needs its closing pipe, and a `+` row continues the row
          # directly above it (C2-B-175).
          rule %r/#{bol}(#{MARGIN})(?=\|#{ROW_END})/ do |m|
            groups Text
            @span_table = nil unless continues_row?(m[1]) && @marked_line != line_start_byte
            @attached = line_start_byte if @row_attached && @row_end == line_start_byte - 1
            @row_attached = attached_line?
            lex_row
            open_block
            allow_caption(@row_attached)
          end
          rule %r/#{bol}(?=(#{MARGIN})\+(?:\\.|[^\\\n])*\|[ \t]*$)/ do |m|
            if continues_row?(m[1])
              @current_stream.pos += m[1].bytesize
              token Text, m[1]
              lex_row
              open_block
              allow_caption(@row_attached)
            else
              start_paragraph
            end
          end
        end
      end

      # The openers that a list marker cannot introduce: a caption and the
      # description of a term.
      def self.unmarked_openers(bol)
        proc do
          # A caption line attaches to the block directly above it (C2-B-147).
          # Anywhere else it is text.
          rule %r/#{bol}(?=(#{MARGIN})(\^)( +)[ \t]*[^ \t\n])/ do |m|
            next start_paragraph unless captionable?(@label_indent = opener_column(m[1]))

            @attached = line_start_byte
            @current_stream.pos += m.captures.sum(&:bytesize)
            [Text, Punctuation, Text].zip(m.captures) { |tok, text| token tok, text }
            open_block :caption
          end

          # Without a term above, `: b` is paragraph text (a lazy line too).
          rule %r/#{bol}(#{MARGIN})(:)(?= +[ \t]*[^ \t\n])/ do |m|
            # the scan from the last definition is short; the term scan runs once
            if (definition_before? || definition_term_before?) && !separator_below_term?
              groups Text, Punctuation
              below = @current_stream.pos
              term = [@term_stream, @term_pos, @term_quote_depth]
              open_item(m[1], :description, kind: :description)
              # the next `: d` may still belong to the same term
              @term_stream, @term_pos, @term_quote_depth = term
              @def_stream = @current_stream
              @def_pos = below
              @def_quote_depth = @term_quote_depth
            else
              reread_paragraph
            end
          end
        end
      end

      state(:blockopeners, &block_openers('^'))
      state(:quoteopeners, &block_openers(''))
      state(:definitions, &unmarked_openers('^'))
      state(:quotedefinitions, &unmarked_openers(''))

      state :block do
        rule %r/^(#{MARGIN})(%%[ \t]*\#(?:region[ \t]+[A-Za-z_][\w-]*|endregion(?:[ \t]+[A-Za-z_][\w-]*)?))([ \t]*)$/ do
          groups Text, Comment::Special, Text
        end
        # A `+` that continues the item or blockquote above it, as an operator.
        rule %r/^(?=\+#{ATTACHES})/ do
          if @stanza_start == line_start_byte - 1 && stanza_takes_plus?
            token Operator, @current_stream.scan(/\+/)
            @divs.last.floor = @items.length
            next lex_stanzas
          end
          next start_paragraph unless attaches?

          length = @current_stream.match?(/\+#{ATTACHES}/)
          @attached = @current_stream.pos + length
          token Operator, @current_stream.scan(/\+/)
        end

        mixin :blockopeners
        mixin :definitions

        # Definition markers: footnote, link reference, abbreviation. The
        # separator after the colon must START WITH A LITERAL SPACE - a
        # tab-first separator makes the line an ordinary paragraph. Each
        # definition ends with its line. In a blockquote it is text.
        rule %r/^(#{MARGIN})(\[\^)(#{LABEL_TEXT})(\]:)( )/ do |m|
          next reread_paragraph if attached_in_quote?

          groups Text, Punctuation, Name::Label, Punctuation, Text
          open_item(m[1], :defline, :defline, kind: :footnote)
        end
        rule %r/^(#{MARGIN})(\*\[)([^\]\n]+)(\]:)( )/ do
          next reread_paragraph if attached_in_quote?

          groups Text, Punctuation, Name::Entity, Punctuation, Text
          open_block :defline
        end
        rule %r/^(#{MARGIN})(\[)(#{LABEL_TEXT})(\]:)( )/ do
          next reread_paragraph if attached_in_quote?

          groups Text, Punctuation, Name::Label, Punctuation, Text
          open_block :linkdest
        end

        # A typed metadata block after line 1 (C2-B-164, C2-B-232): a column-0
        # opener below a blank line or an attribute line. The line above is
        # read in #typed_opener?, since a rule cannot look behind.
        rule %r/^(?=#{TYPED_OPENER})/ do
          typed_opener? ? push(:typedopener) : start_paragraph
        end

        # A snippet definition is a one-line block at column 0. Inside a `:::`
        # div it is text, which a per-line rule cannot see.
        rule SNIPPET_DEF do |m|
          token Punctuation, m[1]
          token Name::Variable, m[2]
          token Name::Attribute, m[3] unless m[3].empty?
          token Punctuation, m[4]
          token Name::Attribute, m[5] unless m[5].empty?
          token Punctuation, m[6]
          token Text, m[7]
          open_block :defline
        end

        # An attribute block with no block below it is text.
        rule %r/^#{MARGIN}(?:#{ATTRS})+(?=[ \t]*(?:\n[ \t]*\n|\z))/ do |m|
          token Text, m[0]
          enter_block
        end

        # Any other line with content starts a paragraph.
        rule(%r/^(?=#{MARGIN}\S)/) { start_paragraph }

        rule %r/\n/, Text
        rule(%r/[^\n]+/) { |m| lex_inline(m[0], Text) }
      end

      # Right after a blockquote marker: a block opener, or quoted text.
      state :quotestart do
        rule %r/[ \t]*$/, Text, :pop!
        mixin :quoteopeners
        mixin :quotedefinitions
        rule(//) { open_block :quoteline }
      end

      # Right after the marker of an item: a block opener, or the item's text.
      state :itemstart do
        mixin :quoteopeners
        rule(//) { open_block @item_text }
      end

      state :frontmatter do
        rule %r/^(---)([ \t]*)$/ do
          groups Punctuation, Text
          pop!
        end
        rule %r/\n/, Comment::Special
        rule %r/[^\n]+\n?/, Comment::Special
      end

      state :continued do
        rule(//) do
          pop!
          if @open_fence
            read_fence(**@open_fence)
            next if @open_fence || @divs.last&.kind != '|' || quote_depth_on_line.positive? || @divs.last.depth.positive?

            next lex_stanzas(@stanza_open, at_line_start: @current_stream.pos == line_start_byte)
          end

          name = @open_text
          @open_text = nil
          begun = @line_so_far == :content || @line_so_far.match?(/[^ \t]/)
          if %i[lazy quoted_stanza].include?(name)
            # A margin alone does not tell yet whether its line is blank.
            if begun || !(margin = @current_stream.scan(/[ \t]+\z/))
              next name == :lazy ? lex_lazy(begun) : lex_quoted_stanza(@quote_end[1], begun: begun)
            end

            @open_text = name
            next token Text, margin
          end
          if name == :stanza
            @stanza_open = true if begun && lex_stanza_line
            next lex_stanzas(@stanza_open, at_line_start: !begun)
          end

          text = "\n" + @current_stream.string
          ended = text.match?(/\A#{text_end(name)}/) || (label_end(name) && text.match?(/\A#{label_end(name)}/))
          lex_text(name) if begun || !ended
        end
      end

      state :typedopener do
        rule TYPED_OPENER do
          groups Punctuation, Text, Keyword::Type, Text
          goto :frontmatter
        end
      end

      state :linkdest do
        rule(/<[^>\n]*>(?!\S)|[^\s\n]+/) do
          token Name::Tag
          goto :linktail
        end
        mixin :linkend
      end

      # The title and the attributes may stand on indented lines of their own, each
      # one once and in this order (C2-B-083).
      state :linktail do
        rule %r/(\n[ \t]+)?(#{TITLE})(?=(?: #{ATTRS})?[ \t]*$)/ do
          groups Text, Str::Double
          goto :linkattributes
        end
        mixin :linkattributes
      end

      state :linkattributes do
        rule %r/(\n[ \t]+)?(#{ATTRS})(?=[ \t]*$)/ do
          groups Text, Name::Attribute
          goto :linkend
        end
        mixin :linkend
      end

      state :linkend do
        rule %r/$/, Text, :pop!
        rule %r/[^\s\n]+/, Name::Tag
        # Any Unicode whitespace, not only space and tab: a destination can be
        # preceded by U+202F and friends, and a class of two characters leaves
        # the state with nothing to match.
        rule %r/[^\S\n]+/, Text
      end

      # ------------------------------------------------------------------
      # Inline level
      # ------------------------------------------------------------------
      # The text of one block, table cell or label, which #lex_inline cuts out of
      # the document. No rule here can reach past its end, and a lookbehind sees
      # every character of it.
      state :content do
        rule(PLAIN) { plain }
        mixin :inlinecontent
        rule %r/\n/, Text
        rule(/./) { plain }
      end

      state :inlinecontent do
        # An escape wins over every delimiter that follows it. A backslash at
        # END OF LINE escapes nothing - it is a hard break, and needs its own
        # rule because the general form requires a following character.
        rule %r/\\(?=\n|$)/, Str::Escape
        rule %r/\\[!-\/:-@\[-`{-~]/, Str::Escape

        # A trailing comment runs to end of line, from the start of the content or
        # from behind whitespace (C2-I-023).
        rule %r/(?<![^#{SPACE}])%%/ do
          next plain if @in_stanza

          token Comment::Preproc
          token Comment, @current_stream.scan(/[^\n]*/)
        end

        # Verbatim families first: nothing inside them is markup. Literal text and
        # math are a prefix on a code span. A run of backticks closes only at a run
        # of its own length, which may stand on a later line.
        rule(VERBATIM) { |m| verbatim(m) }

        # An attribute block attached to the construct before it. It comes before
        # an editorial comment, which `{#id}` could open too (C2-I-043).
        rule(ATTRS) { |m| @content.tokens << [:attributes, m[0], closes_bracket?(@current_stream.pos - m[0].bytesize - 1)] }

        # A snippet use, before the include directive, which would read its
        # name as a path. Attribute blocks glued to it are text (C2-I-128).
        rule %r/#{SNIPPET_USE}((?:#{ATTRS})*)/ do |m|
          groups Punctuation, Text, Name::Variable, Text, Punctuation
          plain m[6] unless m[6].empty?
        end

        # The reserved include directive `{{ path #section @key:value }}`
        # (PART 9 section 19, grammar.ebnf `include_directive`). The core
        # leaves it literal; a processor expands it only when a host supplies a
        # resolver.
        #
        # One directive rule, because its own selector is spelled with constructs this
        # lexer already knows: `#section` is the tag rule below and an option
        # slot is the mention rule, so without this `#intro` came out coloured
        # as a hashtag inside a path. After the verbatim family, so a directive
        # in a code span stays literal; before every other brace rule, none of
        # which can spell `{{`.
        # An unterminated `{{` never opens the state and stays the ordinary
        # text the processor treats it as.
        rule %r/(\{\{)([ \t]+)((?:"(?:\\.|[^"\\])*"|[^#@}\s"][^#@}\s]*))/ do |m|
          if include_closes?
            groups Punctuation, Text, Name::Namespace
            push :includeparts
          else
            plain
          end
        end

        # The braced families, flat up to their closer. Braces make a delimiter
        # apply where the bare form would not - `my{_path_}name` is underline
        # inside a word. Sup and sub are braced-only in Carve: a bare `^x^` or
        # `,x,` is literal text. An opener without its closer is text.
        rule(%r/\{\#(?!\#\})/) { braced(Comment, '#}', text_size: 1) }
        rule(%r/\{%/) { braced(Comment, '%}', Comment::Preproc, least: 0) }
        BRACED.each do |char, tok|
          delimiter = Regexp.escape(char)
          rule(%r/\{#{delimiter}(?!#{delimiter}\})/) { braced(tok, "#{char}}") }
        end

        # An inline footnote carries content; a reference carries a label.
        # Both bracketed bodies need their own closing `]` in the content; an
        # opener without one is text, as it is in the engine.
        rule %r/\^\[/ do
          next plain unless body_closes?

          token Punctuation
          open_body Generic::Emph
        end
        rule %r/(\[\^)(#{LABEL_TEXT})(\])/ do
          groups Punctuation, Name::Label, Punctuation
        end

        # A citation before a link: both open with `[`, and `[@key]` or
        # `[+@key]` would otherwise be read as a link label.
        rule %r/(\[)(\+?@[^\[\]\n]+)(\])/ do
          groups Punctuation, Name::Variable, Punctuation
        end

        # Image, then link, then a bare span. All three share the `[...]` shape
        # and differ only in the prefix and what follows.
        rule %r/(!#{LABEL})(\()(#{LINK_TARGET})(\))/ do
          groups Str::Other, Punctuation, Name::Tag, Punctuation
        end
        rule %r/(!#{LABEL})(#{LABEL})/ do
          groups Str::Other, Name::Label
        end
        rule %r/(#{LABEL})(\()(#{LINK_TARGET})(\))/ do
          groups Name::Entity, Punctuation, Name::Tag, Punctuation
        end
        rule %r/(#{LABEL})(#{LABEL})/ do
          groups Name::Entity, Name::Label
        end
        rule %r/#{LABEL}(?=#{ATTRS})/, Name::Entity
        rule %r/(#{LABEL})(#{EMPTY_ATTRS})/ do
          groups Name::Entity, Name::Attribute
        end

        # A cross-reference to a heading id.
        rule %r/(<\/)(\#[\w-]+)(>)/ do
          groups Punctuation, Name::Namespace, Punctuation
        end
        # An autolink.
        rule %r/(<)([a-zA-Z][\w+.-]*:[^<>\s]+|[^<>\s@]+@[^<>\s]+)(>)/ do
          groups Punctuation, Name::Tag, Punctuation
        end

        # The `:name[...]` extension form.
        # A colon directly behind another one starts none, unless that one is
        # escaped (C2-I-129).
        rule %r/(?:(?<!:)|(?<=\\:))(:)(#{EXT_NAME})(\[)/ do
          next plain unless body_closes?

          groups Punctuation, Name::Function, Punctuation
          open_body Name::Function
        end
        rule %r/\]/ do
          next plain unless @content.closes.delete(@current_stream.pos - 1)

          @content.tokens << [:body_end]
          token Punctuation
          empty = @content.limits.pop.last && @current_stream.scan(EMPTY_ATTRS)
          token Name::Attribute, empty if empty
        end

        # A code callout marker, and a symbol shortcode - whose name may start
        # with a sign, as in `:+1:`.
        rule %r/<\d+>/, Name::Constant
        rule %r/(?<![\w:]):[\w+-]+:(?![\w:])/, Name::Constant

        # Bare emphasis delimiters. #pair_marks decides from the whole content
        # which ones open and close; a doubled one is text (C2-I-049).
        rule(%r/\*+|\/+/) { |m| m[0].length > 1 ? plain : mark(m[0]) }

        # A mention and a tag, each one token: the sigil is part of the name
        # rather than punctuation beside it.
        rule %r/(?<![\w\/])@(?=[\w.-]*?[A-Za-z])[\w][\w.-]*/, Name::Variable::Magic
        rule %r/(?<![\w&])\#(?=[\w-]*?[A-Za-z])[\w][\w-]*/, Name::Variable::Instance

        # Consume the whole run before classifying it. Rouge's lookbehind
        # cannot see characters already consumed by a preceding rule.
        rule %r/[<>=!-]{2,}/ do |m|
          run = m[0]
          if %w[--> <-- <--> ---> <--- <---> ==> <== <==> ===> <=== <===> != <= >=].include?(run)
            token Operator
          elsif %w[-- ---].include?(run)
            token Punctuation
          elsif run == '->='
            plain '-'
            token Operator, '>='
          elsif run.match?(/\A-+(?:!=|<=|>=)\z/)
            plain run[0...-2]
            token Operator, run[-2..]
          elsif run.match?(/\A(?:!=|<=|>=)-+\z/)
            token Operator, run[0, 2]
            plain run[2..]
          else
            plain
          end
        end
        rule %r/\.\.\./, Punctuation
        rule(TYPOGRAPHY) { |m| m[0] == '+-' && behind_escaped_dash? ? plain : token(Name::Constant) }
      end

      # The tail of an include directive: its selector, option slots, and
      # anything else written there. Scoped BY PART - the opener rule is what
      # keeps the tag and mention rules out, so painting one token buys nothing,
      # and a reader wants the path to look like a path.
      #
      # A part that is neither a section nor an option stays plain text rather
      # than being refused, matching the processor, which leaves a malformed
      # directive alone. A newline pops: the directive requires its closer on
      # the same line, so anything else is not one.
      state :includeparts do
        rule %r/[ \t\r]+/, Text
        rule %r/\}\}/, Punctuation, :pop!
        rule %r/#[A-Za-z0-9_][\w-]*/, Name::Label
        rule %r/(@[A-Za-z_][\w-]*)(:)([^\s}]+)/ do
          groups Name::Attribute, Punctuation, Literal
        end
        rule %r/[^\s}]+/, Text
        rule %r/\}/, Text
        rule %r/\n/, Text, :pop!
      end

      # The rules know one line end. The original ones go back into the tokens,
      # which hold the line ends in order. A host may hand over a document in
      # pieces, so text or a fence that ran up to the end of the last one may go on here.
      def stream_tokens(str)
        @quote_line_start = @quote_above = @marked_line = nil
        # What the last piece ended with holds for the first line of this one.
        length = @piece_length || 0
        # An unfinished margin belongs to the line that goes on here.
        length -= [@unfinished.length, length].min if @unfinished.is_a?(String) && @unfinished.match?(/\A[ \t]+\z/)
        @text_above_piece = @text_above
        @row_end, @attached, @captionable, @lazy, @stanza_start = [@row_end, @attached, @captionable, @lazy, @stanza_start].map { |at| at && at - length }
        @table_attrs = nil
        @quote_end = [@quote_end.first - length, *@quote_end.drop(1)] if @quote_end
        # A quoted line that was cut ends where the rest of it does.
        @quote_end[0] = str[/\A[^\r\n]*/].bytesize if @quote_end&.first&.zero?
        # The line that the last pieces left unfinished, or :content once it can
        # no longer end a fence.
        @line_so_far = @unfinished || ''
        cut = str.rindex("\n")
        @unfinished = cut ? '' : @line_so_far
        @unfinished += str[((cut || -1) + 1)..-1] unless @unfinished == :content
        @unfinished = :content unless @unfinished == :content || @unfinished.match?(/\A(?=.{0,999}\z)[ \t>]*[`%:]*[ \t]*\z/)
        push :continued if (@open_text || @open_fence) && state?(:block)
        keep_line_state(str)
        return super unless str.include?("\r\n")

        ends = str.scan(/\r?\n/).each
        super(str.gsub("\r\n", "\n")) { |tok, val| yield tok, val.gsub("\n") { ends.next } }
      end

      private

      # A host may reuse its buffer, so nothing is read from the last piece later.
      def keep_line_state(str)
        return @piece_length = 0 if str.empty?

        @piece_length = str.bytesize - str.scan("\r\n").length
        finish = str.end_with?("\n") ? str.length - 1 : str.length
        start = finish.zero? ? nil : str.rindex("\n", finish - 1)
        text = str[((start || -1) + 1)...finish].match?(/[^ \t>\r]/)
        @text_above = text || (!start && @line_open && @text_above)
        @line_open = finish == str.length
      end

      # A piece of inline content: its tokens so far, and per kind of closer the
      # byte positions in it, each found once so that a run of unclosed openers
      # stays linear. A plain character's token is only known when the emphasis
      # around it is, so it is kept as :plain and a bare delimiter as :mark. The last
      # limit is where the innermost open body ends, and whether that is an extension's.
      Content = Struct.new(:tokens, :closers, :runs, :pairs, :closes, :limits, :comments, :brackets)

      # Lex the text of the block +name+, from here to where that text ends.
      def lex_text(name)
        @open_text = nil
        base = TEXTS.fetch(name).last
        return lex_quoted(name, base) if name != :defline && quote_depth_on_line.positive?

        if base == Text && (image = @current_stream.check(CAPTIONED_LINE)) && owns_caption?(@current_stream[2])
          attached = attached_line?
          @current_stream.pos += image.bytesize
          allow_caption(attached)
          return lex_inline(image, base)
        end
        length = @current_stream.exist?(text_end(name))
        text = length ? @current_stream.peek(length - 1) : @current_stream.rest
        inner_end = label_end(name) || term_end
        if inner_end && (cut = text.index(inner_end))
          text = text[0...cut]
        end
        @current_stream.pos += text.bytesize
        lex_inline(text, base)
        @open_text = name if @current_stream.match?(/\n?\z/) && name != :defline
      end

      # Lex the lines of the line block that is open outside of a quote, from the end
      # of a line or from its start, up to its closer or a line that neither its item
      # nor its open +stanza+ takes. Such a line is text whatever it looks like (C2-B-123).
      def lex_stanzas(stanza = false, at_line_start: false)
        div = @divs.last
        # What a `+` attached is not indented.
        indent = stanza_item(div)&.indent || -1
        @lazy_owners = {}
        while (line_end = @current_stream.scan(/(?:[ \t]*\n)+/)) || at_line_start
          token Text, line_end if line_end
          stanza &&= line_end.to_s.count("\n") <= (at_line_start ? 0 : 1)
          at_line_start = false
          line = @current_stream.check(/[^\n]+/) or break
          owned = column(line[/\A[ \t]*/]) > indent
          if owned && closes_div?(line, div.width)
            scan_groups [Text, Punctuation, Text], /([ \t]*)(:+)([ \t]*)/
            return close_div
          end
          return unless owned || (stanza && lazy_in_stanza?('', line, 0))

          if owned && line.match?(/\A[ \t]*%{3}/)
            scan_groups [Text, Comment::Preproc, Comment], /([ \t]*)(%+)([^\n]*)/
            lex_comment_block(line[/%+/])
            @stanza_open = stanza
            return if @open_fence

            at_line_start = @current_stream.pos == line_start_byte
          else
            stanza = true if lex_stanza_line(hides_comment: !owned)
          end
        end
        @stanza_open = stanza
        @open_text = :stanza if @current_stream.eos?
      end

      def scan_groups(tokens, pattern)
        @current_stream.scan(pattern)
        tokens.zip(@current_stream.captures) { |tok, text| token tok, text }
      end

      # Whether +line+ holds nothing but a colon run that closes a div of +width+.
      def closes_div?(line, width)
        (run = line[/\A[ \t]*(:+)[ \t]*\z/, 1]) && run.length >= width
      end

      # The item that must own the lines of +div+, unless a `+` attached them.
      def stanza_item(div)
        @items[div.items - 1] if div.floor < div.items
      end

      # A `+` needs a list item or a blockquote as its host (C2-B-242).
      def stanza_takes_plus?
        div = @divs.last
        item = stanza_item(div)
        item && item.depth == div.depth ? item.kind == :item : div.depth.positive?
      end

      # Whether an open stanza takes a line that its container does not own (C2-B-024).
      # The line is given as its quote marks and the rest.
      def lazy_in_stanza?(mark, line, depth)
        return false if line.match?(/\A[ \t]*(?:>(?= |\z)|\z)/)

        line.start_with?('+') || !lazy_ends?(mark, line, depth)
      end

      # Whether what follows the quote mark just read is a line of a line block.
      def stanza_line?
        depth = quote_depth_on_line
        div = @divs.last
        return false unless div&.kind == '|' && div.depth == depth

        rest = @current_stream.check(/[^\n]*/)
        return false if rest.match?(/\A[ \t]*(?:%{3,}|\z)/) || closes_div?(rest, div.width)

        item = stanza_item(div)
        mark = @current_stream.string.byteslice(line_start_byte...@current_stream.pos)
        return true if item.nil? || item.depth < depth || quoted_column(mark, rest) > item.indent

        @lazy_owners = {}
        @lazy == line_start_byte - 1 && lazy_in_stanza?(mark, rest, depth)
      end

      # Lex the rest of a line of a line block in +depth+ blockquotes, if it has +begun+,
      # and the lines below it that lack some of its marks.
      def lex_quoted_stanza(depth, begun: true)
        base = TEXTS.fetch(:quoteline).last
        lex_stanza_line(base) if begun
        @lazy_owners = {}
        while !@current_stream.match?(/\n?\z/) && @current_stream.check(/#{'\n' if begun}((?:[ \t]*>(?= |$))*)([^\n]*)/)
          mark = @current_stream[1]
          line = @current_stream[2]
          break if mark.count('>') >= depth || !lazy_in_stanza?(mark, line, depth)

          token Text, @current_stream.scan(/\n/) if begun
          begun = true
          mark.scan(/[ \t]+|>/) { |part| token part == '>' ? Punctuation : Text, @current_stream.scan(/#{part}/) }
          lex_stanza_line(mark.empty? ? Text : base, hides_comment: true)
          @quote_line_start = line_start_byte
          @quote_end = [@current_stream.pos, depth]
        end
        return unless begun

        @lazy = @current_stream.pos
        @open_text = :quoted_stanza if @current_stream.match?(/\n?\z/)
      end

      # Close the line blocks of the blockquotes that a block on this line has left.
      def leave_quoted_stanzas
        @divs.pop while @divs.last&.kind == '|' && @divs.last.depth > quote_depth_on_line
      end

      # Lex the rest of a line that stands alone, in which nothing is a comment
      # (C2-B-135) unless the line block does not own it, and tell whether it had text.
      def lex_stanza_line(base = Text, hides_comment: false)
        line = @current_stream.scan(/[^\n]*/)
        @in_stanza = !hides_comment || !line.match?(COMMENT_LINE)
        lex_inline(line, base) unless line.empty?
        @in_stanza && !line.empty?
      ensure
        @in_stanza = false
      end

      # Lex text that goes on with a quoted paragraph from above which it was cut:
      # by the end of a piece of the document, or by a line that ends none after all.
      # A line that has not +begun+ yet may still end the paragraph.
      def lex_lazy(begun = true)
        lex_quoted(:quoteline, TEXTS.fetch(:quoteline).last, @quote_end ? @quote_end[1] : 1, goes_on: begun ? :line : :below)
      end

      # Note where the +text+ of a paragraph in a blockquote ended, which +goes_on+
      # below unless a line has ended it, and may be +begun+ in an earlier piece.
      def end_quoted(text, goes_on, begun)
        @lazy = @current_stream.pos if text.match?(/\S/)
        # An attribute line that starts the text waits for the block below it.
        @open_text = :lazy if goes_on && @current_stream.match?(/\n?\z/) && (begun || !text.lstrip.match?(ATTRS_ONLY))
      end

      # Lex the text of a block in a blockquote with the lines below it that carry
      # the same marks, and for a paragraph also those that lack some (C2-B-024).
      # The marks are no part of the text. One that +goes_on+ from above starts within
      # such a :line, or :below the last line of the piece before.
      def lex_quoted(name, base, depth = quote_depth_on_line, goes_on: nil)
        ends = quoted_ends(name, depth)
        below = goes_on == :below
        # A blank line, which the pattern below would take for the line end above it.
        return if below && @current_stream.match?(/\n/)

        text = below ? +'' : @current_stream.scan(/[^\n]*/)
        # The rest of a block of one line.
        return lex_inline(text, base) unless goes_on || text.match?(/[^ \t]/)

        paragraph = label_end(name).nil?
        @lazy_owners = {}
        image = goes_on ? below && @captionable == line_start_byte - 1 : text.match?(/\A#{IMAGE_LINE}/o)
        marks = []
        lazy = goes_on == :line ? { 0 => true } : {}
        ended = false
        marked = @patterns[[:quoted, depth]] ||= /\n?((?:[ \t]*>(?= |$)){0,#{depth}})([^\n]*)/
        while !@current_stream.match?(/\n?\z/) && @current_stream.check(marked)
          mark = @current_stream[1]
          line = @current_stream[2]
          size = @current_stream.matched_size
          # Marks that the item around the quote does not own are text of the line.
          if (own = own_marks(mark)) < mark.length
            mark, line = mark[0...own], mark[own..-1] + line
          end
          missing = depth - mark.count('>')
          break if (ended = missing.zero? ? ends.any? { |test| test.call(mark, line) } : !paragraph || lazy_ends?(mark, line, depth))
          break if image && missing.zero? && line.match?(/\A[ \t]*\^[ \t]/) && quoted_column(mark, line) > caption_floor(depth: depth)

          image &&= line.match?(COMMENT_LINE)
          @current_stream.pos += size
          marks << mark.scan(/[ \t]+|>/).map { |part| [part == '>' ? Punctuation : Text, part] }
          first = below && marks.one?
          lazy[below ? marks.length - 1 : marks.length] = true if mark.empty?
          text << "\n" unless first
          text << line
        end
        return if below && marks.empty?

        if goes_on || marks.any?
          @quote_line_start = line_start_byte
          @quote_end = [@current_stream.pos, depth]
        end
        weave(marks, below) { lex_inline(text, base, lazy) }
        return unless paragraph

        end_quoted(text, !ended, goes_on)
        allow_caption(false) if image
      end

      # The length of the marks at the start of +mark+ that the items around their
      # quotes own. The others are text of the line.
      def own_marks(mark)
        return mark.length if @items.empty?

        columns = line_columns(mark)
        length = 0
        columns[0...-1].each_with_index do |at, count|
          return length unless takes_quote_caption?(at, count)

          length = mark.index('>', length) + 1
        end
        mark.length
      end

      # Whether a line that lacks some marks of its paragraph's +depth+ blockquotes
      # ends the paragraph. It is given as the +mark+ it has and the rest.
      def lazy_ends?(mark, line, depth)
        return true if "\n#{line}".match?(TEXTS.fetch(:paragraph).first)
        return @current_stream.match?(/\n?\+#{ATTACHES}/o) if mark.empty? && line.start_with?('+')
        return true if (div = @divs.last) && div.kind == '|' && div.depth == depth && line.match?(STANZA_END)

        count = mark.count('>')
        case line
        when /\A[ \t]*\^ +[ \t]*[^ \t\n]/ then takes_quote_caption?(quoted_column(mark, line), count)
        when /\A[ \t]*::? +[ \t]*[^ \t\n]/ then lazy_owners(quoted_column(mark, line), count).description
        when LAZY_ITEM
          first = $1 || $2.nil? || $2.match?(FIRST_MARKER)
          at = quoted_column(mark, line)
          owners = lazy_owners(at, count)
          # Right of the innermost marker it opens a nested list only as a first item.
          owners.indent && (at > owners.indent ? first : owners.item && (first || owners.ordered || !@quote_attached))
        when DEFINITION then count.zero? && @items.first&.kind == :footnote
        end
      end

      # What a line at column +at+ behind +count+ marks may end: a +description+ at
      # that column, a list +item+, one of an +ordered+ list, and the column of the innermost marker.
      Owners = Struct.new(:description, :item, :ordered, :indent)

      def lazy_owners(at, count)
        # Kept for one paragraph, over which no item opens or closes.
        @lazy_owners[[at, count]] ||= begin
          items = open_items(at, count)
          Owners.new(items.any? { |item| item.kind == :description && item.indent == at },
                     items.any? { |item| item.kind == :item },
                     items.any? { |item| item.kind == :item && !item.bullet }, items.last&.indent)
        end
      end

      # The items in +count+ blockquotes that a line at column +at+ may belong to
      # or end: in a div that owns the line, those opened in it.
      def open_items(at, count)
        items = @items.first(items_around(count))
        owned = [floor, (items.rindex { |item| item.indent < at } || -1) + 1].max
        inside = (@divs.bsearch_index { |div| div.items > owned } || @divs.length) - 1
        div = @divs[inside] unless inside.negative?
        div = div.outer while div && div.depth > count
        items.drop([div ? div.items : 0, count.zero? ? 0 : items_around(count - 1)].max)
      end

      # The number of open items that stand in at most +count+ blockquotes.
      def items_around(count)
        @items.bsearch_index { |item| item.depth > count } || @items.length
      end

      # The tests for a line that ends quoted text, as the block that it belongs to
      # ends outside of a quote. A line is given as its quote marks and the rest.
      def quoted_ends(name, depth)
        interrupts = lambda { |pattern| ->(_, line) { "\n#{line}".match?(pattern) } }
        if (inner_end = label_end(name))
          indent = @label_indent
          return [->(mark, line) { line.match?(/\A[ \t]*\z/) || quoted_column(mark, line) <= indent }, interrupts.call(inner_end)]
        end
        item = @items.last if @items.last&.depth == depth
        kind = if item.nil? then :paragraph
               elsif @marked_line == line_start_byte then item.kind == :description ? :description : :listitem
               else in_item? ? :itemtext : :indented
               end
        [interrupts.call(TEXTS.fetch(kind).first), *quoted_term_end]
      end

      def quoted_term_end
        return unless (item = open_description)

        ->(mark, line) { line.match?(/\A[ \t]*:: +[ \t]*[^ \t\n]/) && quoted_column(mark, line) == item.indent }
      end

      # The column of the first character of a quoted +line+ behind its +mark+,
      # counted from the last quote mark.
      def quoted_column(mark, line)
        line_columns(mark + line[/\A[ \t]*/]).last
      end

      # The column of each quote mark that opens +line+ and of what follows them, each
      # counted from the mark before it, since marks may be indented differently (C2-B-003).
      def line_columns(line)
        columns = []
        at = last = 0
        prefix = line[/\A[ \t>]*/]
        prefix.each_char.with_index do |char, index|
          if char == '>'
            break unless [' ', nil].include?(line[index + 1])

            columns << at - last
            last = at
          end
          at += char == "\t" ? 4 - at % 4 : 1
        end
        columns << at - last
      end

      def open_description
        @items.reverse_each.find { |open| open.kind == :description }
      end

      # The next term of the open definition list, at the column of its descriptions.
      # It ends the text above it.
      def term_end
        return unless (item = open_description)

        width = item.indent
        @patterns[[:term, width]] ||= /\n(?=#{indent_up_to(width)}:: +[ \t]*[^ \t\n])(?!#{indent_up_to(width - 1)}::)/
      end

      # What interrupts the text of a heading or a caption.
      def label_end(name)
        return unless %i[heading caption].include?(name)

        @items.any? ? ITEM_LABEL_END : LABEL_END
      end

      # Whether a caption behind +margin+ stands in the same item as the block here.
      def owns_caption?(margin)
        attached_line? || column(margin) > caption_floor
      end

      # Whether a `+` attached the block that starts this line.
      def attached_line?
        @attached == line_start_byte && @marked_line != @attached
      end

      # The column that the caption of a block in the open items is indented past. An
      # item around the blockquote owns it whole, whatever the column in it.
      def caption_floor(from = floor, depth: quote_depth_on_line)
        @items.length > from && @items.last.depth >= depth ? @items.last.indent : -1
      end

      # Let a caption stand below the block that ends here, which a `+` may have +attached+.
      def allow_caption(attached, from = floor)
        @captionable = @current_stream.pos
        @caption_indent = attached ? -1 : caption_floor(from)
        @caption_depth = quote_depth_on_line
      end

      # A comment line is not seen by the rows and captions below it (C2-B-137).
      # It does end the region that a `+` attached a table in.
      def keep_above_comment
        leave_quoted_stanzas
        above = line_start_byte - 1
        @table_attrs[1] = @current_stream.pos if @table_attrs&.last == above
        @captionable = @current_stream.pos if @captionable == above
        quote = state?(:quotestart) ? @quote_above : @quote_end
        @quote_end = [@current_stream.pos, *quote.drop(1)] if quote&.first == above && quote[1] >= quote_depth_on_line && !quote[2]
        return unless @row_end == above && quote_depth_on_line <= @row_depth
        return if @row_attached && @items.empty?

        @row_end = @current_stream.pos
        @caption_indent = caption_floor if @row_attached
        @row_attached = false
      end

      def text_end(name)
        ends = TEXTS.fetch(name).first
        return ends unless ends == :label

        indent = @label_indent.to_i
        @patterns[[:label, indent]] ||= /\n(?=#{indent_up_to(indent)}(?:[^ \t]|\z)|[ \t]*(?:\n|\z))/
      end

      # The +lazy+ lines of the text, by number, have no quote mark, so their plain
      # characters are Text.
      def lex_inline(text, base, lazy = nil)
        return token(base, text) if text.match?(PLAIN_LINE) && !lazy&.key?(0)

        outer = [@current_stream, @output_stream, @content]
        tokens = []
        @content = Content.new(tokens, {}, nil, nil, {}, [])
        @output_stream = proc { |tok, val| tokens << [tok, val] }
        @current_stream = StringScanner.new(text, fixed_anchor: true)
        depth = stack.length
        push :content
        until @current_stream.eos?
          step(state, @current_stream) || tokens << [Error, @current_stream.getch]
        end
        pop!(stack.length - depth)
        @current_stream, @output_stream, @content = outer
        emit_content(tokens, base, lazy)
      end

      # Give each plain character the token of the emphasis or body it is in.
      # Italic inside strong, or the reverse, reads as strong.
      def emit_content(tokens, base, lazy)
        line = 0
        pairs = pair_marks(tokens)
        bodies = [[base, Hash.new(0)]]
        host = false
        tokens.each_with_index do |(kind, val, paired), index|
          base, open = bodies.last
          base = Text if bodies.one? && lazy&.key?(line)
          line += val.count("\n") if lazy && val.is_a?(String)
          case kind
          when :attributes
            host ||= paired
            token(host ? Name::Attribute : open['*'].positive? ? Generic::Strong : open['/'].positive? ? Generic::Emph : base, val)
            next
          when :body then bodies << [val, Hash.new(0)]
          when :body_end then bodies.pop
          when :plain, :mark
            if pairs[index]
              open[val] += pairs[index]
              token Punctuation, val
            else
              token(open['*'].positive? ? Generic::Strong : open['/'].positive? ? Generic::Emph : base, val)
            end
          else token kind, val
          end
          host = kind == :mark ? pairs[index] == -1 : takes_attributes?(kind, val)
        end
      end

      # Whether a token ends a construct that takes the attribute block glued to
      # it (C2-I-036).
      def takes_attributes?(kind, val)
        return HOST_ENDS.match?(val) if kind == Punctuation
        return val.start_with?(':') if kind == Name::Constant

        # A direct attribute token is the empty block of a span or an extension.
        kind == Name::Attribute || kind == Name::Entity || (kind == Name::Label && val.start_with?('['))
      end
      HOST_ENDS = /\A(?:`+|[\])>]|[*\/_~^,=+\#-]\})\z/.freeze

      # The opening (1) and closing (-1) bare delimiters by token index. A closer
      # takes the last open delimiter of its kind and drops those above it; a pair
      # around a delimiter inside a word is text (C2-I-051, C2-I-053).
      def pair_marks(tokens)
        pairs = {}
        bodies = [new_marks]
        tokens.each_with_index do |(kind, char, opens, closes, in_word), index|
          bodies << new_marks if kind == :body
          bodies.pop if kind == :body_end
          next unless kind == :mark

          open, last_in_word = bodies.last
          if closes && (from = open[char].pop)
            if last_in_word[char] < from
              open.each_value { |marks| marks.pop while marks.any? && marks.last > from }
              pairs[from] = 1
              pairs[index] = -1
            end
          elsif opens
            open[char] << index
          end
          last_in_word[char] = index if in_word
        end
        pairs
      end

      def new_marks
        [{ '*' => [], '/' => [] }, { '*' => -1, '/' => -1 }]
      end

      def mark(char)
        stream = @current_stream
        stream.pos -= 1
        @content.tokens << [:mark, char, *[MARK_OPENS, MARK_CLOSES, MARK_IN_WORD].map { |re| !stream.match?(re).nil? }]
        stream.pos += 1
      end

      # Whether one dash stands between here and an escaped dash, as in `\--+-`. The
      # escaped one is text, so the other makes no run with it.
      def behind_escaped_dash?
        @content.tokens.last(2) == [[Str::Escape, '\-'], [:plain, '-']]
      end

      # The last match, or +val+, as text that opens nothing.
      def plain(val = @current_stream[0])
        @content.tokens << [:plain, val]
      end

      # The code span, literal text or math that +m+ opens. Without its closer it is
      # text. It spans no comment-only line (C2-B-138).
      def verbatim(m)
        run = m[2].length
        @content.runs ||= backtick_runs(@current_stream.string)
        at = @content.runs[run]&.bsearch { |hit| hit >= @current_stream.pos }
        return plain unless at && !comment_before?(at)

        groups Operator, Punctuation
        take(m[1].nil? ? Str::Backtick : m[1] == '!' ? Literal : Str::Other, at)
        take(Punctuation, at + run)
        groups Punctuation, Keyword::Type, Punctuation if m[1].nil? && @current_stream.scan(RAW_MARKER)
      end

      # Whether a comment-only line stands between here and byte +at+ of the content.
      def comment_before?(at, from = @current_stream.pos)
        @content.comments ||= comment_lines(@current_stream.string)
        comment = @content.comments.bsearch { |hit| hit >= from }
        !comment.nil? && comment < at
      end

      # Emit the content up to byte +to+ as one token.
      def take(tok, to)
        token tok, @current_stream.peek(to - @current_stream.pos)
        @current_stream.pos = to
      end

      # A braced construct whose opener was just matched, or the first +text_size+
      # characters of the opener as text. It holds +least+ characters or more and
      # ends inside the body it opened in, and a comment above any comment-only line
      # (C2-B-138).
      def braced(tok, closing, mark_token = Punctuation, text_size: 2, least: 1)
        at = closer(closing, @current_stream.pos + least)
        if at && at < (@content.limits.last&.first || Float::INFINITY) && !(tok == Comment && comment_before?(at))
          token mark_token
          take(tok, at)
          take(mark_token, at + closing.length)
        else
          @current_stream.pos -= @current_stream.matched_size - text_size
          plain @current_stream[0][0, text_size]
        end
      end

      # The position of the first +text+ in the content at or after +from+, or nil.
      def closer(text, from)
        hits = @content.closers[text] ||= match_bytes(@current_stream.string, CLOSERS.fetch(text))
        hits.bsearch { |hit| hit >= from }
      end

      CLOSERS = (BRACED.keys.map { |char| "#{char}}" } + ['#}', '%}', "\n"])
                .to_h { |text| [text, Regexp.new(Regexp.escape(text))] }.merge('}}' => /[ \t]\}\}/).freeze

      # An include directive closes on its own line.
      def include_closes?
        at = closer('}}', @current_stream.pos)
        line_end = closer("\n", @current_stream.pos)
        at && (line_end.nil? || at < line_end)
      end

      # Whether the `[` just matched has its own `]` in the content (C2-I-006). An
      # escaped bracket or one in a code span, a comment, an attribute block, an
      # autolink or a link destination does not count.
      def body_closes?
        pairs = @content.pairs ||= bracket_pairs(@current_stream.string)
        !(@body_end = pairs[@current_stream.pos - 1]).nil?
      end

      # Whether the byte at +at+ is a `]` with its own `[`, such as one on the line above.
      def closes_bracket?(at)
        return false unless at.positive? && @current_stream.string.getbyte(at) == 93

        pairs = @content.pairs ||= bracket_pairs(@current_stream.string)
        (@content.brackets ||= pairs.invert).key?(at)
      end

      def open_body(tok)
        @content.closes[@body_end] = true
        @content.limits << [@body_end, tok == Name::Function]
        @content.tokens << [:body, tok]
      end

      def bracket_pairs(text)
        pairs = {}
        open = []
        each_unhidden(text, BRACKETS) do |mark, at|
          next open << at unless mark == ']'

          pairs[open.pop] = at if open.any?
        end
        pairs
      end

      # An escape or a backtick run, either of which may hide what follows. A
      # bracket is also hidden by the constructs whose text is not inline content.
      # So is each one in a whole link, image or span, as the :inline rules read it.
      BRACKETS = %r/
        \\. | `+ | (?<![^#{SPACE}])%%[^\n]* | #{ATTRS} | \{% | \{\#(?!\#\})
        | <(?:[a-zA-Z][\w+.-]*:[^<>\s]+|[^<>\s@]+@[^<>\s]+)>
        | \[\^#{LABEL_TEXT}\] | \[\+?@[^\[\]\n]+\] | \{\^ | !{2,}
        | !?#{LABEL}(?:\(#{LINK_TARGET}\)|#{LABEL}) | #{LABEL}(?=#{ATTRS}|#{EMPTY_ATTRS})
        | (?<mark>\^\[ | (?:(?<!:)|(?<=\\:)):#{EXT_NAME}\[ | [\[\]])
      /mx.freeze
      PIPES = /\\.|`+|(?<mark>\|)/m.freeze
      HIDES = { '{%' => '%}', '{#' => '#}' }.freeze

      # Yield each +mark+ of +pattern+ and its last byte's position, outside escapes and code spans.
      def each_unhidden(text, pattern)
        runs = comments = nil
        scanner = StringScanner.new(text, fixed_anchor: true)
        while scanner.scan_until(pattern)
          found = scanner.matched
          if found.start_with?('`')
            runs ||= backtick_runs(text)
            at = runs[found.length]&.bsearch { |hit| hit >= scanner.pos }
            comments ||= comment_lines(text)
            comment = comments.bsearch { |hit| hit >= scanner.pos }
            scanner.pos = at + found.length if at && (comment.nil? || at < comment)
          elsif (closing = HIDES[found])
            at = closer(closing, scanner.pos)
            scanner.pos = at + closing.length if at && !comment_before?(at, scanner.pos)
          elsif (mark = scanner[:mark])
            yield mark, scanner.pos - 1
          end
        end
      end

      # The byte positions of the line ends above comment-only lines.
      def comment_lines(text)
        scanner = StringScanner.new(text)
        lines = []
        lines << scanner.pos - scanner.matched_size while scanner.scan_until(/\n(?=[ \t]*%%)/)
        lines
      end

      # The byte positions of the backtick runs of each length.
      def backtick_runs(text)
        scanner = StringScanner.new(text)
        runs = {}
        (runs[scanner.matched_size] ||= []) << scanner.pos - scanner.matched_size while scanner.scan_until(/`+/)
        runs
      end

      # Whether a `+` row behind +margin+ continues the row above it. Below a row of an
      # item it stands right of the item's marker, or it ends the item.
      def continues_row?(margin)
        return false unless @row_end == line_start_byte - 1 && @row_depth == quote_depth_on_line

        @row_attached || @items.empty? || opener_column(margin) > @items.last.indent
      end

      # Lex a table row from its first mark to the end of the line. The cells are
      # cut apart before their content is read (C2-B-223), so nothing in a cell
      # reaches into the next one.
      def lex_row
        @row_depth = quote_depth_on_line
        row = @current_stream.scan(/[^\n]*/)
        @row_end = @current_stream.pos
        continued = row.start_with?('+')
        pipes = continued ? [0] : []
        cells = row[ROW_CELLS] || row
        each_unhidden(cells, PIPES) { |_, at| pipes << at }
        cells = pipes.each_cons(2).map { |from, to| row.byteslice(from...to) }
        joined = continued ? add_columns(cells.length) : joined_marks(cells)
        cells.each_with_index do |cell, column|
          m = cell.match(continued ? /\A[+|]/ : HEADER_CELL) || cell.match(/\A\|/)
          token(m[0] == '|' ? Punctuation : Operator, m[0])
          lex_cell(m.post_match, continued, joined[column])
        end
        token Punctuation, row.byteslice(pipes.last, 1)
        tail = row.byteslice(pipes.last + 1..-1)
        if !continued && (m = tail.match(/\A( ?)((?:#{ATTRS})+)/o))
          token Text, m[1]
          token Name::Attribute, m[2]
          tail = m.post_match
        end
        lex_inline(tail, Text)
      end

      # A cell behind its separator. A `+` row reads no prefix and no span mark (C2-B-185).
      def lex_cell(cell, continued, joined)
        if !continued && (m = cell.match(CELL_BRACES))
          [Name::Attribute, Operator, Name::Attribute, Name::Attribute, Name::Attribute].zip(m.captures) { |tok, text| token tok, text if text }
          cell = m.post_match
        end
        return lex_inline(cell, Text) unless joined

        [Text, Operator, Text].zip(cell.match(SPAN_MARK).captures) { |tok, text| token tok, text }
      end

      # Which cells of a row hold a span mark that joins another cell of the same
      # group (C2-B-172 to C2-B-174).
      def joined_marks(cells)
        marks = cells.map { |cell| cell.sub(HEADER_CELL, '').sub(/\A\|/, '').sub(CELL_BRACES, '')[SPAN_MARK, 2] }
        headers = cells.map { |cell| cell.match?(HEADER_CELL) }
        table = @span_table ||= { above: [], index: 0, in_head: true, **declared_rows }
        row = place_marks(marks, table[:above])
        head = table[:head] ? table[:index] < table[:head] : table[:in_head] && head_row?(headers, row) && !reserved_foot?(table)
        table[:starts] = group_starts(table).to_h { |start| [start, true] } if table[:in_head] && !head
        row = place_marks(marks, []) if !head && table[:starts].key?(table[:index])
        table.update(above: row, in_head: head, index: table[:index] + 1)
        row.map(&:joined)
      end

      # The column a cell starts in, its width, and whether it joined another one.
      SpanCell = Struct.new(:start, :width, :joined, :from_above)

      def place_marks(marks, above)
        marks.each_with_index.with_object([]) do |(mark, column), row|
          left = row.last
          if mark == '<' && left && !left.from_above
            row[left.start].width += 1
            row << SpanCell.new(left.start, row[left.start].width, true, false)
          elsif mark == '^' && above[column]&.start == column && above[column].width == 1
            row << SpanCell.new(column, 1, true, true)
          else
            row << SpanCell.new(column, 1, false, false)
          end
        end
      end

      # A head row has a header cell and no other cell (C2-B-178).
      def head_row?(headers, row)
        headers.any? && headers.zip(row).all? { |header, cell| header || cell.joined }
      end

      # Each fragment of a `+` row past the last column is a cell of its own (C2-B-176).
      def add_columns(width)
        above = @span_table ? @span_table[:above] : []
        above << SpanCell.new(above.length, 1, false, false) while above.length < width
        []
      end

      # What the attribute lines above the table declare, and how many rows it has
      # where a body or the foot is declared.
      def declared_rows
        text, stop = @table_attrs
        return {} unless stop == line_start_byte - 1

        values = text.scan(ATTR_PART).to_h { |part| part.split('=', 2).then { |key, value| [key, value.to_s.delete(%q("'))] } }
        foot = row_count(values['footer-rows']).to_i
        rows = 1 + rows_below if foot.positive? || values['body-rows']
        { head: row_count(values['header-rows']), foot: foot, rows: rows,
          bodies: values.values_at('body-rows', 'body-header-rows', 'body-header-cols') }
      end

      def row_count(value)
        value.empty? ? 1 : value.to_i if value&.match?(/\A[0-9]*\z/)
      end

      # An empty `body-rows` keeps the rows of the foot out of the head (C2-B-187).
      def reserved_foot?(table)
        return false unless table[:bodies]&.first == '' && table[:bodies][1].to_s.empty? && table[:bodies][2].nil?

        table[:foot].between?(1, table[:rows]) && table[:index] >= table[:rows] - table[:foot]
      end

      # The rows that start a body or the foot, below the head that has just ended.
      # A partition that is not valid as a whole declares no bodies (C2-B-230).
      def group_starts(table)
        start = table[:index]
        return [start] unless table[:rows]

        foot = [table[:rows] - table[:foot], start].max
        counts, heads, columns = table[:bodies].map { |list| list&.split(',', -1)&.map(&:strip) }
        entries = [*counts, *heads]
        valid = counts && [heads, columns].compact.all? { |list| list.length == counts.length } &&
                entries.all?(/\A[0-9]+\z/) && [*columns].all?(/\A[0-9]*\z/) && entries.sum(&:to_i) == foot - start
        return [start, foot] unless valid

        heads ||= []
        starts = counts.zip(heads).map { |pair| (start += pair.sum(&:to_i)) - pair.sum(&:to_i) }
        [*starts, table[:index], foot]
      end

      # How many rows of the table stand below the one at the current position.
      def rows_below
        rows = 0
        depth = quote_depth_on_line
        floor = attached_line? || @items.empty? ? -1 : @items.last.indent
        from = document_bytes.index("\n", @current_stream.pos)
        while from && (stop = document_bytes.index("\n", from + 1) || document_bytes.length) > from + 1
          line = @current_stream.string.byteslice(from + 1...stop)
          from = stop < document_bytes.length ? stop : nil
          marks = line[/\A(?:[ \t]*>(?= |$))*/]
          body = line[marks.length..-1]
          # A deeper quote mark opens a quote, even around nothing but a comment.
          next if marks.count('>') <= depth && body.match?(COMMENT_LINE)

          indent = column(body[/\A[ \t]*/]) + [depth, 1].min
          break unless marks.count('>') == depth && indent > floor

          if body.match?(/\A[ \t]*\|#{ROW_END}/o)
            rows += 1
          elsif !body.match?(/\A[ \t]*\+.*\|[ \t]*$/)
            break
          end
        end
        rows
      end

      # The byte position of each match of +pattern+ in +text+.
      def match_bytes(text, pattern)
        scanner = StringScanner.new(text, fixed_anchor: true)
        hits = []
        hits << scanner.pos - scanner.matched_size while scanner.scan_until(pattern)
        hits
      end

      # The document as bytes, where a search for a line end takes a byte offset.
      def document_bytes
        # A caller may change its string between two continued calls, so the scanner is the key.
        return @bytes if @bytes_source.equal?(@current_stream)

        @bytes_source = @current_stream
        @bytes = @current_stream.string.b
      end

      def typed_opener?
        at = @current_stream.pos
        return false unless at > 1 && document_bytes[at - 1] == "\n"
        return true if document_bytes[at - 2] == "\n"

        start = document_bytes.rindex("\n", at - 2)
        @current_stream.string.byteslice((start ? start + 1 : 0)...(at - 1)).match?(ATTRS_ONLY)
      end

      # Lex the text of a block whose opener just matched, or enter its state;
      # neither for an opener that is a whole line. After a blockquote marker the
      # rest of the line is read as +quoted+.
      def open_block(name = nil, quoted = name || :quoteline, host: nil)
        kind = host || (name == :listitem ? :list : name == :quoteline ? :quote : nil)
        remember_host(kind) if kind
        name = quoted if enter_block
        return unless name

        TEXTS.key?(name) ? lex_text(name) : push(name)
      end

      # Close the items that do not own the line, leave the state after a marker,
      # and tell whether the block stands behind a blockquote marker.
      def enter_block(upto = @current_stream.pos)
        start = line_start_byte
        if @items.any? && @marked_line != start
          upto += @current_stream.match?(/[ \t]*/) if upto == @current_stream.pos
          close_items(line_columns(@current_stream.string.byteslice(start...upto)))
        end
        leave_marker
      end

      def leave_marker
        quoted = state?(:quotestart)
        pop! if quoted || state?(:itemstart)
        quoted
      end

      # An open item, description or footnote in +depth+ blockquotes, and an open
      # div. A div holds the items above index +items+; none below +floor+ closes
      # in it, since a div attached by a `+` is not indented. Its +outer+ is the
      # nearest div around it in fewer blockquotes.
      Item = Struct.new(:indent, :depth, :kind, :attached, :bullet, :content)
      Div = Struct.new(:kind, :items, :floor, :width, :depth, :outer)
      # Attributes glued to a marker do not move the content column.
      MARKER_ATTRS = /\A([^ {]+)(?:#{ATTRS})+/.freeze

      # An item owns the lines indented past its marker (C2-B-025), in the
      # blockquote it stands in, and the block attached to it. A line has +columns+
      # as #line_columns gives them: a blockquote in an item starts right of its marker.
      def close_items(columns)
        return if @attached == line_start_byte

        depth = quote_depth_on_line
        ended = nil
        loop do
          ended = (floor...@items.length).find do |index|
            item = @items[index]
            next if @quote_attached && item.depth.zero? && depth.positive?

            item.depth > depth || item.indent >= (columns[item.depth] || columns.last)
          end
          break unless ended

          @items.pop(@items.length - ended)
          @divs.pop while @divs.any? && @divs.last.items > ended
        end
      end

      def floor
        @divs.empty? ? 0 : @divs.last.floor
      end

      def open_div(width, kind = nil)
        attached = @attached == line_start_byte
        depth = quote_depth_on_line
        # A block that no `+` attached has left the deeper blockquotes and what they hold.
        @divs.pop while !attached && @divs.any? && @divs.last.depth > depth
        outer = @divs.last
        outer = outer.outer while outer && outer.depth >= depth
        @divs << Div.new(kind, @items.length, attached ? @items.length : floor, width, depth, outer)
      end

      # A figure or a fenced blockquote takes a caption, and what is attached to an item stays in it.
      def close_div
        div = @divs.pop
        @items.pop(@items.length - div.items)
        allow_caption(false, div.floor) if ['figure', '>'].include?(div.kind)
      end

      # Whether a list item is the innermost open container.
      def in_item?
        @items.any? && @items.last.kind == :item && (@divs.empty? || @divs.last.items < @items.length)
      end

      # Whether an item or a blockquote owns the line above, which must hold text.
      def attaches?
        above = line_start_byte - 1
        return false if @attached == above + 1
        return false unless (in_item? && !@items.last.attached) || @quote_end&.first == above

        below_text?
      end

      # Whether the line above holds more than quote marks.
      def below_text?
        above = line_start_byte - 1
        return @text_above_piece if above.negative?

        document_bytes.byteslice(((document_bytes.rindex("\n", above - 1) || -1) + 1)...above).match?(/[^ \t>]/n)
      end

      # Whether the block above takes a caption at column +at+: a blockquote that the
      # line has left, or else the last block in it, if their item owns the line.
      def captionable?(at)
        above = line_start_byte - 1
        return false if [@marked_line, @attached].include?(above + 1)

        depth = state?(:quotestart) ? quote_depth_on_line : 0
        quote = state?(:quotestart) ? @quote_above : @quote_end
        return takes_quote_caption?(at, depth) if quote&.first == above && quote[1] > depth

        return false unless @captionable == above && depth == @caption_depth

        # Left of a list that a `+` attached in a quote it is the caption of the quote.
        at > @caption_indent || in_quoted_list?
      end

      # Whether a list that a `+` attached in a blockquote is open.
      def in_quoted_list?
        @quoted_list && @items[@quoted_list.first].equal?(@quoted_list.last)
      end

      # Whether a line at column +at+ behind +count+ marks may caption the blockquote above.
      def takes_quote_caption?(at, count)
        return true if count.zero? && @quote_attached

        length = items_around(count)
        # An item outside of the innermost quote owns the line with that quote.
        length <= floor || @items[length - 1].depth < count || at > @items[length - 1].indent
      end

      # Open the item, description or footnote whose marker just matched behind
      # +margin+, one item for each marker in +run+, and read its first block.
      def open_item(margin, text = :listitem, quoted = :quoteline, run: '-', kind: :item)
        start = line_start_byte
        at = opener_column(margin)
        marker = @current_stream[0].sub(/\A#{MARGIN}/o, '')
        bullet = marker.match?(/\A[-*]/)
        marker = marker[run.rindex(/[^ ]/)..] + @current_stream.check(/ */)
        # The next item of a list attached in a quote stays in it.
        sibling = kind == :item && @marked_line != start && in_quoted_list? && below_text?
        close_items(line_columns(@current_stream.string.byteslice(start...@current_stream.pos))) unless @marked_line == start
        @marked_line = start
        leave_quoted_stanzas
        depth = quote_depth_on_line
        columns = run.each_char.with_index(at).reject { |char, _| char == ' ' }.map(&:last)
        first = @items.length
        quoted_list = (sibling && !in_quoted_list?) || (kind == :item && attached_in_quote?)
        columns.each_with_index { |column, nth| @items << Item.new(column, depth, kind, @attached == start, bullet, columns[nth + 1]) }
        @quoted_list = [first, @items[first]] if quoted_list
        @items.last.content = @items.last.indent + marker.sub(MARKER_ATTRS, '\1')[/\A[^ ]+ */].length
        return if kind == :item && attach_first(bullet)
        return open_block(text, quoted) unless @current_stream.match?(/ *#{ITEM_BLOCK}/o)

        remember_host(:list)
        @item_text = text
        token Text, @current_stream.scan(/ +/) if @current_stream.check(/ /)
        push :itemstart unless state?(:quotestart) || state?(:itemstart)
      end

      # A `+` right behind a list marker, unless the next line is a sibling item.
      def attach_first(bullet)
        return unless (m = @current_stream.check(ATTACHES_FIRST))

        after = @current_stream.pos + m.bytesize
        below = @current_stream.string.byteslice(after...(document_bytes.index("\n", after) || document_bytes.length))
        return if quote_depth_on_line.zero? && below.match?(bullet ? /\A[-*](?:#{ATTRS})* /o : /\A(?:#{ORDERED}|\.)(?:#{ATTRS})*(?: |$)/o)

        [Text, Operator, Text].each { |tok| token tok, @current_stream.scan(tok == Operator ? /\+/ : /[ \t]+/) || '' }
        enter_block
        @attached = after
      end

      # The column of the opener that just matched behind +margin+, counted from the
      # last quote mark on the line.
      def opener_column(margin)
        return column(margin) if state?(:block)

        marked = quote_depth_on_line.positive?
        from = marked ? @quote_mark_end : line_start_byte
        before = @current_stream.string.byteslice(from...(@current_stream.pos - @current_stream.matched_size))
        marked ? column(before + margin, @quote_column) - @quote_column + 1 : column(before + margin)
      end

      # The column of the first character on the line.
      def line_margin
        start = line_start_byte
        column(@current_stream.string.byteslice(start...@current_stream.pos)[/\A[ \t]*/])
      end

      # The column after +text+ that starts at column +from+, where a tab reaches the
      # next multiple of four.
      def column(text, from = 0)
        return from + text.length unless text.include?("\t")

        text.each_char.inject(from) { |at, char| char == "\t" ? at + 4 - at % 4 : at + 1 }
      end

      def remember_host(kind)
        @last_host_pos = @current_stream.pos
        if kind == :term
          @term_stream = @current_stream
          @term_pos = @last_host_pos
          @term_quote_depth = state?(:quotestart) ? quote_depth_on_line : 0
        elsif kind != :quote
          @term_pos = nil
        end
      end

      def quote_depth_on_line
        line_start = line_start_byte
        @quote_line_start == line_start ? @quote_depth_current : 0
      end

      # Note a blockquote marker, which stands at column +at+ if it is the first.
      def record_quote_depth(depth, at)
        @quote_above = @quote_end unless @quote_line_start == line_start_byte
        @quote_line_start = line_start_byte
        @quote_depth_current = depth
        # Left of the item above it is a new one, which goes on with no block.
        owned = takes_quote_caption?(at, depth - 1)
        @captionable = @row_end = @quote_above = nil unless owned
        # A blockquote that starts here holds no div of the one before it. Outside of an
        # item a `+` between them is a line of the first one.
        unless (@quote_above&.first == @quote_line_start - 1 && @quote_above[1] >= depth) || (attached_line? && @items.empty?)
          @divs.pop while @divs.any? && @divs.last.depth >= depth
        end
        if depth == 1 && !(owned && @quote_end&.first == @quote_line_start - 1)
          @quote_attached = attached_line?
          close_items([at, -1])
        end
        @quote_end = [line_end_byte, depth]
        from = depth > 1 ? @quote_mark_end : @quote_line_start
        @quote_column = column(@current_stream.string.byteslice(from...@current_stream.pos), depth > 1 ? @quote_column : 0)
        @quote_mark_end = @current_stream.pos
      end

      def line_start_byte
        pos = @current_stream.pos
        pos.zero? ? 0 : (document_bytes.rindex("\n", pos - 1) || -1) + 1
      end

      def line_end_byte
        document_bytes.index("\n", @current_stream.pos) || document_bytes.length
      end

      def definition_term_before?
        return false unless @term_stream.equal?(@current_stream) && @term_pos
        depth = state?(:quotestart) ? quote_depth_on_line : 0
        return false unless depth == @term_quote_depth

        between = @current_stream.string.byteslice(@term_pos...@current_stream.pos)
        lines = between.split("\n", -1)
        lines.shift
        lines.pop
        if depth.positive?
          prefix = '> ' * depth
          return (@term_pos = nil) unless lines.all? { |line| line.empty? || "#{line} ".start_with?(prefix) }

          lines.map! { |line| line[prefix.length..] || '' }
        end
        # Comment lines and up to two blank ones (C2-B-052) may stand between a term
        # and its `: ` line.
        blank, other = lines.partition { |line| line.match?(/\A[ \t]*\z/) }
        below = blank.length < 3 && other.all? { |line| line.match?(COMMENT_LINE) }
        @term_pos = nil unless below
        below
      end

      # A `:` left of the `::` column of every open term above it ends the
      # definition list and is paragraph text (markup-carve/carve#3458).
      def separator_below_term?
        text = @current_stream.string
        unless @separator_source.equal?(@current_stream)
          @separator_source = @current_stream
          @separator_below = {}
        end
        start = line_start_byte
        depth = state?(:quotestart) ? quote_depth_on_line : 0
        strip = lambda do |line|
          depth.times { line = line.start_with?('> ') ? line[2..] : line.sub(/\A>\z/, '') }
          line
        end
        indent = ->(line) { line[/\A[ \t]*/].gsub("\t", '    ').length }
        column = indent.call(strip.call(text.byteslice(start...(document_bytes.index("\n", start) || text.bytesize))))
        term = nil
        below = nil
        finish = start - 1
        while finish.positive?
          from = (document_bytes.rindex("\n", finish - 1) || -1) + 1
          line = strip.call(text.byteslice(from...finish))
          finish = from - 1
          next if line.strip.empty?

          if line.match?(/\A[ \t]*::[ \t]/)
            term = [term, indent.call(line)].compact.min
            break if term <= column
          elsif line.match?(/\A[ \t]*:[ \t]/)
            # An earlier separator at this column with no term between reads the same.
            if term.nil? && indent.call(line) == column && @separator_below.key?(from)
              below = @separator_below[from]
              break
            end
          elsif term && indent.call(line) < term
            break
          end
        end
        below = !term.nil? && column < term if below.nil?
        @separator_below[start] = below
      end

      # After a definition, only a heading, quote, table or div ends the list.
      def definition_before?
        return false unless @def_stream.equal?(@current_stream) && @def_pos
        depth = state?(:quotestart) ? quote_depth_on_line : 0
        return false unless depth == @def_quote_depth

        lines = @current_stream.string.byteslice(@def_pos...@current_stream.pos).split("\n", -1)
        lines.shift
        lines.pop
        prefix = '> ' * depth
        blanks = 0
        below = lines.all? do |line|
          next (blanks += 1) < 3 if line.empty? || line == prefix.rstrip
          next false unless line.start_with?(prefix)

          rest = line[prefix.length..]
          next true if rest.match?(COMMENT_LINE)
          # a flush-left block after a blank line, or one that interrupts, ends it
          next false if blanks.positive? && rest.match?(/\A[^ \t]/)

          blanks = 0
          !rest.match?(/\A(?:\#{1,6} +|:{3,}|> |\||::|`{3,}|~{3,}|(?:[-*_][ \t]*){3,}\z)/)
        end
        # What ends the list here ends it for every later line too.
        @def_pos = nil unless below
        below
      end

      # What a rule just matched is text after all.
      def reread_paragraph
        @current_stream.pos -= @current_stream.matched_size
        start_paragraph
      end

      # Whether a `+` attached the block that starts this line inside a blockquote.
      def attached_in_quote?
        @attached == line_start_byte && @items.last&.depth != 0
      end

      def start_paragraph
        return open_block(:quoteline) if state?(:quotestart)

        start = line_start_byte
        enter_block(start_of_text = @current_stream.pos + @current_stream.match?(/[ \t]*/))
        return lex_lazy if @lazy == start - 1
        # A list marker continues no list inside the quote that the text is attached in.
        return lex_text(attached_in_quote? ? :paragraph : :indented) if @attached == start

        return lex_text(:paragraph) if start_of_text == start || @items.empty?

        lex_text(in_item? ? :itemtext : :indented)
      end

      # Lex the tail of a fence or container opener line without leaving the
      # current state: a quoted title, a bracketed label and an attribute
      # block, each as its own token.
      def lex_info_string(text, attrs = ATTRS)
        return if text.nil? || text.empty?

        scanner = StringScanner.new(text)
        until scanner.eos?
          if (m = scanner.scan(%r/"[^"\n]*"/))
            token Str::Double, m
          elsif (m = scanner.scan(%r/\[[^\]\n]*\]/))
            token Name::Label, m
          elsif (m = scanner.scan(attrs))
            token Name::Attribute, m
          else
            token Text, scanner.getch
          end
        end
      end

      # Lex a code fence after its opener line: the payload goes to a lexer for
      # the declared language or comes out as one string token.
      def lex_code(opener, language)
        sublexer = fence_lexer(language)
        sublexer&.reset!
        lex_fence(run_of('`', opener.length), sublexer ? Text : Str::Backtick, [Punctuation] * 3) do |body|
          if sublexer.is_a?(Carve)
            # Carve reads the line below too, so it gets the payload at once.
            delegate sublexer, body
          elsif sublexer
            body.each_line { |line| line == "\n" ? token(Text, line) : delegate(sublexer, line) }
          else
            # Carve's own callout marker, which only survives where no embedded
            # language owns the payload.
            body.split(/(<\d+>)/).each_with_index do |part, index|
              token(index.odd? ? Name::Constant : Str::Backtick, part) unless part.empty?
            end
          end
        end
      end

      # A pattern for a run of at least +length+ times +char+. A regex repeats at most
      # 100,000 times.
      def run_of(char, length)
        "#{"#{char}{100000}" * (length / 100_000)}#{char}{#{length % 100_000},}"
      end

      def lex_comment_block(opener)
        lex_fence(run_of('%', opener.length), Text, [Text, Comment::Preproc, Comment]) { |body| token Comment, body }
      end

      # Lex a fence whose opener line was just read. It ends at a line of nothing
      # but the run +closer+ at any indentation, or without one before a line that
      # its item does not own or that leaves its blockquote.
      def lex_fence(closer, line_end_token, closer_tokens, &block)
        depth = quote_depth_on_line
        line_start = line_start_byte
        enter_block
        prefix = quote_marks(depth)
        ends = ["(#{prefix})([ \\t]*)(#{closer})([ \\t]*)$"]
        attached_ends = /^#{ends.first}/ if depth.zero? && takes_attached?(line_start)
        owners = @attached == line_start ? [] : @items.drop(floor)
        inner = owners.last if owners.last&.depth == depth
        # An item in fewer quotes owns the next quote mark, not the text behind the last one.
        around = owners.select { |item| item.depth < depth && !(item.depth.zero? && @quote_attached) }
        ends.unshift("(?=#{prefix}#{indent_up_to(inner.indent - (depth.positive? ? 2 : 0))}[^ \\t\\n])") if inner
        around.group_by(&:depth).each_value do |(*, item)|
          ends.unshift("(?=#{quote_marks(item.depth)}#{indent_up_to(item.indent - (item.depth.positive? ? 2 : 0))}[^ \\t\\n])")
        end
        ends.unshift("(?=#{prefix}[ \\t]*#{run_of(':', @divs.last.width)}[ \\t]*$)") if @divs.last&.kind == '|' && @divs.last.depth == depth
        ends.unshift("(?!#{prefix})") if depth.positive?
        read_fence(ends: /^(?:#{ends.join('|')})/, attached_ends: attached_ends, prefix: prefix,
                   tokens: [line_end_token, *closer_tokens], depth: depth, block: block)
      end

      # A pattern for the marks of +depth+ blockquotes and a space behind them.
      def quote_marks(depth)
        depth.positive? ? "(?:[ \\t]*>(?=[ \\t]|$)){#{depth}}[ \\t]?" : ''
      end

      # Whether the fence opened on this line goes on below a `+` that attaches to its
      # item. Left of the item's content column it ends there (C2-B-256).
      def takes_attached?(line_start)
        return false unless in_item? && !@items.last.attached

        @marked_line == line_start || line_margin >= @items.last.content
      end

      # Read a fence from its first line end, or from the start of the next piece
      # of a document, up to what +ends+ it.
      def read_fence(ends:, attached_ends:, prefix:, tokens:, depth:, block:, open: false)
        @open_fence = { ends: ends, attached_ends: attached_ends, prefix: prefix, tokens: tokens, depth: depth, block: block, open: open }
        unless open
          unless (line_end = @current_stream.scan(/\n/))
            @open_fence = nil unless @current_stream.eos?
            return
          end

          token tokens.first, line_end
          @open_fence[:open] = true
        end
        rest = ''
        unless !open || @line_so_far.empty?
          return if @line_so_far != :content && end_unfinished_line(ends, tokens)

          rest = @current_stream.scan(/[^\n]*\n?/)
        end
        return if @current_stream.eos? && rest.empty?

        length = @current_stream.exist?(ends) unless @current_stream.eos?
        # Without a closer the match is empty and has no groups to keep.
        if length && attached_ends && !@current_stream[3] && attaches_code?(@current_stream.pos + length)
          @open_fence[:ends] = attached_ends
          length = @current_stream.exist?(attached_ends)
        end
        body = length ? @current_stream.peek(length - (@current_stream[3] ? @current_stream.matched_size : 0)) : @current_stream.rest
        closing = length && @current_stream[3] ? (1..4).map { |index| @current_stream[index] } : []
        @open_fence = nil if length
        @current_stream.pos += body.bytesize + closing.sum(&:bytesize)
        if prefix.empty?
          block.call(rest + body)
        else
          weave(body.scan(/^#{prefix}/).map { |mark| [[Punctuation, mark]] }, rest.empty?) { block.call(rest + body.gsub(/^#{prefix}/, '')) }
        end
        closing.zip([Punctuation, *tokens.drop(1)]) { |text, tok| token tok, text }
        if depth.positive? && closing.any?
          @quote_line_start = line_start_byte
          @quote_end = [@current_stream.pos, depth]
        elsif depth.positive? && length
          # The line that ends an unclosed fence stands below the quote, even a comment.
          @quote_end = [@current_stream.pos - 1, depth, :open]
        end
        closing.any?
      end

      # Whether the line at byte +at+ is a `+` that attaches the unindented code
      # below it to the item of the fence.
      def attaches_code?(at)
        start = @current_stream.pos
        @current_stream.pos = at
        plus = @current_stream.match?(/\+#{ATTACHES}/o) && below_text?
        @current_stream.pos = start
        plus
      end

      # Tell whether an open fence ends with the line that the last pieces began,
      # and read the rest of its closer.
      def end_unfinished_line(ends, tokens)
        return unless (ending = (@line_so_far + @current_stream.check(/[^\n]*/)).match(ends))

        @open_fence = nil
        return true unless ending[3]

        from = @line_so_far.length
        [Punctuation, *tokens.drop(1)].each_with_index do |tok, index|
          part = ending[index + 1]
          read = part[from..-1] || ''
          @current_stream.pos += read.bytesize
          token tok, read unless read.empty?
          from = [from - part.length, 0].max
        end
        true
      end

      # A pattern for an indentation of at most +width+ columns.
      def indent_up_to(width)
        return '(?!)' if width.negative?

        full, rest = width.divmod(4)
        full = [full, 100_000].min
        step = '(?: {4}| {0,3}\t)'
        return " {0,#{rest}}" if full.zero?

        "(?:#{step}{0,#{full - 1}} {0,3}|#{step}{#{full}} {0,#{rest}})"
      end

      # Put the blockquote +prefixes+, each a list of tokens, back in front of the
      # lines lexed in the block.
      def weave(prefixes, line_start = true)
        outer = @output_stream
        @output_stream = proc do |tok, val|
          val.each_line do |line|
            prefixes.shift&.each { |part| outer.call(*part) } if line_start
            outer.call(tok, line)
            line_start = line.end_with?("\n")
          end
        end
        yield
        prefixes.flatten(1).each { |part| outer.call(*part) }
      ensure
        @output_stream = outer
      end

      # A lexer for the fence's declared language, or nil when there is no
      # language, none is known, or the name is ambiguous. Guessing is
      # deliberately not attempted: a wrong guess colours a sample as the wrong
      # language, which reads worse than leaving it plain.
      def fence_lexer(language)
        return nil if language.nil? || language.empty?

        return CsvTable.new if language == 'csv'
        return TsvTable.new if language == 'tsv'

        lexer = Lexer.find_fancy(language)
        # Rouge's escape lexer drops its delimiters, which are source here.
        lexer.is_a?(Escape) ? nil : lexer
      rescue StandardError
        nil
      end
    end
  end
end
