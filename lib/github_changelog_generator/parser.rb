# frozen_string_literal: true

require "yaml"
require_relative "options"
require_relative "argv_parser"
require_relative "parser_file"
require_relative "release_selection"
require_relative "git_remote"

module GitHubChangelogGenerator
  class Parser
    class << self
      def parse_options(argv = ARGV)
        resolve(ArgvParser.new.parse!(argv))
      end

      def resolve(overrides)
        raise ParserError, "Choose --config FILE or --no-config." if overrides[:config] && overrides[:no_config]

        file = ParserFile.read(overrides)
        values = combine(file, overrides)
        validate!(values)
        options = default_options
        options.merge!(values)
        apply_repository(options)
        apply_modes(options)
        options
      end

      def default_options
        Options.new(
          date_format: "%Y-%m-%d", output: "-", header: "# Changelog",
          issues: true, pulls: true, add_issues_wo_labels: true, add_pr_wo_labels: true,
          filter_issues_by_milestone: true, issues_of_open_milestones: true,
          author: true, unreleased_label: "Unreleased", compare_link: true, issue_links: true,
          exclude_labels: ["duplicate", "question", "invalid", "wontfix", "Duplicate", "Question", "Invalid", "Wontfix", "Meta: Exclude From Changelog"],
          issue_line_labels: [], simple_list: false, verbose: false,
          incremental: false, contributors_on_own_line: false
        )
      end

      private

      # Never inherit half a range or an implicit pending entry. Warn if the
      # caller replaces a selector with a different kind of selection.
      def combine(file, overrides)
        selection = Settings::SELECTION
        unless (overrides.keys & selection).empty?
          warn "Command selection replaces the project release selection. Specify both range bounds if needed." unless ((file.keys & selection) - overrides.keys).empty?
          file = file.except(*selection)
        end
        file.merge(overrides)
      end

      def validate!(values)
        ReleaseSelection.new(values).validate!
        raise ParserError, "Choose --preamble TEXT or --front-matter-json JSON." if values[:preamble] && values[:front_matter_json]
        raise ParserError, "--history requires an existing file, e.g. --history HISTORY.md." if values[:history] && !File.file?(values[:history])

        validate_output!(values)
      end

      def validate_output!(values)
        path = values[:output]
        return unless path && path != "-"

        raise ParserError, "Output cannot be a symbolic link. Use -o preview.md." if File.symlink?(path)

        sources = [values[:history], values.fetch(:config, ParserFile::DEFAULT), ca_file(values)].compact
        raise ParserError, "Output must differ from input files. Use -o preview.md." if sources.any? { |source| File.expand_path(source) == File.expand_path(path) || File.identical?(source, path) }
        return if File.directory?(File.dirname(path)) && (!File.exist?(path) || File.file?(path))

        raise ParserError, "Invalid output path. Use -o preview.md or -o -."
      end

      def ca_file(values)
        values[:ssl_ca_file] || ENV["SSL_CA_FILE"] || File.expand_path("ssl_certs/cacert.pem", __dir__)
      end

      public :validate_output!, :ca_file

      def apply_repository(options)
        if options[:repo]
          options[:user], options[:project] = options[:repo].split("/")
        else
          remote = GitRemote.user_and_project(github_site: options[:github_site])
          raise ParserError, "No GitHub remote found. Use --repo OWNER/REPO." unless remote

          options.merge!(remote)
        end
      end

      def apply_modes(options)
        options[:issues] = %w[all issues].include?(options.fetch(:items, "all"))
        options[:pulls] = %w[all prs].include?(options.fetch(:items, "all"))
        options[:add_issues_wo_labels] = %w[all issues].include?(options.fetch(:unlabeled, "all"))
        options[:add_pr_wo_labels] = %w[all prs].include?(options.fetch(:unlabeled, "all"))
        options[:filter_issues_by_milestone] = options[:milestones] != "ignore"
        options[:issues_of_open_milestones] = options[:milestones] != "closed"
        style = options.fetch(:authors, "links")
        options[:author] = style != "none"
        options[:usernames_as_github_logins] = style.start_with?("logins")
        options[:contributors_on_own_line] = style.end_with?("-below")
        options[:frontmatter] = options[:front_matter_json] ? "#{options[:front_matter_json].to_yaml}---\n" : options[:preamble]
      end
    end
  end
end
