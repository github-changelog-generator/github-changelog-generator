# frozen_string_literal: true

module GitHubChangelogGenerator
  class Generator
    # delete all issues with labels from options[:exclude_labels] array
    # @param [Array] issues
    # @return [Array] filtered array
    def exclude_issues_by_labels(issues)
      return issues if !options[:exclude_labels] || options[:exclude_labels].empty?

      issues.reject do |issue|
        labels = issue["labels"].map { |l| l["name"] }
        (labels & options[:exclude_labels]).any?
      end
    end

    # Only include issues without labels if options[:add_issues_wo_labels]
    # @param [Array] issues
    # @return [Array] filtered array
    def exclude_issues_without_labels(issues)
      return issues if issues.empty?
      return issues if issues.first.key?("pull_request") && options[:add_pr_wo_labels]
      return issues if !issues.first.key?("pull_request") && options[:add_issues_wo_labels]

      issues.reject do |issue|
        issue["labels"].empty?
      end
    end

    def milestone_tag(item)
      return unless options[:filter_issues_by_milestone]

      milestone = item["milestone"]
      return unless milestone && milestone["state"] == "closed"

      name = milestone["title"]
      name if @tags_by_name.key?(name)
    end

    # Preserve source order within each group. Closed milestone matches
    # have always followed the ordinary items in their target release.
    def group_by_release(items)
      groups = Hash.new { |hash, name| hash[name] = [] }
      overrides = []
      items.each do |item|
        if (name = milestone_tag(item))
          overrides << [name, item]
        else
          groups[yield(item)] << item
        end
      end
      overrides.each { |name, item| groups[name] << item }
      groups
    end

    # The first tag at or after the closing date owns the issue. This
    # includes hidden tags, and nil denotes the pending window.
    def issue_release(issue, chronological)
      time = issue["actual_date"]
      raise ChangelogGeneratorError, "Missing GitHub issue closing date." unless time

      time = Time.parse(time.to_s) unless time.is_a?(Time)
      chronological.bsearch { |tag| get_time_of_tag(tag) >= time }&.fetch("name")
    end

    # Include issues with labels, specified in :include_labels
    # @param [Array] issues to filter
    # @return [Array] filtered array of issues
    def include_issues_by_labels(issues)
      filtered_issues = filter_by_include_labels(issues)
      filter_wo_labels(filtered_issues)
    end

    # @param [Array] items Issues & PRs to filter when without labels
    # @return [Array] Issues & PRs without labels or empty array if
    #                 add_issues_wo_labels or add_pr_wo_labels are false
    def filter_wo_labels(items)
      if items.any? && items.first.key?("pull_request")
        return items if options[:add_pr_wo_labels]
      elsif options[:add_issues_wo_labels]
        return items
      end
      # The default is to filter items without labels
      items.select { |item| item["labels"].map { |l| l["name"] }.any? }
    end

    # @todo Document this
    # @param [Object] issues
    def filter_by_include_labels(issues)
      if options[:include_labels].nil?
        issues
      else
        issues.select do |issue|
          labels = issue["labels"].map { |l| l["name"] } & options[:include_labels]
          labels.any? || issue["labels"].empty?
        end
      end
    end

    # General filtered function
    #
    # @param [Array] all_issues PRs or issues
    # @return [Array] filtered issues
    def filter_array_by_labels(all_issues)
      filtered_issues = include_issues_by_labels(all_issues)
      filtered_issues = exclude_issues_by_labels(filtered_issues)
      filtered_issues = exclude_issues_without_labels(filtered_issues)
      return filtered_issues unless options[:filter_issues_by_milestone] && !options[:issues_of_open_milestones]

      filtered_issues.reject { |item| item.dig("milestone", "state") == "open" }
    end

    # Exclude issues closed as not planned, regardless of their labels.
    # @param [Array] issues
    # @return [Array] filtered issues
    def exclude_not_planned_issues(issues)
      issues.reject { |issue| issue["state_reason"] == "not_planned" }
    end

    # Filter issues according labels
    # @return [Array] Filtered issues
    def get_filtered_issues(issues)
      issues = filter_array_by_labels(issues)
      issues = exclude_not_planned_issues(issues)
      warn "Filtered issues: #{issues.count}" if options[:verbose]
      issues
    end

    # This method fetches missing params for PR and filter them by specified options
    # It include add all PR's with labels from options[:include_labels] array
    # And exclude all from :exclude_labels array.
    # @return [Array] filtered PR's
    def get_filtered_pull_requests(pull_requests)
      pull_requests = filter_array_by_labels(pull_requests)
      if options[:exclude_pr_authors].present?
        excluded = options[:exclude_pr_authors].compact.map { |login| login.strip.downcase }.reject(&:empty?)
        pull_requests = pull_requests.reject { |pr| excluded.include?(pr.dig("user", "login")&.downcase) }
      end
      pull_requests = filter_merged_pull_requests(pull_requests)
      warn "Filtered pull requests: #{pull_requests.count}" if options[:verbose]
      pull_requests
    end

    # Join issue records with merge dates while preserving their original order.
    def filter_merged_pull_requests(pull_requests)
      # An explicit null needs no lookup. Check it against any records
      # already returned while looking up the remaining PRs.
      unmerged, candidates = pull_requests.partition do |pr|
        details = pr["pull_request"]
        details.is_a?(Hash) && details.key?("merged_at") && details["merged_at"].nil?
      end
      return [] if candidates.empty?

      $stderr.print "Fetching merged dates...\r" if options[:verbose]
      numbers = candidates.map { |pr| pr["number"] }
      skipped = unmerged.to_set { |pr| pr["number"] }
      closed_by_number = @fetcher.fetch_closed_pull_requests(numbers, unmerged: skipped).to_h { |pr| [pr["number"], pr] }

      candidates.keep_if do |pr|
        closed = closed_by_number.fetch(pr["number"], pr)
        validate_merge_status!(pr["pull_request"], closed)

        pr["merged_at"] = closed["merged_at"]
        pr["merge_commit_sha"] = closed["merge_commit_sha"]
        !pr["merged_at"].nil?
      end
    end

    private

    def validate_merge_status!(details, closed)
      raise ChangelogGeneratorError, "Incomplete GitHub pull request data. Retry the request." unless closed.key?("merged_at")
      return unless details.is_a?(Hash) && details.key?("merged_at")
      return if details["merged_at"] == closed["merged_at"]

      raise ChangelogGeneratorError, "Conflicting GitHub pull request merge data. Retry the request."
    end
  end
end
