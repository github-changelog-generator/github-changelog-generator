# frozen_string_literal: true

require_relative "../octo_fetcher"
require_relative "../release_selection"
require_relative "generator_fetcher"
require_relative "generator_processor"
require_relative "generator_tags"
require_relative "entry"
require_relative "section"

module GitHubChangelogGenerator
  # Fetch the complete tag history, assign issues and PRs once, then
  # render only the requested release windows.
  # @see GitHubChangelogGenerator::Entry
  # @see GitHubChangelogGenerator::Section
  class Generator
    attr_reader :options, :sorted_tags

    CREDIT_LINE = <<~CREDIT
      \\* *This Changelog was automatically generated \
      by [github_changelog_generator]\
      (https://github.com/github-changelog-generator/github-changelog-generator)*
    CREDIT

    def initialize(options = {})
      @options        = options
      @tag_times_hash = {}
      @fetcher        = GitHubChangelogGenerator::OctoFetcher.new(options)
      @selection      = ReleaseSelection.new(options)
    end

    # Main function to start changelog generation
    #
    # @return [String] Generated changelog file
    def compound_changelog
      @selection.validate!
      history = read_history if options[:history]
      Sync do
        fetch_and_filter_tags
        fetch_issues_and_pr
        log = generate_entries
        log << remove_old_fixed_string(history) if history
        insert_fixed_string(log)
      end
    rescue Octokit::Error, Faraday::Error, JSON::ParserError => e
      raise ChangelogGeneratorError, "GitHub request failed (#{e.class}). Check --repo, --branch, access and API limits.", cause: nil
    end

    private

    def read_history
      Reader.read_text(options[:history])
    rescue ArgumentError, SystemCallError
      raise ChangelogGeneratorError, "Cannot read --history FILE. Check the path and encoding."
    end

    def generate_entries
      entries = +""
      entries << generate_entry_between_tags(@sorted_tags.first, nil) if @selection.pending?
      @release_pairs.each { |older, newer| entries << generate_entry_between_tags(older, newer) }
      raise ChangelogGeneratorError, "No entries to write. Check --skip-empty or use --next TAG to draft an empty release." if entries.empty?

      entries
    end

    # Generate log only between 2 specified tags
    # @param [String] older_tag all issues before this tag date will be excluded. May be nil, if it's first tag
    # @param [String] newer_tag all issue after this tag will be excluded. May be nil for unreleased section
    def generate_entry_between_tags(older_tag, newer_tag)
      filtered_issues, filtered_pull_requests = filter_issues_for_tags(newer_tag, older_tag)

      return +"" if newer_tag.nil? && !options[:next] && filtered_issues.empty? && filtered_pull_requests.empty?

      newer_tag_link, newer_tag_name, newer_tag_time = detect_link_tag_time(newer_tag)

      older_tag_name = comparison_ref(older_tag, newer_tag) if options[:compare_link]

      Entry.new(options).generate_entry_for_tag(filtered_pull_requests, filtered_issues, newer_tag_name, newer_tag_link, newer_tag_time, older_tag_name, tagged: !newer_tag.nil?)
    end

    # Filters issues and pull requests based on, respectively, `actual_date`
    # and first tag containing the merge commit. `actual_date` is the detected form of
    # `closed_at` based on merge event SHA commit times.
    #
    # @return [Array] filtered issues and pull requests
    def filter_issues_for_tags(newer_tag, older_tag)
      filtered_pull_requests = filter_by_tag(@pull_requests, newer_tag)
      filtered_issues        = delete_by_time(@issues, "actual_date", older_tag, newer_tag)

      newer_tag_name = newer_tag.nil? ? nil : newer_tag["name"]

      if options[:filter_issues_by_milestone]
        # delete excess irrelevant issues (according milestones). Issue #22.
        filtered_issues = filter_by_milestone(filtered_issues, newer_tag_name, @issues)
        filtered_pull_requests = filter_by_milestone(filtered_pull_requests, newer_tag_name, @pull_requests)
      end
      [filtered_issues, filtered_pull_requests]
    end

    # Fetches @pull_requests and @issues and filters them based on options.
    #
    # @return [Nil] No return.
    def fetch_issues_and_pr
      issues, pull_requests = @fetcher.fetch_closed_issues_and_pr

      pull_requests = Entry.new(options).summaries(pull_requests) unless options[:pulls]
      @pull_requests = get_filtered_pull_requests(pull_requests)

      issues = Entry.new(options).summaries(issues) unless options[:issues]
      @issues = get_filtered_issues(issues)

      compare_releases = options[:compare_link] && @release_pairs&.any?
      @release_history = @fetcher.release_history(@sorted_tags) if @pull_requests.any? || compare_releases
      skip_previous_entries if options[:incremental]
      fetch_events_for_issues_and_pr
      detect_actual_closed_dates(@issues)
      prs_left = add_first_occurring_tag_to_prs(@release_history, @pull_requests)

      # PRs in prs_left will be untagged, not in release branch, and not
      # rebased. They should not be included in the changelog as they probably
      # have been merged to a branch other than the release branch.
      @pull_requests -= prs_left
      nil
    end

    def skip_previous_entries
      boundary = @sorted_tags.find { |tag| tag["name"] == options[:after] }

      cutoff = get_time_of_tag(boundary)
      @issues.reject! { |issue| unchanged_before_tag?(issue, cutoff) }
      return if @pull_requests.empty?

      # A PR merged into a feature branch before the cutoff may ship later.
      included = @release_history.commits_in(boundary)
      @pull_requests.reject! do |pr|
        unchanged_before_tag?(pr, cutoff) && included.include?(pr["merge_commit_sha"])
      end
    end

    def unchanged_before_tag?(item, cutoff)
      milestone = item["milestone"]
      return false if options[:filter_issues_by_milestone] && milestone && find_tag_for_milestone(milestone)

      updated = item["updated_at"]
      updated.is_a?(Time) && updated < cutoff
    end

    # CLI arguments and configuration values can still be in the local
    # encoding after Reader has converted the base file to UTF-8.
    def template_text(key)
      value = @options[key]
      return unless value

      # Under LC_ALL=C, Ruby may tag UTF-8 arguments as binary or US-ASCII.
      if [Encoding::BINARY, Encoding::US_ASCII].include?(value.encoding)
        utf8 = value.dup.force_encoding(Encoding::UTF_8)
        return utf8 if utf8.valid_encoding?
      end
      value.encode(Encoding::UTF_8)
    end

    # Strip only the generated wrapper around a base file. The same strings
    # can appear in handwritten notes, code examples and release summaries.
    # @param log [String] Old lines are fixed
    def remove_old_fixed_string(log)
      frontmatter = template_text(:frontmatter)
      header = template_text(:header)
      if frontmatter.present?
        # An unterminated literal preamble can also be a prefix of handwritten text.
        boundary = header.present? ? /#{Regexp.escape(header)}(?:\r?\n|## |\z)/ : /## \[/
        suffix = frontmatter.end_with?("\n") ? // : /(?=#{boundary})/
        log.sub!(/\A(?:[ \t]*\r?\n)*#{Regexp.escape(frontmatter)}#{suffix}/, "")
      end
      if header.present?
        # Older output may have repeated headers or no break before the first release.
        log.sub!(/\A(?:[ \t]*\r?\n)*(?:#{Regexp.escape(header)}(?:(?:\r?\n){1,2}|(?=## )|\z))+/, "")
      end
      credit = /(?:\A|(?:\r?\n){1,2})#{Regexp.escape(CREDIT_LINE.chomp)}(?:\r?\n[ \t]*)*\z/
      log.sub!(credit, "") while log.match?(credit)
      log
    end

    # Add template messages to given string. Previously added
    # messages of the same wording are removed.
    # @param log [String]
    def insert_fixed_string(log)
      ins = template_text(:frontmatter) || +""
      header = template_text(:header)
      ins += "#{header}\n\n" if header.present?
      log.insert(0, ins)
      log += "\n\n#{CREDIT_LINE}"
      log
    end
  end
end
