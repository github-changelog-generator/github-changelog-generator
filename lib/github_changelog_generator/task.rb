# frozen_string_literal: true

require "rake"
require "rake/tasklib"
require "github_changelog_generator"

module GitHubChangelogGenerator
  class RakeTask < ::Rake::TaskLib
    include ::Rake::DSL if defined?(::Rake::DSL)

    OPTIONS = %w[ user project token date_format date_offset output
                  issue_line_date issue_links exclude_pr_authors sort_prs_by_merge_date
                  bug_prefix enhancement_prefix issue_prefix
                  header merge_prefix issues
                  add_issues_wo_labels add_pr_wo_labels
                  pulls filter_issues_by_milestone author
                  unreleased_only unreleased unreleased_label last_tags skip_empty_releases
                  compare_link include_labels exclude_labels exclude_converted_issues
                  bug_labels enhancement_labels include_tags_regex
                  between_tags exclude_tags exclude_tags_regex since_tag incremental max_issues
                  github_site github_endpoint simple_list
                  future_release release_branch verbose release_url
                  base configure_sections add_sections http_cache commit_cache]

    attr_accessor :config_file

    OPTIONS.each do |o|
      attr_accessor o.to_sym
    end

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
