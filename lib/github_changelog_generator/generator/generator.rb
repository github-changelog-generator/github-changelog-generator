# frozen_string_literal: true

require_relative "../octo_fetcher"
require_relative "generator_fetcher"
require_relative "generator_processor"
require_relative "generator_tags"
require_relative "entry"
require_relative "section"

module GitHubChangelogGenerator
  # Default error for ChangelogGenerator
  class ChangelogGeneratorError < StandardError
  end

  # This class is the high-level code for gathering issues and PRs for a github
  # repository and generating a CHANGELOG.md file. A changelog is made up of a
  # series of "entries" of all tagged releases, plus an extra entry for the
  # unreleased changes. Entries are made up of various organizational
  # "sections," and sections contain the github issues and PRs.
  #
  # So the changelog contains entries, entries contain sections, and sections
  # contain issues and PRs.
  #
  # @see GitHubChangelogGenerator::Entry
  # @see GitHubChangelogGenerator::Section
  class Generator
    attr_accessor :options, :filtered_tags, :tag_section_mapping, :sorted_tags

    CREDIT_LINE = <<~CREDIT
      \\* *This Changelog was automatically generated \
      by [github_changelog_generator]\
      (https://github.com/github-changelog-generator/github-changelog-generator)*
    CREDIT

    # A Generator responsible for all logic, related with changelog generation from ready-to-parse issues
    #
    # Example:
    #   generator = GitHubChangelogGenerator::Generator.new
    #   content = generator.compound_changelog
    def initialize(options = {})
      @options        = options
      @tag_times_hash = {}
      @fetcher        = GitHubChangelogGenerator::OctoFetcher.new(options)
      @sections       = []
    end

    # Main function to start changelog generation
    #
    # @return [String] Generated changelog file
    def compound_changelog
      validate_output_options
      warn_about_ignored_options
      @options.load_custom_ruby_files

      Sync do
        fetch_and_filter_tags
        fetch_issues_and_pr

        log = if @options[:unreleased_only]
                generate_entry_between_tags(@filtered_tags[0], nil)
              else
                generate_entries_for_all_tags
              end
        if File.file?(@options[:base])
          base = Reader.read_text(@options[:base])
          log += remove_old_fixed_string(base)
        end
        log = insert_fixed_string(log)
        @log = log
      end
    end

    private

    # Check the effective options once, after CLI, configuration or Rake overrides.
    def warn_about_ignored_options
      warn "Warning: --exclude-tags overrides --exclude-tags-regex." if options[:exclude_tags] && options[:exclude_tags_regex]
      warn "Warning: --configure-sections overrides --add-sections." if conflicting_section_rules?

      if options[:unreleased_only]
        warn "Warning: --unreleased-only overrides --no-unreleased." if options[:unreleased] == false
        warn "Warning: --unreleased-only ignores --last-tags." if options[:last_tags]
      elsif !options[:unreleased] && options[:future_release]
        warn "Warning: --no-unreleased ignores --future-release."
      end
    end

    # An ignored setting may be false in a project file or Rake task.
    def conflicting_section_rules?
      %i[configure_sections add_sections].all? do |key|
        rules = options[key]
        (rules.is_a?(String) || rules.is_a?(Hash)) && !rules.empty?
      end
    end

    def validate_output_options
      offset = options[:date_offset]
      raise ChangelogGeneratorError, "--date-offset requires a signed UTC offset such as -08:00 or +05:30" unless offset.nil? || /\A[+-](?:[01]\d|2[0-3]):[0-5]\d\z/.match?(offset.to_s)

      count = options[:last_tags]
      raise ChangelogGeneratorError, "--last-tags requires a positive integer" unless count.nil? || /\A[1-9]\d*\z/.match?(count.to_s)
    end

    # Generate log only between 2 specified tags
    # @param [String] older_tag all issues before this tag date will be excluded. May be nil, if it's first tag
    # @param [String] newer_tag all issue after this tag will be excluded. May be nil for unreleased section
    def generate_entry_between_tags(older_tag, newer_tag)
      filtered_issues, filtered_pull_requests = filter_issues_for_tags(newer_tag, older_tag)

      return +"" if newer_tag.nil? && options[:future_release].blank? && filtered_issues.empty? && filtered_pull_requests.empty?

      newer_tag_link, newer_tag_name, newer_tag_time = detect_link_tag_time(newer_tag)

      # If the older tag is nil, go back in time from the latest tag and find
      # the SHA for the first commit.
      older_tag_name =
        if older_tag.nil?
          @fetcher.oldest_commit&.[]("sha")
        else
          comparison_tag(older_tag, newer_tag)["name"]
        end

      Entry.new(options).generate_entry_for_tag(filtered_pull_requests, filtered_issues, newer_tag_name, newer_tag_link, newer_tag_time, older_tag_name, tagged: !newer_tag.nil?)
    end

    # Filters issues and pull requests based on, respectively, `actual_date`
    # and `merged_at` timestamp fields. `actual_date` is the detected form of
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

    # The full cycle of generation for whole project
    # @return [String] All entries in the changelog
    def generate_entries_for_all_tags
      puts "Generating entry..." if options[:verbose]

      entries = generate_unreleased_entry

      # Limit rendered entries only. Keep the original history for comparisons,
      # milestone assignment and issue date windows.
      remaining = options[:last_tags]&.to_i
      @tag_section_mapping.each_value do |older_tag, newer_tag|
        entry = generate_entry_between_tags(older_tag, newer_tag)
        next if entry.empty?

        entries += entry
        remaining -= 1 if remaining
        break if remaining == 0
      end

      entries
    end

    def generate_unreleased_entry
      return +"" unless options[:unreleased]

      generate_entry_between_tags(@filtered_tags.first || @sorted_tags.last, nil)
    end

    # Fetches @pull_requests and @issues and filters them based on options.
    #
    # @return [Nil] No return.
    def fetch_issues_and_pr
      issues, pull_requests = @fetcher.fetch_closed_issues_and_pr

      @pull_requests = options[:pulls] ? get_filtered_pull_requests(pull_requests) : []

      issues = Entry.new(options).summary_issues(issues) unless options[:issues]
      @issues = get_filtered_issues(issues)

      compare_releases = options[:compare_link] && @filtered_tags.to_a.size > 1 && !options[:unreleased_only]
      @fetcher.fetch_tag_shas(@sorted_tags) if @pull_requests.any? || compare_releases
      skip_previous_entries if options[:incremental] && since_tag
      fetch_events_for_issues_and_pr
      detect_actual_closed_dates(@issues + @pull_requests)
      prs_left = add_first_occurring_tag_to_prs(@sorted_tags, @pull_requests)

      # PRs in prs_left will be untagged, not in release branch, and not
      # rebased. They should not be included in the changelog as they probably
      # have been merged to a branch other than the release branch.
      @pull_requests -= prs_left
      nil
    end

    def skip_previous_entries
      boundary = @filtered_tags.last
      return unless boundary && boundary["name"] == since_tag

      cutoff = get_time_of_tag(boundary)
      @issues.reject! { |issue| unchanged_before_tag?(issue, cutoff) }
      return if @pull_requests.empty?

      # A PR merged into a feature branch before the cutoff may ship later.
      @pull_requests.reject! do |pr|
        unchanged_before_tag?(pr, cutoff) && boundary["shas_in_tag"].include?(pr["merge_commit_sha"])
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
      log.sub!(/\A(?:[ \t]*\r?\n)*#{Regexp.escape(frontmatter)}/, "") if frontmatter.present?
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
