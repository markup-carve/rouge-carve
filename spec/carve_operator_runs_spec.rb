# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Rouge::Lexers::Carve do
  def operators(source)
    described_class.new.lex(source).filter_map { |token, value| value if token.qualname == 'Operator' }
  end

  {
    '-->' => ['-->'], '<--' => ['<--'], '<-->' => ['<-->'],
    '--->' => ['--->'], '<---' => ['<---'], '<--->' => ['<--->'],
    '==>' => ['==>'], '<==' => ['<=='], '<==>' => ['<==>'],
    '===>' => ['===>'], '<===' => ['<==='], '<===>' => ['<===>'],
    '<=>' => [], '!==' => [], '<====>' => [],
    '!=' => ['!='], '<=' => ['<='], '>=' => ['>='], '->=' => ['>='],
    '-<=' => ['<='], '>=-' => ['>='], '--!=' => ['!=']
  }.each do |source, expected|
    it "scopes the complete run #{source}" do
      expect(operators("a #{source} b")).to eq expected
    end
  end
end
