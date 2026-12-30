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

    OUTPUT_CHANGED = "Output changed during generation. Review the file and retry."
    private_constant :OUTPUT_CHANGED

    attr_reader :generator, :options

    def replace_output(temporary, path, original)
      # Directory and file locks do not exclude each other. Every writer
      # replacing an existing file must lock the same inode before checking it.
      if original
        lock = open_output_lock(path)
        acquire_output_lock(lock)
        raise ChangelogGeneratorError, OUTPUT_CHANGED unless File.identical?(lock, path)
      end

      Parser.validate_output!(options)
      raise ChangelogGeneratorError, OUTPUT_CHANGED unless output_state(path) == original

      # A hard link publishes the complete new file only if the name is
      # still free, even when another writer creates it after the check.
      original ? File.rename(temporary, path) : File.link(temporary, path)
    rescue Errno::EEXIST, Errno::ENOENT
      raise ChangelogGeneratorError, OUTPUT_CHANGED
    rescue NotImplementedError
      raise ChangelogGeneratorError, "This filesystem does not support safe output."
    ensure
      lock&.close
    end

    # Wait briefly for another writer without holding a lock during a fetch.
    def acquire_output_lock(lock)
      acquired = 10.times.any? do |attempt|
        sleep(0.01 * attempt) unless attempt.zero?
        lock.flock(File::LOCK_EX | File::LOCK_NB)
      end
      raise ChangelogGeneratorError, "Output is locked. Check for another writer and retry." unless acquired
    end

    def open_output_lock(path)
      File.open(path, File::RDONLY | output_lock_flags)
    rescue Errno::EACCES
      # Opening a write-only target must not truncate it or create a new file.
      File.open(path, File::WRONLY | output_lock_flags)
    end

    # Permit rename on Windows. Where available, guard against a symlink or
    # FIFO replacing the regular file between validation and open.
    def output_lock_flags
      flags = 0
      flags |= File::SHARE_DELETE if defined?(File::SHARE_DELETE)
      flags |= File::NOFOLLOW if defined?(File::NOFOLLOW)
      flags |= File::NONBLOCK if defined?(File::NONBLOCK)
      flags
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
