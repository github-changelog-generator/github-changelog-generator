# frozen_string_literal: true

module GitHubChangelogGenerator
  class Generator
    # Fetch events for issues and pull requests without a confirmed tag.
    def fetch_events_for_issues_and_pr
      # Only trust a listed merge SHA when it resolves to a tag. Otherwise
      # keep the event, release branch and rebase-comment fallbacks.
      unresolved = @pull_requests.reject { |pr| assign_merge_tag(@sorted_tags, pr, pr["merge_commit_sha"]) }
      items = @issues + unresolved
      $stderr.print "Fetching events for issues and PR: 0/#{items.count}\r" if options[:verbose]

      @fetcher.fetch_events_async(items) unless items.empty?
    end

    # Async fetching of all tags dates
    def fetch_tags_dates(tags)
      $stderr.print "Fetching tag dates...\r" if options[:verbose]
      i = 0
      tags.each do |tag|
        get_time_of_tag(tag)
        i += 1
      end
      warn "Fetching tags dates: #{i}/#{tags.count}" if options[:verbose]
    end

    # Find correct closed dates, if issues was closed by commits
    def detect_actual_closed_dates(issues)
      $stderr.print "Fetching closed dates for issues...\r" if options[:verbose]

      i = 0
      issues.each do |issue|
        find_closed_date_by_commit(issue)
        i += 1
      end
      warn "Fetching closed dates for issues: #{i}/#{issues.count}" if options[:verbose]
    end

    # Adds a key "first_occurring_tag" to each PR with a value of the oldest
    # tag that a PR's merge commit occurs in in the git history. This should
    # indicate the release of each PR by git's history regardless of dates and
    # divergent branches.
    #
    # @param [Array] tags The tags sorted by time, newest to oldest.
    # @param [Array] prs The PRs to discover the tags of.
    # @return [Nil] No return; PRs are updated in-place.
    def add_first_occurring_tag_to_prs(tags, prs)
      total = prs.count

      prs_left = associate_tagged_prs(tags, prs, total)
      prs_left = associate_release_branch_prs(prs_left, total)
      prs_left = associate_rebase_comment_prs(tags, prs_left, total) if prs_left.any?

      Helper.log.info "Associating PRs with tags: #{total}/#{total}" if @options[:verbose]

      prs_left
    end

    # Associate merged PRs by the merge SHA contained in each tag. If the
    # merge_commit_sha is not found in any tag's history, skip association.
    #
    # @param [Array] tags The tags sorted by time, newest to oldest.
    # @param [Array] prs The PRs to associate.
    # @return [Array] PRs without their merge_commit_sha in a tag.
    def associate_tagged_prs(tags, prs, total)
      i = 0
      prs.reject do |pr|
        sha = merge_sha(pr)
        found = if pr["first_occurring_tag"]
                  true
                elsif sha
                  assign_merge_tag(tags, pr, sha)
                else
                  associate_pr_without_merge_event(tags, pr, total)
                end
        if found
          i += 1
          $stderr.print("Associating PRs with tags: #{i}/#{total}\r") if @options[:verbose]
        end
        found
      end
    end

    def merge_sha(pull_request)
      event = pull_request["events"]&.find { |item| item["event"] == "merged" }
      event&.fetch("commit_id", nil) || pull_request["merge_commit_sha"]
    end

    def assign_merge_tag(tags, pull_request, sha)
      return false unless sha

      # The tag tip itself is evidence even outside the loaded branch graph.
      oldest = tags.reverse_each.find { |tag| tag.dig("commit", "sha") == sha || tag["shas_in_tag"].include?(sha) }
      return false unless oldest

      pull_request["first_occurring_tag"] = oldest["name"]
      true
    end

    def associate_pr_without_merge_event(tags, pull_request, total)
      unassociated = associate_rebase_comment_prs(tags, [pull_request], total)

      raise ChangelogGeneratorError, "No merge sha found for PR #{pull_request['number']} via the GitHub API" unless unassociated.empty?

      true
    end

    # Associate merged PRs by the HEAD of the release branch. If no
    # --branch was specified, then the github default branch is used.
    #
    # @param [Array] prs_left PRs not associated with any tag.
    # @param [Integer] total The total number of PRs to associate; used for verbose printing.
    # @return [Array] PRs without their merge_commit_sha in the branch.
    def associate_release_branch_prs(prs_left, total)
      i = total - prs_left.count
      prs_left.reject do |pr|
        sha = merge_sha(pr)
        next false unless sha && @fetcher.branch_commit?(sha)

        i += 1
        $stderr.print("Associating PRs with tags: #{i}/#{total}\r") if @options[:verbose]
        true
      end
    end

    # Associate merged PRs by the SHA detected in github comments of the form
    # "rebased commit: <sha>". For use when the merge_commit_sha is not in the
    # actual git history due to rebase.
    #
    # @param [Array] tags The tags sorted by time, newest to oldest.
    # @param [Array] prs_left The PRs not yet associated with any tag or branch.
    # @return [Array] PRs without rebase comments.
    def associate_rebase_comment_prs(tags, prs_left, total)
      i = total - prs_left.count
      # Any remaining PRs were not found in the list of tags by their merge
      # commit and not found in any specified release branch. Fallback to
      # rebased commit comment.
      @fetcher.fetch_comments_async(prs_left)
      prs_left.reject do |pr|
        next false unless associate_rebased_pr(tags, pr)

        i += 1
        $stderr.print("Associating PRs with tags: #{i}/#{total}\r") if @options[:verbose]
        true
      end
    end

    def associate_rebased_pr(tags, pull_request)
      rebased_sha = (pull_request["comments"] || []).reverse_each.lazy.filter_map do |comment|
        comment["body"][/rebased commit: ([0-9a-f]{40})/i, 1]
      end.first
      unless rebased_sha
        warn "Warning: PR #{pull_request['number']} merge commit was not found in the release branch or tagged git history and no rebased SHA comment was found"
        return false
      end

      return true if assign_merge_tag(tags, pull_request, rebased_sha)
      return true if @fetcher.branch_commit?(rebased_sha)

      raise ChangelogGeneratorError, "PR #{pull_request['number']} has a rebased SHA comment but that SHA was not found in the release branch or any tags"
    end

    # Fill :actual_date parameter of specified issue by closed date of the commit, if it was closed by commit.
    # @param [Hash] issue
    def find_closed_date_by_commit(issue)
      issue["actual_date"] = issue["closed_at"]
      kind = issue["merged_at"] ? "merged" : "closed"
      event = issue["events"]&.reverse_each&.find { |item| item["event"] == kind }
      set_date_from_event(event, issue) if event && event["commit_id"]
    end

    # Set closed date from this issue
    #
    # @param [Hash] event
    # @param [Hash] issue
    def set_date_from_event(event, issue)
      commit = @fetcher.fetch_commit(event["commit_id"])
      date = commit.dig("commit", "author", "date")
      raise ChangelogGeneratorError, "Missing GitHub closing commit date." unless date.is_a?(Time)

      issue["actual_date"] = date
    rescue Octokit::NotFound
      warn "Warning: Can't fetch commit #{event['commit_id']}. It is probably referenced from another repo."
      issue["actual_date"] = issue["closed_at"]
    end
  end
end
