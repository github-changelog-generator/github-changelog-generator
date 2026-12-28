# frozen_string_literal: true

module GitHubChangelogGenerator
  ParserError = Class.new(StandardError)

  # The public vocabulary. CLI, project file, Rake, help and man all use these
  # definitions. Internal rendering keys are deliberately not public settings.
  module Settings
    Definition = Struct.new(:key, :type, :argument, :description, :short) do
      def name
        key.to_s.tr("_", "-")
      end

      def syntax
        prefix = short ? "-#{short}, " : ""
        negative = type == :boolean ? "[no-]" : ""
        ["#{prefix}--#{negative}#{name}", argument].compact.join(" ")
      end
    end

    def self.option(*args)
      Definition.new(*args).freeze
    end

    TOPICS = {
      "releases" => [
        option(:all, :flag, nil, "All tagged releases (the default without a selection)."),
        option(:latest, :count, "[N]", "Newest N matching tags, default 1. Count before skipping empty entries."),
        option(:tag, :tag, "TAG", "One exact Git tag, including names like 0 or 1."),
        option(:from, :tag, "TAG", "Start at this tag, inclusive."),
        option(:after, :tag, "TAG", "Start after this tag, exclusive."),
        option(:through, :tag, "TAG", "End at this tag, inclusive."),
        option(:before, :tag, "TAG", "End before this tag, exclusive."),
        option(:pending, :flag, nil, "Pending issues and untagged branch merges, headed Unreleased. Add --all for history."),
        option(:next, :tag, "TAG", "Pending changes under a new tag name, even if empty. Creates no tag."),
        option(:match_tags, :pattern, "REGEX", "Show only matching tag names. Hidden tags still bound releases."),
        option(:ignore_tags, :pattern, "REGEX", "Hide matching tag names, even if they match --match-tags."),
        option(:skip_empty, :boolean, nil, "Hide tagged entries with no rendered body (default off).")
      ],
      "files" => [
        option(:repo, :repo, "OWNER/REPO", "GitHub repository (default from Git remote).", "r"),
        option(:output, :string, "FILE", "Replace FILE on success. Default - for stdout. CLI or Rake only.", "o"),
        option(:history, :string, "FILE", "Append notes without inferring a tag. Requires CLI, Rake or explicit --config."),
        option(:config, :string, "FILE", "Read a trusted FILE instead of .github_changelog_generator. CLI or Rake only."),
        option(:no_config, :flag, nil, "Ignore the project file. CLI or Rake only.")
      ],
      "items" => [
        option(:items, %w[all issues prs summaries], "MODE", "Include all (default), issues, prs or summaries. Keep release summaries in every mode."),
        option(:include_labels, :list, "LIST", "Require at least one of these GitHub labels on labeled items."),
        option(:exclude_labels, :list, "LIST", "Replace excluded labels. Use an empty list to clear defaults."),
        option(:unlabeled, %w[all issues prs none], "MODE", "Keep unlabeled items of type all (default), issues, prs or none."),
        option(:exclude_pr_authors, :list, "LIST", "Omit PRs by GitHub login, ignoring case."),
        option(:exclude_converted_issues, :boolean, nil, "Check for conversions to discussions (extra requests, default off)."),
        option(:milestones, %w[match closed ignore], "MODE", "Match closed milestones to tags (match, default), also drop open items (closed), or ignore milestones (ignore).")
      ],
      "format" => [
        option(:header, :text, "TEXT", "Document heading (default # Changelog). Empty hides it."),
        option(:preamble, :text, "TEXT", "Literal text before the heading, including any line breaks."),
        option(:front_matter_json, :json, "JSON", "Convert a JSON object to YAML front matter."),
        option(:sections, :sections, "JSON", "Edit headings and label rules by name. Set defaults to false to replace rules."),
        option(:simple_list, :boolean, nil, "Hide section headings (default off)."),
        option(:date_format, :string, "FORMAT", "Ruby strftime format (default %Y-%m-%d)."),
        option(:date_offset, :offset, "OFFSET", "Display dates at a signed UTC offset such as -08:00 (default UTC)."),
        option(:compare_link, :boolean, nil, "Link to the comparison (default on)."),
        option(:release_url, :template, "URL", "Override release URLs with a template containing one %s for the ref."),
        option(:issue_links, :boolean, nil, "Link issue and PR numbers (default on)."),
        option(:issue_line_date, :boolean, nil, "Show issue closing or PR merge dates (default off)."),
        option(:issue_line_body, :boolean, nil, "Show the first line of each description (default off)."),
        option(:issue_line_labels, :list, "LIST", "Show selected labels or ALL (default none)."),
        option(:sort_prs_by_merge_date, :boolean, nil, "Show newest merges first per section (default off)."),
        option(:authors, %w[links logins none links-below logins-below], "STYLE", "PR credit style: links (default), logins, none, links-below or logins-below.")
      ],
      "fetch" => [
        option(:branch, :string, "BRANCH", "Load BRANCH for PRs and comparisons. All repository tags remain eligible."),
        option(:incremental, :boolean, nil, "Skip older event lookups with --after (default off)."),
        option(:max_issues, :count, "N", "Stop after the page reaching N issues and PRs. Results may be incomplete."),
        option(:commit_cache, :string, "DIR", "Cache full SHA lookups for up to 24 hours in a private directory. Off by default."),
        option(:github_site, :url, "URL", "GitHub Enterprise HTTPS web address."),
        option(:github_api, :url, "URL", "GitHub Enterprise HTTPS API endpoint."),
        option(:ssl_ca_file, :string, "PATH", "CA bundle. Overrides SSL_CA_FILE."),
        option(:verbose, :boolean, nil, "Print progress to stderr (default off).")
      ]
    }.freeze
    DEFINITIONS = TOPICS.values.flatten.to_h { |option| [option.key, option] }.freeze
    CALLER_ONLY = %i[config no_config output].freeze
    EXPLICIT_ONLY = %i[github_api github_site ssl_ca_file commit_cache history].freeze
    RANGE = %i[from after through before].freeze
    SELECTION = (%i[all latest tag pending next] + RANGE).freeze
  end
end
