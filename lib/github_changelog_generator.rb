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
      path = options[:output] if options.write_to_file?
      original = output_state(path) if path
      log = generator.compound_changelog
      return puts(log) unless path

      # Keep the previous file intact even if rendering or writing fails.
      Tempfile.create(".changelog", File.dirname(path)) do |file|
        file.binmode
        file.write(log)
        file.chmod(original[:mode]) if original
        file.fsync
        file.close
        replace_output(file.path, path, original)
      end
      warn "Wrote #{File.absolute_path(path)}"
    rescue SystemCallError => e
      raise ChangelogGeneratorError, "File operation failed (#{e.class}). Check the input and output paths."
    end

    private

    attr_reader :generator, :options

    # Serialize only the final check and rename, including the first write
    # when there is no existing file to lock. Never remove another run's lock.
    def replace_output(temporary, path, original)
      lock = File.join(File.dirname(path), ".#{File.basename(path)}.lock")
      Dir.mkdir(lock, 0o700)
      begin
        Parser.validate_output!(options)
        raise ChangelogGeneratorError, "Output changed during generation. Review the file and retry." unless output_state(path) == original

        File.rename(temporary, path)
      ensure
        Dir.rmdir(lock)
      end
    rescue Errno::EEXIST
      raise ChangelogGeneratorError, "Output is locked. Check for another writer and retry."
    end

    # A long GitHub fetch can outlive an editor save or another generation.
    # Check both the identity of the file and edits made in place.
    def output_state(path)
      stat = File.lstat(path)
      return unless stat.file?

      { dev: stat.dev, ino: stat.ino, size: stat.size, mtime: stat.mtime, ctime: stat.ctime, mode: stat.mode & 0o777 }
    rescue Errno::ENOENT
      nil
    end
  end
end
