# frozen_string_literal: true

require 'json'

# Every Carve source in the spec checkout at +root+: the .crv files, and the
# inputs (standard input and served include files too) of the 0.2 conformance
# corpus.
module CorpusSources
  CONFORMANCE = %w[examples.json extensions.json].freeze

  # Commands, and a flag, that read another format than Carve 0.2.
  OTHER_FORMATS = %w[import migrate-ast upgrade --from-ast].freeze

  # One clause case file per lead clause; specifications up to 0.2.3 hold one clause-cases.json.
  def self.conformance_files(dir)
    split = Dir.glob('*.json', base: File.join(dir, 'clause-cases')).sort.map { |name| File.join('clause-cases', name) }
    CONFORMANCE + (split.empty? ? ['clause-cases.json'] : split)
  end

  # Whether a command-line case reads Carve from its standard input.
  def self.carve_stdin?(entry)
    words = entry.values_at('command', 'args', 'argv').flatten.grep(String).flat_map(&:split)
    entry['stdin'].is_a?(String) && (words & OTHER_FORMATS).empty?
  end

  def self.each(root)
    return enum_for(:each, root) unless block_given?

    Dir.glob(File.join(root, '**', '*.crv')).reject { |f| f.include?('/node_modules/') }.each do |path|
      yield path, File.read(path, encoding: 'utf-8')
    end

    dir = File.join(root, 'spec', '0.2', 'conformance')
    conformance_files(dir).each do |name|
      path = File.join(dir, name)
      abort "missing #{path}: the 0.2 conformance corpus is the gate's input" unless File.file?(path)

      doc = JSON.parse(File.read(path, encoding: 'utf-8'), max_nesting: false)
      entries = doc['examples'] || doc['cases'] or abort "#{path} holds no examples or cases"
      entries.each do |entry|
        yield "#{name}##{entry['id']}", entry['input'] if entry['input'].is_a?(String)
        yield "#{name}##{entry['id']}", entry['stdin'] if carve_stdin?(entry)
        (entry['files'] || {}).each do |file, body|
          yield "#{name}##{entry['id']}:#{file}", body['text'] if body.is_a?(Hash) && body['text'].is_a?(String)
        end
      end
    end
  end
end
