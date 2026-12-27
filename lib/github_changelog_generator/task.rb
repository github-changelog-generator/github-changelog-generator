# frozen_string_literal: true

require "rake"
require "rake/tasklib"
require "github_changelog_generator"

module GitHubChangelogGenerator
  class RakeTask < ::Rake::TaskLib
    include ::Rake::DSL if defined?(::Rake::DSL)

    OPTIONS = (Options::KNOWN_OPTIONS - [:config_file]).map(&:to_s).freeze

    attr_accessor :config_file
    attr_writer(*OPTIONS)
    # Keep Kernel#require available to task definitions.
    attr_reader(*(OPTIONS - ["require"]))

    # Public: Initialise a new GitHubChangelogGenerator::RakeTask.
    #
    # Example
    #
    #   GitHubChangelogGenerator::RakeTask.new
    def initialize(*args, &task_block)
      super()
      @name = args.shift || :changelog

      define(args, &task_block)
    end

    def define(args, &task_block)
      desc "Generate a Changelog from GitHub"

      yield(*[self, args].slice(0, task_block.arity)) if task_block

      # clear any (auto-)pre-existing task
      Rake::Task[@name].clear if Rake::Task.task_defined?(@name)

      task @name do
        options = Parser.default_options
        options[:config_file] = config_file unless config_file.nil?
        FileParserChooser.new(options).parse!([]) if options[:config_file]

        OPTIONS.each do |o|
          v = instance_variable_get("@#{o}")
          options[o.to_sym] = v unless v.nil?
        end
        abort "user and project are required." unless options[:user] && options[:project]
        generator = Generator.new options

        log = generator.compound_changelog

        output_filename = options[:output].to_s
        File.open(output_filename, "w") { |file| file.write(log) }
        puts "Done!"
        puts "Generated log placed in #{File.absolute_path(output_filename)}"
      end
    end
  end
end
