# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require_relative '../script/corpus'

RSpec.describe 'The demo and the scripts' do
  let(:demo) { Rouge::Lexer.find('carve').demo }

  it 'serves the packaged demo' do
    expect(demo).to eq File.read(File.expand_path('../lib/rouge/demos/carve', __dir__), encoding: 'utf-8')
  end

  it 'keeps a demo file that was set' do
    lexer = Class.new(Rouge::Lexers::Carve)
    lexer.demo_file(__FILE__)
    expect(lexer.demo).to eq File.read(__FILE__, encoding: 'utf-8')
  end

  it 'spells the demo in Carve 0.2' do
    expect(demo).to include '{_underline_}'
    expect(demo).to match(/\|\n\^ Table 1/)
  end

  it 'previews the demo by default' do
    env = { 'RUBYOPT' => $LOAD_PATH.grep(/rouge/).map { |dir| "-I#{dir}" }.join(' ') }
    output, status = Open3.capture2e(env, RbConfig.ruby, File.expand_path('../preview.rb', __dir__))
    expect(status).to be_success, output
    expect(output).to include 'Styling a document'
  end

  it 'lexes the standard input of the command-line cases that read Carve' do
    cases = [
      { id: 'a', args: %w[render -], stdin: "a\n" },
      { id: 'b', args: %w[import --from html -], stdin: '<p>b</p>' },
      { id: 'c', args: %w[fmt --from-ast], stdin: '{}' },
      { id: 'f', args: %w[fix --upgrade], stdin: "a_b_\n" },
      { id: 'd', args: %w[render x.crv], stdin: nil },
      { id: 'e', input: "e\n" }
    ]
    Dir.mktmpdir do |root|
      dir = File.join(root, 'spec', '0.2', 'conformance')
      FileUtils.mkdir_p(dir)
      { 'examples' => [], 'extensions' => [], 'clause-cases' => cases }.each do |name, entries|
        File.write(File.join(dir, "#{name}.json"), JSON.dump(cases: entries))
      end
      expect(CorpusSources.each(root).to_a).to eq [['clause-cases.json#a', "a\n"], ['clause-cases.json#f', "a_b_\n"], ['clause-cases.json#e', "e\n"]]
    end
  end
end
