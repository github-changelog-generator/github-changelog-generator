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
      # A directory handle stays valid across renames and first writes.
      # Hold it only for the final check and rename, never during a fetch.
      lock = open_output_lock(path, original)
      acquire_output_lock(lock) if lock

      Parser.validate_output!(options)
      raise ChangelogGeneratorError, OUTPUT_CHANGED unless output_state(path) == original

      # Without a directory handle or an existing file to lock, create the
      # destination only if another writer has not already done so.
      lock ? File.rename(temporary, path) : File.link(temporary, path)
    rescue Errno::EEXIST, Errno::ENOENT
      raise ChangelogGeneratorError, OUTPUT_CHANGED
    rescue NotImplementedError
      raise ChangelogGeneratorError, "This filesystem does not support safe output."
    ensure
      lock&.close
    end

    # Briefly allow other files in the same directory to finish, without
    # hanging indefinitely behind a lock held by an unrelated program.
    def acquire_output_lock(lock)
      acquired = 10.times.any? do |attempt|
        sleep(0.01 * attempt) unless attempt.zero?
        lock.flock(File::LOCK_EX | File::LOCK_NB)
      end
      raise ChangelogGeneratorError, "Output is locked. Check for another writer and retry." unless acquired
    end

    def open_output_lock(path, original)
      File.open(File.dirname(path))
    rescue Errno::EACCES, Errno::EISDIR
      # Windows and write-only directories may not allow directory handles.
      File.open(path, output_lock_flags) if original
    end

    # Permit rename on Windows. Where available, guard against a symlink or
    # FIFO replacing the regular file between validation and open.
    def output_lock_flags
      flags = File::RDONLY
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
