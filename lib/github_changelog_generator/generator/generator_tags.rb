# frozen_string_literal: true

module GitHubChangelogGenerator
  class Generator
    def fetch_and_filter_tags
      tags = @fetcher.fetch_all_tags
      @tags_by_name = tags.to_h { |tag| [tag.fetch("name"), tag] }
      raise ChangelogGeneratorError, "Duplicate tag in the GitHub response. Retry with a stable tag list." if @tags_by_name.size != tags.size

      @selection.validate_names!(tags)
      fetch_tags_dates(tags)
      @sorted_tags = sort_tags_by_date(tags)
      @release_pairs = @selection.pairs(@sorted_tags)
    end

    # Commit timestamps can be identical (especially for multiple names
    # pointing at one commit). Break ties by descending tag name.
    def sort_tags_by_date(tags)
      tags.sort_by { |tag| [get_time_of_tag(tag), tag.fetch("name")] }.reverse
    end

    # Returns date for given GitHub Tag hash
    #
    # Memoize the date by tag name.
    #
    # @param [Hash] tag_name
    #
    # @return [Time] time of specified tag
    def get_time_of_tag(tag_name)
      raise ChangelogGeneratorError, "tag_name is nil" if tag_name.nil?

      name_of_tag = tag_name.fetch("name")
      time_for_tag_name = @tag_times_hash[name_of_tag]
      return time_for_tag_name if time_for_tag_name

      @fetcher.fetch_date_of_tag(tag_name).tap do |time_string|
        @tag_times_hash[name_of_tag] = time_string
      end
    end

    def detect_link_tag_time(tag)
      return [tag["name"], tag["name"], get_time_of_tag(tag)] if tag

      [options[:branch] || "HEAD", options[:next] || options[:unreleased_label], Time.new.getutc]
    end

    private

    # Comparison ancestry is independent of the chronological issue window.
    def comparison_ref(previous, current)
      return pending_ref(previous) unless current
      return previous ? previous["name"] : @fetcher.oldest_commit&.[]("sha") unless current["commit"]

      sha = current.dig("commit", "sha")
      parents = @fetcher.fetch_commit(sha).fetch("parents").map { |parent| parent.fetch("sha") } unless @fetcher.branch_commit?(sha)
      return root_ref(parents || @release_history.commits_in(current)) unless previous

      ancestor = @release_history.comparison_tag(current, parents: parents)
      Helper.log.warn "Omitting a comparison with no known tagged ancestor. Check --branch." unless ancestor
      ancestor
    end

    def pending_ref(previous)
      return @fetcher.oldest_commit&.[]("sha") unless previous
      return previous["name"] unless previous["commit"]

      on_branch = @sorted_tags.find { |tag| @fetcher.branch_commit?(tag.dig("commit", "sha")) }
      on_branch&.fetch("name") || @fetcher.oldest_commit&.[]("sha")
    end

    def root_ref(ancestors)
      sha = @fetcher.oldest_commit&.[]("sha")
      sha if sha && ancestors.include?(sha)
    end
  end
end
