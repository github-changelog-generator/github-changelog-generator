# frozen_string_literal: true

module GitHubChangelogGenerator
  class Generator
    def fetch_and_filter_tags
      tags = @fetcher.fetch_all_tags
      raise ChangelogGeneratorError, "Duplicate tag in the GitHub response. Retry with a stable tag list." if tags.uniq { |tag| tag.fetch("name") }.size != tags.size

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

      ancestors = current["shas_in_tag"]
      if ancestors.empty?
        commit = @fetcher.fetch_commit(current["commit"]["sha"])
        ancestors = commit.fetch("parents", []).map { |parent| parent["sha"] }
      end
      return root_ref(ancestors) unless previous

      comparison_tag(previous, current, ancestors)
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

    def comparison_tag(previous, current, ancestors)
      return previous["name"] if ancestors.include?(previous.dig("commit", "sha"))

      older = @sorted_tags.drop(@sorted_tags.index(current) + 1)
      ancestor = older.find { |tag| ancestors.include?(tag.dig("commit", "sha")) }
      return ancestor["name"] if ancestor

      Helper.log.warn "Omitting a comparison with no known tagged ancestor. Check --branch."
      nil
    end
  end
end
