# frozen_string_literal: true

module GitHubChangelogGenerator
  # Validate fields used for attribution and rendering before filtering can
  # turn a missing value into an apparently successful partial changelog.
  module ResponseValidation
    private

    def validate_tag!(tag)
      return if text?(tag["name"]) && tag["commit"].is_a?(Hash) && text?(tag["commit"]["sha"])

      raise ChangelogGeneratorError, "Incomplete GitHub tag data."
    end

    def validate_issue!(issue)
      raise ChangelogGeneratorError, "Missing GitHub issue closing date." unless issue["closed_at"].is_a?(Time)
      raise ChangelogGeneratorError, "Incomplete GitHub issue data." unless issue["number"].is_a?(Integer) && text?(issue["title"]) && text?(issue["html_url"])
      raise ChangelogGeneratorError, "Incomplete GitHub issue labels." unless valid_labels?(issue["labels"])
      raise ChangelogGeneratorError, "Incomplete GitHub issue milestone." unless valid_milestone?(issue["milestone"])
      raise ChangelogGeneratorError, "Invalid GitHub issue body." unless issue["body"].nil? || issue["body"].is_a?(String)
    end

    def valid_labels?(labels)
      labels.is_a?(Array) && labels.all? { |label| label.is_a?(Hash) && text?(label["name"]) }
    end

    def valid_milestone?(milestone)
      milestone.nil? || (milestone.is_a?(Hash) && text?(milestone["title"]) && %w[open closed].include?(milestone["state"]))
    end

    def validate_pull!(pull)
      merged = pull["merged_at"]
      sha = pull["merge_commit_sha"]
      return if pull.key?("merged_at") && (merged.nil? || merged.is_a?(Time)) && (sha.nil? || text?(sha))

      raise ChangelogGeneratorError, "Incomplete GitHub pull request data."
    end

    def text?(value)
      value.is_a?(String) && !value.empty?
    end

    # The same cached SHA may date a closing event, date a tag or supply
    # the parents for a comparison outside the selected branch.
    def complete_commit?(record, sha)
      return false unless record.is_a?(Hash) && record["sha"] == sha && valid_commit_dates?(record["commit"])

      parents = record["parents"]
      parents.is_a?(Array) && parents.all? { |parent| parent.is_a?(Hash) && text?(parent["sha"]) }
    end

    def valid_commit_dates?(commit)
      commit.is_a?(Hash) && %w[author committer].all? do |role|
        person = commit[role]
        person.is_a?(Hash) && person["date"].is_a?(Time)
      end
    end

    def validate_branch_commit!(record)
      commit = record[:commit]
      author = commit[:author] if commit.respond_to?(:to_hash)
      parents = record[:parents]
      return if text?(record[:sha]) && author.respond_to?(:to_hash) && author[:date].is_a?(Time) && parents.is_a?(Array) &&
                parents.all? { |parent| parent.respond_to?(:to_hash) && text?(parent[:sha]) }

      raise ChangelogGeneratorError, "Incomplete GitHub commit history."
    end

    def validate_parents!(history, graph)
      return if history.all? { |record| record.parents.all? { |parent| graph.key?(parent[:sha]) } }

      raise ChangelogGeneratorError, "Incomplete GitHub commit history."
    end
  end
end
