# frozen_string_literal: true

require "octokit"
require "logger"
require "active_support"
require "active_support/core_ext/object/blank"
require "json"
require "benchmark"
require "tempfile"

require_relative "github_changelog_generator/helper"
require_relative "github_changelog_generator/parser"
require_relative "github_changelog_generator/generator/generator"
require_relative "github_changelog_generator/version"

module GitHubChangelogGenerator
  class ChangelogGenerator
    def initialize(params = ARGV, options: nil)
      @options = options || Parser.parse_options(params)
      @generator = Generator.new(@options)
    end

    def run
      log = generator.compound_changelog
      return puts(log) unless options.write_to_file?

      path = options[:output]
      # Keep the previous file intact even if rendering or writing fails.
      Tempfile.create(".changelog", File.dirname(path)) do |file|
        file.binmode
        file.write(log)
        file.chmod(File.stat(path).mode & 0o777) if File.file?(path)
        file.close
        Parser.validate_output!(options)
        File.rename(file.path, path)
      end
      warn "Wrote #{File.absolute_path(path)}"
    rescue SystemCallError => e
      raise ChangelogGeneratorError, "File operation failed (#{e.class}). Check the input and output paths."
    end

    private

    attr_reader :generator, :options
  end
end
