# frozen_string_literal: true

require "optparse"
require_relative "version"

module GitHubChangelogGenerator
  class ArgvParser
    attr_reader :options

    def initialize(options = {})
      @options = options
    end

    def parse!(argv)
      parser.parse(argv)
    rescue OptionParser::ParseError => e
      warn e.message
      Kernel.abort("Run github_changelog_generator --help for examples or --help-all for all options.")
    end

    SHORT_HELP = <<~HELP
      Usage: github_changelog_generator [options]
      Uses your Git remote. By default, generation overwrites CHANGELOG.md.
      Set CHANGELOG_GITHUB_TOKEN for authentication.

      Examples
        github_changelog_generator -o preview.md
        github_changelog_generator --latest -o latest.md
      Repository and files
        -u, --user OWNER          GitHub user or organization
        -p, --project REPO        Repository name
        -o, --output FILE         Write Markdown to FILE
        -b, --base FILE           Append HISTORY.md by default. Use "" to skip it.
      Releases and tags
            --since-tag TAG       Start after TAG
            --last-tags N         Show N tagged releases plus any pending changes
            --no-unreleased       Omit pending changes
            --unreleased-only     Generate only pending changes, then append the base
            --future-release VER  Name the upcoming release
      Issues and pull requests
            --no-issues           Keep release summaries and merged PRs
            --no-pull-requests    Omit merged PRs
            --exclude-labels LIST Replace excluded labels with a comma-separated list

      Project defaults in .github_changelog_generator  |  All options with --help-all
    HELP

    def parser
      @parser ||= OptionParser.new do |opts| # rubocop:disable Metrics/BlockLength
        opts.banner = "Usage: github_changelog_generator [options]"
        opts.separator "Use -h for examples. LIST values are comma-separated."
        opts.separator ""
        opts.separator "Repository and files"
        opts.on("-u", "--user OWNER", "Owner or organization from Git remote.") do |last|
          options[:user] = last
        end
        opts.on("-p", "--project REPO", "Repository name from Git remote.") do |last|
          options[:project] = last
        end
        opts.on("-o", "--output FILE", "Overwrite FILE (default CHANGELOG.md). Use", "an empty path for standard output.") do |last|
          options[:output] = last
        end
        opts.on("--no-base", "Skip base history and tag inference.") do
          options[:base] = ""
        end
        opts.on("-b", "--base FILE", "Append older entries from FILE (default", "HISTORY.md) and infer a starting tag.") do |last|
          options[:base] = last
        end
        opts.on("--config-file FILE", "Read settings from FILE instead of", ".github_changelog_generator.") do |config_file|
          options[:config_file] = config_file
        end
        opts.on("-t", "--token TOKEN", "Prefer the CHANGELOG_GITHUB_TOKEN", "environment variable.") do |last|
          options[:token] = last
        end

        opts.separator ""
        opts.separator "Releases and tags"
        opts.on("--since-tag TAG", "Start after TAG, excluding TAG itself.") do |v|
          options[:since_tag] = v
        end
        opts.on("--due-tag TAG", "End before TAG, excluding TAG itself.") do |v|
          options[:due_tag] = v
        end
        opts.on("--last-tags N", "Show the last N tagged releases. Pending", "changes and base history are separate.") do |count|
          options[:last_tags] = count
        end
        # Preserve the unambiguous prefixes accepted before --latest was added.
        %w[l la].each { |prefix| opts.top.long[prefix] = opts.top.long.fetch("last-tags") }
        opts.on("--latest", "Show the latest selected tag without", "pending changes or base history.") do
          options[:last_tags] = "1"
          options[:unreleased] = false
          options[:unreleased_only] = false
          options[:base] = ""
        end
        opts.on("--[no-]skip-empty-releases", "Skip empty tags before counting releases.") do |value|
          options[:skip_empty_releases] = value
        end
        opts.on("--[no-]unreleased", "Include pending changes (default on).") do |v|
          options[:unreleased] = v
        end
        opts.on("--unreleased-only", "Generate only pending changes. Base", "history is still appended.") do |v|
          options[:unreleased_only] = v
        end
        opts.on("--future-release VERSION", "Name the upcoming release, even if empty.", "Hidden by --no-unreleased except", "with --unreleased-only.") do |future_release|
          options[:future_release] = future_release
        end
        opts.on("--release-branch BRANCH", "Use BRANCH for commit and PR matching.", "Tags from other branches may appear.") do |release_branch|
          options[:release_branch] = release_branch
        end
        opts.on("--include-tags-regex REGEX", "Select matching tags before exclusions.") do |last|
          options[:include_tags_regex] = last
        end
        opts.on("--exclude-tags LIST", Array, "Exclude exact tag names. Takes precedence", "over the exclusion regex.") do |list|
          options[:exclude_tags] = list
        end
        opts.on("--exclude-tags-regex REGEX", "Exclude matching tag names.") do |last|
          options[:exclude_tags_regex] = last
        end

        content_options(opts)
        section_options(opts)
        formatting_options(opts)
        fetching_options(opts)
        tool_options(opts)
      end
    end

    def self.banner
      new.parser.banner
    end

    private

    def content_options(opts)
      opts.separator ""
      opts.separator "Issues and pull requests"
      opts.on("--[no-]issues", "Include closed issues outside the release", "summary (default on).") do |v|
        options[:issues] = v
      end
      opts.on("--[no-]pull-requests", "Include merged PRs (default on).") do |v|
        options[:pulls] = v
      end
      opts.on("--include-labels LIST", Array, "Filter labeled issues and PRs. Unlabeled", "entries are kept by default.") do |list|
        options[:include_labels] = list
      end
      opts.on("--exclude-labels LIST", Array, "Replace excluded labels for both issues", "and PRs. See the manual for defaults.") do |list|
        options[:exclude_labels] = list
      end
      opts.on("--[no-]issues-wo-labels", "Include unlabeled issues (default on).") do |v|
        options[:add_issues_wo_labels] = v
      end
      opts.on("--[no-]pr-wo-labels", "Include unlabeled PRs (default on).") do |v|
        options[:add_pr_wo_labels] = v
      end
      opts.on("--exclude-pr-authors LIST", Array, "Exclude PRs by login, ignoring case.") do |logins|
        options[:exclude_pr_authors] = logins
      end
      opts.on("--[no-]exclude-converted-issues", "Check for conversions to discussions.", "Requires extra API requests.") do |value|
        options[:exclude_converted_issues] = value
      end
      opts.on("--[no-]filter-by-milestone", "Match milestones to tags (default on).") do |last|
        options[:filter_issues_by_milestone] = last
      end
      opts.on("--[no-]issues-of-open-milestones", "Keep issues in open milestones when", "filtering by milestone (default on).") do |v|
        options[:issues_of_open_milestones] = v
      end
    end

    def section_options(opts)
      opts.separator ""
      opts.separator "Sections and labels"
      opts.on("--add-sections JSON", "Append rules after the built-in sections.") do |v|
        options[:add_sections] = v
      end
      opts.on("--configure-sections JSON", "Replace the built-in section rules.") do |v|
        options[:configure_sections] = v
      end
      opts.on("--summary-label TEXT", "Release summary heading (default empty).") do |v|
        options[:summary_prefix] = v
      end
      opts.on("--summary-labels LIST", Array, "Labels for release summary bodies.") do |list|
        options[:summary_labels] = list
      end
      opts.on("--breaking-label TEXT", "Breaking changes heading.") do |v|
        options[:breaking_prefix] = v
      end
      opts.on("--breaking-labels LIST", Array, "Labels for breaking changes.") do |list|
        options[:breaking_labels] = list
      end
      opts.on("--enhancement-label TEXT", "Enhancements heading.") do |v|
        options[:enhancement_prefix] = v
      end
      opts.on("--enhancement-labels LIST", Array, "Labels for enhancements.") do |list|
        options[:enhancement_labels] = list
      end
      opts.on("--bugs-label TEXT", "Bug fixes heading.") do |v|
        options[:bug_prefix] = v
      end
      opts.on("--bug-labels LIST", Array, "Labels for bug fixes.") do |list|
        options[:bug_labels] = list
      end
      opts.on("--deprecated-label TEXT", "Deprecations heading.") do |v|
        options[:deprecated_prefix] = v
      end
      opts.on("--deprecated-labels LIST", Array, "Labels for deprecations.") do |list|
        options[:deprecated_labels] = list
      end
      opts.on("--removed-label TEXT", "Removals heading.") do |v|
        options[:removed_prefix] = v
      end
      opts.on("--removed-labels LIST", Array, "Labels for removals.") do |list|
        options[:removed_labels] = list
      end
      opts.on("--security-label TEXT", "Security fixes heading.") do |v|
        options[:security_prefix] = v
      end
      opts.on("--security-labels LIST", Array, "Labels for security fixes.") do |list|
        options[:security_labels] = list
      end
      opts.on("--issues-label TEXT", "Heading for other closed issues.") do |v|
        options[:issue_prefix] = v
      end
      opts.on("--pr-label TEXT", "Heading for other merged PRs.") do |v|
        options[:merge_prefix] = v
      end
    end

    def formatting_options(opts)
      opts.separator ""
      opts.separator "Markdown formatting"
      opts.on("--header-label TEXT", "Document heading (default # Changelog).") do |v|
        options[:header] = v
      end
      opts.on("--unreleased-label TEXT", "Pending heading (default Unreleased).") do |v|
        options[:unreleased_label] = v
      end
      opts.on("--front-matter JSON", "Convert JSON to YAML front matter.") do |v|
        require "yaml"
        options[:frontmatter] = "#{JSON.parse(v).to_yaml}---\n"
      end
      opts.on("--simple-list", "Hide section headings within releases.") do |v|
        options[:simple_list] = v
      end
      opts.on("-f", "--date-format FORMAT", "Date format (default %Y-%m-%d).") do |last|
        options[:date_format] = last
      end
      opts.on("--date-offset OFFSET", "Display dates at a fixed UTC offset,", "for example -08:00 or +05:30.") do |offset|
        options[:date_offset] = offset
      end
      opts.on("--[no-]compare-link", "Link to the full comparison (default on).") do |v|
        options[:compare_link] = v
      end
      opts.on("--release-url URL", "Release link template with %s for the tag.") do |url|
        options[:release_url] = url
      end
      opts.on("--[no-]issue-links", "Link issue and PR numbers (default on).") do |value|
        options[:issue_links] = value
      end
      opts.on("--[no-]issue-line-date", "Show issue closing or PR merge dates.") do |value|
        options[:issue_line_date] = value
      end
      opts.on("--[no-]issue-line-body", "Show the first line of each description.") do |value|
        options[:issue_line_body] = value
      end
      opts.on("--issue-line-labels LIST", Array, "Show selected labels or ALL.") do |list|
        options[:issue_line_labels] = list
      end
      opts.on("--[no-]sort-prs-by-merge-date", "Show newest merges first per section.") do |value|
        options[:sort_prs_by_merge_date] = value
      end
      opts.on("--[no-]author", "Credit PR authors (default on).") do |author|
        options[:author] = author
      end
      opts.on("--usernames-as-github-logins", "Show @logins instead of author links.") do |v|
        options[:usernames_as_github_logins] = v
      end
      opts.on("--contributors-on-own-line", "Italicize authors on a separate line.") do |v|
        options[:contributors_on_own_line] = v
      end
    end

    def fetching_options(opts)
      opts.separator ""
      opts.separator "Fetching and caching"
      opts.on("--[no-]incremental", "Skip older event lookups when a starting", "tag is known.") do |value|
        options[:incremental] = value
      end
      opts.on("--since-commit DATETIME", "Fetch commits since this date and time.") do |v|
        options[:since_commit] = v
      end
      opts.on("--max-issues N", Integer, "Stop after the page reaching N issues and", "PRs (default unlimited).") do |max|
        options[:max_issues] = max
      end
      opts.on("--[no-]http-cache", "Cache HTTP responses (default on).") do |http_cache|
        options[:http_cache] = http_cache
      end
      opts.on("--cache-file DIR", "HTTP cache directory.") do |cache_file|
        options[:cache_file] = cache_file
      end
      opts.on("--cache-log FILE", "HTTP cache log file.") do |cache_log|
        options[:cache_log] = cache_log
      end
      opts.on("--commit-cache DIR", "Cache full SHA lookups for up to 24 hours.") do |dir|
        options[:commit_cache] = dir
      end
    end

    def tool_options(opts)
      opts.separator ""
      opts.separator "GitHub Enterprise and tools"
      opts.on("--github-site URL", "GitHub Enterprise web address.") do |last|
        options[:github_site] = last
      end
      opts.on("--github-api URL", "GitHub Enterprise API endpoint.") do |last|
        options[:github_endpoint] = last
      end
      opts.on("--ssl-ca-file PATH", "CA bundle. Overrides SSL_CA_FILE.") do |ssl_ca_file|
        options[:ssl_ca_file] = ssl_ca_file
      end
      opts.on("--require LIST", Array, "Load trusted Ruby files before generation.") do |paths|
        options[:require] = paths
      end
      opts.on("--[no-]verbose", "Print settings and progress (default on).") do |v|
        options[:verbose] = v
      end
      opts.on("-v", "--version", "Print version number.") do |_v|
        puts "Version: #{GitHubChangelogGenerator::VERSION}"
        exit
      end
      opts.on("-h", "--help", "Show common options and examples.") do
        puts SHORT_HELP
        exit
      end
      opts.on("--help-all", "List all options by topic.") do
        puts opts
        exit
      end
    end
  end
end
