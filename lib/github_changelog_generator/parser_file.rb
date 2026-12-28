# frozen_string_literal: true

require_relative "values"
require_relative "reader"

module GitHubChangelogGenerator
  class ParserFile
    DEFAULT = ".github_changelog_generator"

    def self.read(overrides)
      return {} if overrides[:no_config]

      path = overrides.fetch(:config, DEFAULT)
      return {} unless overrides.key?(:config) || File.exist?(path)

      raise ParserError, "Cannot read project file. Check --config FILE or use --no-config." unless File.file?(path) && File.readable?(path)

      new.parse(Reader.read_text(path), explicit: overrides.key?(:config))
    rescue SystemCallError, ArgumentError
      raise ParserError, "Cannot read project file. Check the path and encoding."
    end

    def parse(contents, explicit: false)
      settings = Values.new(file: true, explicit: explicit)
      contents.each_line.with_index(1) do |line, number|
        next if line.match?(/\A\s*(?:[#;]|\z)/)

        name, value = line.chomp.split("=", 2)
        raise ParserError, "Expected key=value, e.g. tag=v1." unless value

        settings.add(name.strip.tr("-", "_").to_sym, value)
      rescue ParserError => e
        raise ParserError, "Project file line #{number}: #{e.message}"
      end
      settings.values
    end
  end
end
