# frozen_string_literal: true

require "delegate"
require_relative "settings"

module GitHubChangelogGenerator
  class Options < SimpleDelegator
    UnsupportedOptionError = Class.new(ArgumentError)

    # Renderer state is separate from the public settings accepted by Values.
    KNOWN_OPTIONS = (Settings::DEFINITIONS.keys + %i[
      user project issues pulls add_issues_wo_labels add_pr_wo_labels
      author usernames_as_github_logins contributors_on_own_line
      filter_issues_by_milestone issues_of_open_milestones frontmatter unreleased_label
    ]).freeze

    def initialize(values)
      super(values)
      unknown = values.keys - KNOWN_OPTIONS
      raise UnsupportedOptionError, unknown.inspect unless unknown.empty?
    end

    def []=(key, val)
      raise UnsupportedOptionError, key.inspect unless KNOWN_OPTIONS.include?(key)

      __getobj__[key] = val
    end

    def to_hash
      __getobj__
    end

    def write_to_file?
      !self[:output].to_s.empty? && self[:output] != "-"
    end
  end
end
