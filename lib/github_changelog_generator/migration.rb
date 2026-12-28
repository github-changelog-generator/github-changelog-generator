# frozen_string_literal: true

module GitHubChangelogGenerator
  # Replacement hints never interpolate values from argv, project files or Rake.
  module Migration
    HINTS = {
      "user project -u -p" => "--repo OWNER/REPO",
      "token -t" => "the CHANGELOG_GITHUB_TOKEN environment variable",
      "base -b" => "--history HISTORY.md and an explicit lower bound such as --after v1",
      "no-base" => "the default without --history",
      "config-file" => "--config FILE or --no-config",
      "since-tag" => "--after v1",
      "due-tag" => "--before v3",
      "between-tags" => "--after v1 --through v3",
      "last-tags l la" => "--latest 3 (add --pending to include new changes)",
      "skip-empty-releases" => "--skip-empty",
      "unreleased-only" => "--pending",
      "unreleased" => "--all --pending",
      "no-unreleased" => "--all or another tagged selection without --pending",
      "no-skip-empty-releases" => "--no-skip-empty",
      "future-release" => "--next v2 (add --all to include tags)",
      "release-branch" => "--branch main",
      "include-tags-regex" => "--match-tags '^v'",
      "exclude-tags-regex" => "--ignore-tags 'rc'",
      "exclude-tags" => "--ignore-tags '^(v1|v2)$' with regex metacharacters escaped",
      "issues pull-requests pulls" => "--items all, issues, prs or summaries",
      "no-issues" => "--items prs",
      "no-pull-requests" => "--items issues",
      "no-issues-wo-labels" => "--unlabeled prs",
      "no-pr-wo-labels" => "--unlabeled issues",
      "no-filter-by-milestone" => "--milestones ignore",
      "no-issues-of-open-milestones" => "--milestones closed",
      "no-author" => "--authors none",
      "issues-wo-labels pr-wo-labels add-issues-wo-labels add-pr-wo-labels" => "--unlabeled all, issues, prs or none",
      "filter-by-milestone filter-issues-by-milestone issues-of-open-milestones" => "--milestones match, closed or ignore",
      "configure-sections" => %q(--sections '{"defaults":false,"fixes":{"labels":["bug"]}}'),
      "add-sections" => %q(--sections '{"docs":{"labels":["docs"]}}'),
      "header-label" => "--header '# Changes'",
      "unreleased-label" => "--pending (fixed Unreleased heading) or --next v2",
      "front-matter frontmatter" => "--preamble TEXT for literal text or --front-matter-json JSON",
      "-f" => "--date-format FORMAT",
      "author usernames-as-github-logins contributors-on-own-line" => "--authors links, logins, links-below, logins-below or none",
      "since-commit" => "--after v1 --incremental for fewer event requests. Commit history is always complete",
      "http-cache no-http-cache cache-file" => "the default without HTTP caching or --commit-cache DIR for SHA lookups",
      "cache-log" => "--verbose for progress on stderr",
      "github-endpoint" => "--github-api URL",
      "require" => "Ruby require in your Rakefile for trusted extensions",
      "help-all" => "--help all"
    }.each_with_object({}) do |(names, hint), result|
      names.split.each { |name| result[name] = hint }
    end.freeze

    def self.hint(name)
      HINTS[name] || section_hint(name)
    end

    def self.section_hint(name)
      match = /\A(summary|breaking|enhancement|bugs?|deprecated|removed|security|issues?|pr|merge)-(labels?|prefix)\z/.match(name)
      return unless match

      section = { "bug" => "bugs", "enhancement" => "enhancements", "issue" => "issues", "pr" => "merged", "merge" => "merged" }.fetch(match[1], match[1])
      field = match[2] == "labels" ? '"labels":["fix"]' : '"prefix":"Heading"'
      %(--sections '{"#{section}":{#{field}}}')
    end

    def self.unknown!(name)
      if (replacement = hint(name))
        switch = name.start_with?("-") ? name : "--#{name}"
        raise ParserError, "#{switch} was removed. Use #{replacement}."
      end

      raise ParserError, "Unknown option or unexpected argument. Use exact names, e.g. --tag v1. See --help all."
    end
  end
end
