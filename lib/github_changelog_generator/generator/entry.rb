# frozen_string_literal: true

require "uri"
require_relative "section"
require_relative "../section_rules"

module GitHubChangelogGenerator
  # This class generates the content for a single changelog entry. An entry is
  # generally either for a specific tagged release or the collection of
  # unreleased changes.
  #
  # An entry is comprised of header text followed by a series of sections
  # relating to the entry.
  #
  # @see GitHubChangelogGenerator::Generator
  # @see GitHubChangelogGenerator::Section
  class Entry
    attr_reader :content

    def initialize(options = Options.new({}))
      @content = ""
      @options = options.is_a?(Options) ? options : Options.new(options)
    end

    # Generates log entry with header and body
    #
    # @param [Array] pull_requests List or PR's in new section
    # @param [Array] issues List of issues in new section
    # @param [String] newer_tag_name Name of the newer tag. Could be nil for `Unreleased` section.
    # @param [String] newer_tag_link Name of the newer tag. Could be "HEAD" for `Unreleased` section.
    # @param [Time] newer_tag_time Time of the newer tag
    # @param [Hash, nil] older_tag_name Older tag, used for the links. Could be nil for last tag.
    # @return [String] Ready and parsed section content.
    def generate_entry_for_tag(pull_requests, issues, newer_tag_name, newer_tag_link, newer_tag_time, older_tag_name, tagged: true) # rubocop:disable Metrics/ParameterLists
      create_sections

      body = generate_body(pull_requests, issues)
      @content = if tagged && @options[:skip_empty] && body.blank?
                   ""
                 else
                   generate_header(newer_tag_name, newer_tag_link, newer_tag_time, older_tag_name, dated: tagged || !@options[:next].nil?) + body
                 end
    end

    # Classification is the same in every item mode. Formatting a summary
    # as a body or a list item does not change which rule wins.
    def summaries(items)
      create_sections
      items.select { |item| matching_section(item)&.name == "summary" }
    end

    def format_date(time)
      time = time.getlocal(@options[:date_offset]) if @options[:date_offset]
      time.strftime(@options[:date_format])
    end

    def line_labels_for(issue)
      labels = if @options[:issue_line_labels] == ["ALL"]
                 issue["labels"]
               else
                 issue["labels"].select { |label| @options[:issue_line_labels].include?(label["name"]) }
               end
      labels.map do |label|
        url = if @options[:user] && @options[:project]
                "#{project_url}/labels/#{encode_component(label['name'])}"
              else
                label.fetch("url").sub("api.github.com/repos", "github.com")
              end
        " [[#{link_text(label['name'])}](#{url})]"
      end.join
    end

    private

    def project_url
      site = @options.fetch(:github_site, "https://github.com").delete_suffix("/")
      "#{site}/#{@options[:user]}/#{@options[:project]}"
    end

    def encode_component(value)
      URI.encode_www_form_component(value).gsub("+", "%20")
    end

    def encode_ref(ref)
      ref.split("/").map { |part| encode_component(part) }.join("/")
    end

    def link_text(name)
      name.gsub(/[\[\]\\]/) { |character| "\\#{character}" }
    end

    # Creates section objects for this entry.
    # @return [Nil]
    def create_sections
      @sections = parse_sections(SectionRules.definitions(@options.fetch(:sections, {})))
    end

    def parse_sections(definitions)
      definitions.map do |name, rule|
        Section.new(name: name, prefix: rule["prefix"], labels: rule["labels"], body_only: rule["body_only"], options: @options)
      end
    end

    # Generates header text for an entry.
    #
    # @param [String] newer_tag_name The name of a newer tag
    # @param [String] newer_tag_link Used for URL generation. Could be same as #newer_tag_name or some specific value, like HEAD
    # @param [Time] newer_tag_time Time when the newer tag was created
    # @param [String] older_tag_name The name of an older tag; used for URLs.
    # @param [Boolean] dated Whether to display the release date.
    # @return [String] Header text content.
    def generate_header(newer_tag_name, newer_tag_link, newer_tag_time, older_tag_name, dated:)
      ref = encode_ref(newer_tag_link)
      release_url = if @options[:release_url]
                      format(@options[:release_url], ref)
                    else
                      "#{project_url}/tree/#{ref}"
                    end
      date = dated ? " (#{format_date(newer_tag_time)})" : ""
      header = +"## [#{link_text(newer_tag_name)}](#{release_url})#{date}\n\n"

      if @options[:compare_link] && older_tag_name
        # Generate compare link
        header += "[Full Changelog](#{project_url}/compare/#{encode_ref(older_tag_name)}...#{ref})\n\n"
      end

      header
    end

    # Generates complete body text for a tag (without a header)
    #
    # @param [Array] pull_requests
    # @param [Array] issues
    # @return [String] Content generated from sections of sorted issues & PRs.
    def generate_body(pull_requests, issues)
      sort_into_sections(pull_requests, issues)
      @sections.map(&:generate_content).join
    end

    # Sorts issues and PRs into entry sections by labels and lack of labels.
    #
    # @param [Array] pull_requests
    # @param [Array] issues
    # @return [Nil]
    def sort_into_sections(pull_requests, issues)
      assign_items(issues, @options[:issues])
      pull_requests = pull_requests.sort_by { |pr| [pr["merged_at"], pr["number"]] }.reverse if @options[:sort_prs_by_merge_date]
      assign_items(pull_requests, @options[:pulls])
    end

    def matching_section(item)
      labels = item["labels"].map { |label| label["name"] }
      @sections.find { |section| (section.labels & labels).any? }
    end

    def assign_items(items, include_ordinary)
      unmapped = []
      items.each do |item|
        section = matching_section(item)
        next unless include_ordinary || section&.name == "summary"

        (section ? section.issues : unmapped) << item
      end
      add_unmapped_section(unmapped)
    end

    # Creates a section for issues/PRs with no labels or no mapped labels.
    #
    # @param [Array] issues
    # @return [Nil]
    def add_unmapped_section(issues)
      unless issues.empty?
        # Distinguish between issues and pull requests
        if issues.first.key?("pull_request")
          name = "merged"
          add_wo_labels = @options[:add_pr_wo_labels]
        else
          name = "issues"
          add_wo_labels = @options[:add_issues_wo_labels]
        end
        add_issues = if add_wo_labels
                       issues
                     else
                       # Only add unmapped issues
                       issues.select { |issue| issue["labels"].any? }
                     end
        unless add_issues.empty?
          prefix = @options.dig(:sections, name, "prefix") || SectionRules::FALLBACKS.fetch(name)
          merged = Section.new(name: name, prefix: prefix, labels: [], issues: add_issues, options: @options)
          @sections << merged
        end
      end
      nil
    end
  end
end
