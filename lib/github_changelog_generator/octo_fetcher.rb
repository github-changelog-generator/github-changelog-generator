# frozen_string_literal: true

require "digest"
require "async"
require "async/http/faraday"
require_relative "response_validation"
require_relative "release_history"

module GitHubChangelogGenerator
  # A Fetcher responsible for all requests to GitHub and all basic manipulation with related data
  # (such as filtering, validating, e.t.c)
  #
  # Example:
  # fetcher = GitHubChangelogGenerator::OctoFetcher.new(options)
  class OctoFetcher
    include ResponseValidation

    PER_PAGE_NUMBER = 100
    MAXIMUM_CONNECTIONS = 50
    # Each list page can contain 100 fully expanded GitHub resources.
    PAGE_BATCH_SIZE = 5
    MAX_RATE_LIMIT_RETRIES = 2
    CHANGELOG_GITHUB_TOKEN = "CHANGELOG_GITHUB_TOKEN"
    GH_RATE_LIMIT_EXCEEDED_MSG = "Warning: Can't finish operation: GitHub API rate limit exceeded, changelog may be " \
    "missing some issues. You can limit the number of issues fetched using the `--max-issues NUM` argument."
    NO_TOKEN_PROVIDED = "Warning: CHANGELOG_GITHUB_TOKEN is unset. " \
    "This script can make only 60 requests to GitHub API per hour without a token!"

    # Do not retain a Sawyer response tree for every commit. Reconstruct
    # the fields used by the generator only when a SHA is requested.
    BranchCommit = Struct.new(:sha, :parents, :author_date, :committer_date, :author_login, :committer_login) do
      def to_hash
        {
          sha: sha, parents: parents,
          commit: { author: { date: author_date }, committer: { date: committer_date } },
          author: author_login && { login: author_login }, committer: committer_login && { login: committer_login }
        }
      end
    end
    private_constant :BranchCommit

    # @param options [Hash] Options passed in
    # @option options [String] :user GitHub username
    # @option options [String] :project GitHub project
    # @option options [String] :since Only issues updated at or after this time are returned. This is a timestamp in ISO 8601 format: YYYY-MM-DDTHH:MM:SSZ. eg. Time.parse("2016-01-01 10:00:00").iso8601
    def initialize(options = {})
      @options      = options || {}
      @user         = @options[:user]
      @project      = @options[:project]
      @since        = @options[:since]
      @commits_by_sha = {}
      @commit_graph = nil
      @client = nil
    end

    def middleware
      Faraday::RackBuilder.new do |builder|
        builder.use Octokit::Response::RaiseError
        builder.adapter Faraday.default_adapter
      end
    end

    # Octokit treats nil as "inherit the process default". This client owns
    # pagination and credentials, including when loaded in another Ruby app.
    def client_options
      {
        middleware: middleware,
        connection_options: Octokit::Default.connection_options.merge(ssl: { ca_file: Parser.ca_file(@options) }),
        auto_paginate: false, api_endpoint: @options.fetch(:github_api, "https://api.github.com/"),
        access_token: fetch_github_token || false, netrc: false, bearer_token: false,
        login: false, password: false, client_id: false, client_secret: false
      }
    end

    def client
      @client ||= Octokit::Client.new(client_options)
    end

    DEFAULT_REQUEST_OPTIONS = { per_page: PER_PAGE_NUMBER }

    # Fetch all tags from repo
    #
    # @return [Array <Hash>] array of tags
    def fetch_all_tags
      $stderr.print "Fetching tags...\r" if @options[:verbose]

      github_fetch_tags
    rescue Octokit::NotFound
      raise ChangelogGeneratorError, "Cannot list tags for #{user_project} (HTTP 404). Check the repository owner and name. " \
                                     "If the repository is private, verify that your token has read access to it.", cause: nil
    end

    def get_all_tags # rubocop:disable Naming/AccessorMethodName
      warn("[DEPRECATED] GitHubChangelogGenerator::OctoFetcher#get_all_tags is deprecated; use fetch_all_tags instead.")
      fetch_all_tags
    end

    # Fill input array with tags
    #
    # @return [Array <Hash>] array of tags in repo
    def github_fetch_tags
      tags = []
      iterate_pages(client, "tags") do |new_tags|
        new_tags.each do |resource|
          tag = stringify_keys_deep(resource.to_hash)
          validate_tag!(tag)
          tags << tag
        end
        print_in_same_line("Fetching tags... #{tags.length}")
      end
      print_empty_line

      if tags.count == 0
        Helper.log.warn "Warning: Can't find any tags in repo. \
Make sure, that you push tags to remote repo via 'git push --tags'"
      elsif @options[:verbose]
        Helper.log.info "Found #{tags.count} tags"
      end
      tags
    end

    def closed_pr_options
      @closed_pr_options ||= {
        filter: "all", labels: nil, state: "closed"
      }.tap { |options| options[:since] = @since if @since }
    end

    # This method fetch all closed issues and separate them to pull requests and pure issues
    # (pull request is kind of issue in term of GitHub)
    #
    # @return [Tuple] with (issues [Array <Hash>], pull-requests [Array <Hash>])
    def fetch_closed_issues_and_pr
      $stderr.print "Fetching closed issues...\r" if @options[:verbose]
      issues = []
      limit = @options[:max_issues]
      iterate_pages(client, "issues", parallel: !limit, **closed_pr_options) do |page|
        page.each { |issue| issues << issue.to_hash }
        print_in_same_line("Fetching issues... #{issues.length}")
        break if limit && issues.length >= limit
      end
      print_empty_line
      Helper.log.info "Received issues: #{issues.count}" if @options[:verbose]

      separate_issues_and_pulls(issues)
    end

    # Fetch closed pull requests to obtain their merge metadata.
    # @param numbers [Array<Integer>, nil] Limit the lookup to these PR numbers.
    # @param unmerged [Set<Integer>] Verify these PRs only on pages already needed.
    # @return [Array<Hash>] matching pull requests
    def fetch_closed_pull_requests(numbers = nil, unmerged: Set.new)
      requested = numbers&.to_set
      return [] if requested && requested.empty?

      pull_requests = {}
      options = { state: "closed" }

      iterate_pages(client, "pull_requests", **options) do |new_pr|
        new_pr.each { |record| add_pull_request!(pull_requests, record, requested, unmerged) }
        print_in_same_line("Fetching merged dates... #{pull_requests.length}")
        break if requested && pull_requests.size == requested.size
      end
      print_empty_line

      Helper.log.info "Pull Request count: #{pull_requests.count}" if @options[:verbose]
      pull_requests.values
    end

    # Fetch event for all issues and add them to 'events'
    #
    # @param [Array] issues
    # @return [Void]
    def fetch_events_async(issues)
      fetched_count = 0
      mutex = Mutex.new
      # Add accept option explicitly for disabling the warning of preview API.
      # octokit 10 removed Octokit::Preview.
      preview =
        if defined?(Octokit::Preview::PREVIEW_TYPES)
          { accept: Octokit::Preview::PREVIEW_TYPES[:project_card_events] }
        else
          {}
        end

      parallel_requests(issues) do |issue|
        issue["events"] = item_pages("issue_events", issue["number"], **preview)
        current = mutex.synchronize { fetched_count += 1 }
        print_in_same_line("Fetching events for issues and PR: #{current}/#{issues.count}")
      end
      print_empty_line

      Helper.log.info "Fetching events for issues and PR: #{fetched_count}" if @options[:verbose]
    end

    # Fetch comments for PRs and add them to "comments"
    #
    # @param [Array] prs The array of PRs.
    # @return [Void] No return; PRs are updated in-place.
    def fetch_comments_async(prs)
      parallel_requests(prs) do |pr|
        pr["comments"] = item_pages("issue_comments", pr["number"])
      end
      nil
    end

    # Fetch tag time from repo
    #
    # @param [Hash] tag GitHub data item about a Tag
    #
    # @return [Time] time of specified tag
    def fetch_date_of_tag(tag)
      raise ChangelogGeneratorError, "Empty GitHub commit history for a tagged repository." if commits.empty?

      committer = fetch_commit(tag["commit"]["sha"]).dig("commit", "committer")
      raise ChangelogGeneratorError, "Missing GitHub tag commit date." unless committer.is_a?(Hash) && committer["date"].is_a?(Time)

      committer["date"]
    end

    # Fetch commit for specified event
    #
    # @param [String] commit_id the SHA of a commit to fetch
    # @return [Hash]
    def fetch_commit(commit_id)
      @commits_by_sha.fetch(commit_id) do
        found = commit_graph[commit_id]
        @commits_by_sha[commit_id] = found ? stringify_keys_deep(found.to_hash) : lookup_commit(commit_id)
      end
    end

    # Fetch all commits
    #
    # @return [Array] Commits in a repo.
    def commits
      # Publish the cache only after all pages succeeded. A retry on this
      # fetcher must never see the prefix of a failed history request.
      @commits ||= begin
        history = []
        # GitHub uses the default branch when the request omits the ref.
        iterate_pages(client, "commits", @options[:branch], parallel: true) do |page|
          page.each { |record| history << branch_commit(record) }
        end
        graph = history.to_h { |record| [record.sha, record] }
        raise ChangelogGeneratorError, "Duplicate SHA in GitHub commit history." if graph.size != history.size

        validate_parents!(history, graph)
        @commit_graph = graph
        history.sort_by(&:author_date).reverse
      end
    rescue Octokit::NotFound
      # This is a missing repository or branch, not an external closing SHA.
      raise ChangelogGeneratorError, "Cannot load commit history (HTTP 404). Check --repo and --branch.", cause: nil
    end

    # Return the oldest commit in a repo
    #
    # @return [Hash] Oldest commit in the github git history.
    def oldest_commit
      commits.last
    end

    # The commits endpoint already returned the selected branch history.
    def branch_commit?(sha)
      commit_graph.key?(sha)
    end

    def release_history(tags)
      ReleaseHistory.new(tags, commit_graph)
    end

    private

    def add_pull_request!(pull_requests, record, requested, unmerged)
      number = record[:number]
      raise ChangelogGeneratorError, "Conflicting GitHub pull request merge data. Retry the request." if unmerged.include?(number) && !record[:merged_at].nil?

      return if requested && !requested.include?(number)

      data = record.to_hash
      data = data.slice(:number, :merged_at, :merge_commit_sha) if requested
      pull = stringify_keys_deep(data)
      validate_pull!(pull)

      # Do not let response order decide whether a PR was merged.
      previous = pull_requests[number]
      raise ChangelogGeneratorError, "Conflicting GitHub pull request data. Retry the request." if previous && previous != pull

      pull_requests[number] = pull
    end

    def separate_issues_and_pulls(records)
      numbers = Set.new
      records.each do |record|
        raise ChangelogGeneratorError, "Duplicate GitHub issue. Retry with a stable issue list." unless numbers.add?(record[:number])
      end
      issues, prs = records.partition { |item| item[:pull_request].nil? }
      remove_converted_issues(issues) if @options[:exclude_converted_issues] && issues.any?
      [issues, prs].each do |items|
        items.map! { |item| stringify_keys_deep(item).tap { |issue| validate_issue!(issue) } }
      end
    end

    # Legacy conversions can appear as ordinary completed issues. GitHub
    # preserved the original author and creation timestamp on the discussion.
    def remove_converted_issues(issues)
      candidates = issues.group_by { |issue| [issue[:user]&.[](:id), issue[:created_at]] }
      converted = Set.new
      iterate_pages(client, "get", "repos/#{user_project}/discussions") do |page|
        page.each do |discussion|
          author = discussion[:user]&.[](:id)
          created = discussion[:created_at]
          next unless author && created

          matches = candidates.fetch([author, created], []).select { |issue| matching_content?(issue, discussion) }
          converted.add(matches.first[:number]) if matches.one?
        end
      end
      issues.reject! { |issue| converted.include?(issue[:number]) }
    end

    def matching_content?(issue, discussion)
      %i[title body].any? { |key| issue[key].present? && issue[key] == discussion[key] }
    end

    def lookup_commit(commit_id)
      key = commit_cache_key(commit_id)
      cached = read_cached_commit(key) if key
      return cached if complete_commit?(cached, commit_id)

      commit = check_github_response { client.commit(user_project, commit_id) }
      data = stringify_keys_deep(commit.to_hash) if client.last_response&.status == 200 && commit.respond_to?(:to_hash)
      raise ChangelogGeneratorError, "Incomplete GitHub commit data." unless complete_commit?(data, commit_id)

      write_cached_commit(key, data) if key
      data
    end

    def commit_cache_key(sha)
      return unless @options[:commit_cache] && /\A[0-9a-f]{40}\z/.match?(sha)

      token = @options[:token].presence || ENV[CHANGELOG_GITHUB_TOKEN]
      scope = [client.api_endpoint, user_project, token].join("\0")
      # Older entries did not distinguish partial HTTP responses from 200.
      "commit-v2/#{Digest::SHA256.hexdigest(scope)}/#{sha}"
    end

    def commit_cache
      @commit_cache ||= ActiveSupport::Cache::FileStore.new(@options[:commit_cache], expires_in: 86_400)
    end

    def read_cached_commit(key)
      commit_cache.read(key)
    rescue SystemCallError, IOError
      nil
    end

    def write_cached_commit(key, data)
      commit_cache.write(key, data)
    rescue SystemCallError, IOError
      nil
    end

    def branch_commit(record)
      validate_branch_commit!(record)
      metadata = record[:commit]
      parents = record[:parents].map { |parent| { sha: parent[:sha] } }
      BranchCommit.new(record[:sha], parents, metadata[:author][:date], field(metadata[:committer], :date),
                       field(record[:author], :login), field(record[:committer], :login))
    end

    def field(resource, name)
      resource[name] if resource.respond_to?(:to_hash)
    end

    def commit_graph
      return @commit_graph if @commit_graph

      history = commits
      @commit_graph ||= history.to_h { |commit| [commit[:sha], commit] }
    end

    # @param [Object] indata
    def stringify_keys_deep(indata)
      case indata
      when Array
        indata.map do |value|
          stringify_keys_deep(value)
        end
      when Hash
        indata.each_with_object({}) do |(key, value), output|
          output[key.to_s] = stringify_keys_deep(value)
        end
      else
        indata
      end
    end

    # Only attach events or comments once the last page has been read.
    def item_pages(method, number, **options)
      fields = method == "issue_events" ? %i[event commit_id created_at] : [:body]
      records = []
      iterate_pages(client, method, number, **options) do |page|
        page.each do |record|
          data = record.to_hash.slice(*fields)
          raise ChangelogGeneratorError, "Incomplete GitHub record for #{method}." unless data[fields.first].is_a?(String)
          raise ChangelogGeneratorError, "Invalid GitHub event commit ID." unless data[:commit_id].nil? || text?(data[:commit_id])

          records << stringify_keys_deep(data)
        end
      end
      records
    end

    # Deliver expected failures to the caller after joining the batch. Otherwise
    # Async can log the raw HTTP exception before the generator handles it.
    def parallel_requests(items, batch_size: MAXIMUM_CONNECTIONS, on_result: nil)
      Sync do |parent|
        items.each_slice(batch_size) do |batch|
          tasks = batch.map do |item|
            parent.async do
              yield item
            rescue Octokit::Error, Faraday::Error, JSON::ParserError, ChangelogGeneratorError => e
              e
            end
          end
          results = tasks.map(&:wait)
          failure = results.find { |result| result.is_a?(StandardError) }
          raise failure if failure

          results.each(&on_result) if on_result
        end
      end
      nil
    end

    # A valid empty collection is different from a missing or partial response.
    # A page explicitly advertised by GitHub should contain at least one record.
    def checked_page(response, method, first: false)
      raise ChangelogGeneratorError, "The repository has moved. Update --repo OWNER/REPO." if response&.status == 301

      page = response&.data
      return page if response&.status == 200 && page.is_a?(Array) && (first || !page.empty?) && page.all? { |item| item.respond_to?(:to_hash) }

      raise ChangelogGeneratorError, "Incomplete GitHub response for #{method}. Retry the request."
    end

    # A missing or repeated numbered page would drop or duplicate records.
    # Some GitHub endpoints use opaque cursors instead of page numbers.
    def validate_next_page!(link, expected, seen, method)
      uri = URI.parse(link.href.to_s)
      endpoint = URI.parse(@options.fetch(:github_api, "https://api.github.com/"))
      page = URI.decode_www_form(uri.query.to_s).to_h["page"]
      valid = uri.is_a?(URI::HTTPS) && !uri.userinfo && uri.host == endpoint.host && uri.port == endpoint.port
      return if valid && (!page || page == expected.to_s) && seen.add?(uri.to_s)

      raise ChangelogGeneratorError, "Invalid GitHub pagination for #{method}."
    rescue URI::InvalidURIError, ArgumentError
      raise ChangelogGeneratorError, "Invalid GitHub pagination for #{method}.", cause: nil
    end

    def last_page_number(link, method)
      return unless link

      page = Integer(querystring_as_hash(link.href)["page"], 10, exception: false)
      return page if page&.positive?

      raise ChangelogGeneratorError, "Invalid GitHub pagination for #{method}."
    rescue URI::InvalidURIError, ArgumentError
      raise ChangelogGeneratorError, "Invalid GitHub pagination for #{method}.", cause: nil
    end

    # A later response can be the first to advertise a last page. Once
    # advertised, that boundary must hold even if a page omits the link.
    def page_limit(links, method, number, known_last)
      last = last_page_number(links[:last], method)
      raise ChangelogGeneratorError, "Changed GitHub pagination for #{method}. Retry the request." if last && known_last && last != known_last

      last ||= known_last
      return last unless last && (number > last || (number == last && links[:next]))

      raise ChangelogGeneratorError, "Invalid GitHub pagination for #{method}. Retry the request."
    end

    def read_page(response, method, number, known_last, seen)
      records = checked_page(response, method, first: number == 1)
      last = page_limit(response.rels, method, number, known_last)
      link = response.rels[:next]
      validate_next_page!(link, number + 1, seen, method) if link
      raise ChangelogGeneratorError, "Incomplete GitHub pagination for #{method}." if records.empty? && (link || last.to_i > 1)

      [records, last]
    end

    def iterate_pages(client, method, *arguments, parallel: false, **options, &block)
      arguments.unshift(user_project) unless method == "get"
      options = DEFAULT_REQUEST_OPTIONS.merge(options)
      check_github_response { client.send(method, *arguments, **options) }
      response = client.last_response
      seen = Set.new
      first, last_page = read_page(response, method, 1, nil, seen)
      yield first

      if parallel && last_page
        parallel_requests(2..last_page, batch_size: PAGE_BATCH_SIZE, on_result: block) do |page|
          check_github_response { client.send(method, *arguments, page: page, **options) }
          read_page(client.last_response, method, page, last_page, seen).first
        end
      else
        count = 1
        while (link = response.rels[:next])
          response = check_github_response { link.get }
          count += 1
          records, last_page = read_page(response, method, count, last_page, seen)
          yield records
        end
        raise ChangelogGeneratorError, "Incomplete GitHub pagination for #{method}." if last_page && count < last_page
      end
    end

    # This is wrapper with rescue block
    #
    # @return [Object] returns exactly the same, what you put in the block, but wrap it with begin-rescue block
    # @param [Proc] block
    def check_github_response
      ssl_retries = 0
      rate_limit_retries = 0
      begin
        wait_for_quota
        yield
      rescue Faraday::SSLError => e
        raise unless e.message.match?(/unexpected eof while reading/i) && ssl_retries < 2

        ssl_retries += 1
        delay = 2**(ssl_retries - 1)
        Helper.log.warn("GitHub connection closed unexpectedly; retrying in #{delay}s")
        wait_before_retry(delay)
        retry
      rescue Octokit::ClientError => e
        raise unless rate_limited?(e)
        raise if rate_limit_retries >= MAX_RATE_LIMIT_RETRIES

        delay = rate_limit_delay(e, rate_limit_retries)
        rate_limit_retries += 1
        Helper.log.warn("GitHub API rate limit reached; retrying in #{delay}s")
        @resume_at = [@resume_at || 0, monotonic_time + delay].max
        retry
      end
    rescue Octokit::Forbidden => e
      raise if rate_limited?(e)

      raise ChangelogGeneratorError, "GitHub denied access (HTTP 403). Check repository permissions.", cause: nil
    rescue Octokit::Unauthorized
      raise ChangelogGeneratorError, "GitHub rejected authentication (HTTP 401). Check CHANGELOG_GITHUB_TOKEN.", cause: nil
    end

    def rate_limited?(error)
      error.is_a?(Octokit::TooManyRequests) || error.is_a?(Octokit::AbuseDetected) ||
        (error.instance_of?(Octokit::ClientError) && error.response_status.to_i == 429)
    end

    def rate_limit_delay(error, retries)
      headers = (error.response_headers || {}).transform_keys { |name| name.to_s.downcase.tr("_", "-") }
      retry_after = Integer(headers["retry-after"], exception: false)
      reset_at = Integer(headers["x-ratelimit-reset"], exception: false)

      waits = []
      waits << retry_after if retry_after&.positive?
      waits << [reset_at - Time.now.to_i + 1, 1].max if headers["x-ratelimit-remaining"].to_s == "0" && reset_at

      (waits.max || 60) * (2**retries)
    end

    # Every task on this fetcher shares the same quota. A response from
    # another in-flight request may extend the pause while we are waiting.
    def wait_for_quota
      while (deadline = @resume_at)
        seconds = (deadline - monotonic_time).ceil
        wait_before_retry(seconds) if seconds.positive?
        @resume_at = nil if @resume_at == deadline
      end
    end

    def monotonic_time
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def wait_before_retry(delay)
      if (task = Async::Task.current?)
        task.sleep(delay)
      else
        sleep(delay)
      end
    end

    # Print specified line on the same string
    #
    # @param [String] log_string
    def print_in_same_line(log_string)
      $stderr.print "#{log_string}\r" if @options[:verbose]
    end

    # Print long line with spaces on same line to clear prev message
    def print_empty_line
      print_in_same_line("                                                                       ")
    end

    def fetch_github_token
      token = @options[:token].presence || ENV["CHANGELOG_GITHUB_TOKEN"].presence
      Helper.log.warn NO_TOKEN_PROVIDED unless token
      token
    end

    # @return [String] helper to return GitHub "user/project"
    def user_project
      "#{@options[:user]}/#{@options[:project]}"
    end

    # Returns Hash of all querystring variables in given URI.
    #
    # @param [String] uri eg. https://api.github.com/repositories/43914960/tags?page=37&foo=1
    # @return [Hash] of all GET variables. eg. { 'page' => 37, 'foo' => 1 }
    def querystring_as_hash(uri)
      Hash[URI.decode_www_form(URI(uri).query || "")]
    end
  end
end
