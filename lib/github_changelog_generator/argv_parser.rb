# frozen_string_literal: true

require_relative "help"
require_relative "values"
require_relative "version"

module GitHubChangelogGenerator
  # Exact tokens only. In particular, never interpret a misspelled switch as
  # an abbreviation, positional argument, or the previous option's value.
  class ArgvParser
    SWITCHES = Settings::DEFINITIONS.each_value.each_with_object({}) do |definition, switches|
      switches["--#{definition.name}"] = definition
      switches["-#{definition.short}"] = definition if definition.short
      switches["--no-#{definition.name}"] = definition if definition.type == :boolean
    end.freeze

    def parse!(argv)
      args = argv.dup
      raise ParserError, "Use the CLI for --help or --version." if %w[-v --version -h --help].include?(args.first)

      settings = Values.new
      until args.empty?
        token, inline = args.shift.split("=", 2)
        option = SWITCHES[token]
        Migration.unknown!(token.to_s.delete_prefix("--")) unless option
        settings.add(option.key, argument(option, token, inline, args))
      end
      settings.values
    end

    private

    def argument(option, token, inline, args)
      unless option.argument
        raise ParserError, "#{token} takes no value." if inline

        return option.type == :flag || !token.start_with?("--no-")
      end
      return inline if inline

      missing = args.empty? || switch?(option.key, args.first)
      return 1 if missing && option.key == :latest
      raise ParserError, "#{token} requires #{option.argument}. Use --#{option.name}=VALUE for a leading dash." if missing

      args.shift
    end

    def switch?(key, value)
      return false if value == "-" || !value.start_with?("-")

      !(%i[date_offset latest].include?(key) && value.match?(/\A-\d/))
    end
  end
end
