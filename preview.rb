#!/usr/bin/env ruby
# frozen_string_literal: true

# Print the demo, or the file given, highlighted in the terminal. DEBUG=1 shows the token stream.

require 'rouge'
require_relative 'lib/rouge-carve'

source = File.read(File.expand_path(ARGV[0] || 'lib/rouge/demos/carve', __dir__))
lexer = Rouge::Lexers::Carve.new

if ENV['DEBUG']
  lexer.lex(source) { |token, value| puts format('%-28s %p', token.qualname, value) }
else
  puts Rouge::Formatters::Terminal256.new(Rouge::Themes::ThankfulEyes.new).format(lexer.lex(source))
end
