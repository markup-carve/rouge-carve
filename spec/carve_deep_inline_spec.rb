# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Rouge::Lexers::Carve do
  it 'closes deeply interleaved inline bodies at the line end without an Error token' do
    source = ('*^[' * 40) + ('^[' * 164) + "[[^1]]/[^]*^[*/[]\n"
    tokens = described_class.new.lex(source).to_a
    expect(tokens.map(&:last).join).to eq source
    expect(tokens.map { |token, _| token.qualname }).not_to include 'Error'
  end
end
