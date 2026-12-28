# frozen_string_literal: true

require_relative "parser"

module GitHubChangelogGenerator
  # Resolve help, migration hints and local errors without loading a network stack.
  module CLI
    def self.run(argv = ARGV)
      return command(argv.dup) if %w[-v --version -h --help].include?(argv.first)

      options = Parser.parse_options(argv)
      require_relative "../github_changelog_generator"
      ChangelogGenerator.new(options: options).run
    rescue ParserError, ChangelogGeneratorError => e
      abort "Error: #{e.message}"
    end

    def self.command(args)
      case args.shift
      when "-v", "--version"
        raise ParserError, "Use --version on its own." unless args.empty?

        puts "Version: #{VERSION}"
      else
        raise ParserError, "Use --help with at most one topic, e.g. --help releases." if args.size > 1

        puts Help.render(args.first)
      end
    end
  end
end
