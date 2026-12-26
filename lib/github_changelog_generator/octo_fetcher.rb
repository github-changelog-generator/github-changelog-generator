# frozen_string_literal: true

require "tmpdir"
require "digest"
require "async"
require "async/barrier"
require "async/semaphore"
require "async/http/faraday"

module GitHubChangelogGenerator
  # A Fetcher responsible for all requests to GitHub and all basic manipulation with related data
  # (such as filtering, validating, e.t.c)
  #
  # Example:
  # fetcher = GitHubChangelogGenerator::OctoFetcher.new(options)
  class OctoFetcher
    PER_PAGE_NUMBER = 100
    MAXIMUM_CONNECTIONS = 50
    MAX_RATE_LIMIT_RETRIES = 2
    CHANGELOG_GITHUB_TOKEN = "CHANGELOG_GITHUB_TOKEN"
    GH_RATE_LIMIT_EXCEEDED_MSG = "Warning: Can't finish operation: GitHub API rate limit exceeded, changelog may be " \
    "missing some issues. You can limit the number of issues fetched using the `--max-issues NUM` argument."
    NO_TOKEN_PROVIDED = "Warning: No token provided (-t option) and variable $CHANGELOG_GITHUB_TOKEN was not found. " \
    "This script can make only 60 requests to GitHub API per hour without a token!"

    # @param options [Hash] Options passed in
    # @option options [String] :user GitHub username
    # @option options [String] :project GitHub project
    # @option options [String] :since Only issues updated at or after this time are returned. This is a timestamp in ISO 8601 format: YYYY-MM-DDTHH:MM:SSZ. eg. Time.parse("2016-01-01 10:00:00").iso8601
    # @option options [Boolean] :http_cache Use ActiveSupport::Cache::FileStore to cache http requests
    # @option options [Boolean] :cache_file If using http_cache, this is the cache file path
    # @option options [Boolean] :cache_log If using http_cache, this is the cache log file path
    def initialize(options = {})
      @options      = options || {}
      @user         = @options[:user]
      @project      = @options[:project]
      @since        = @options[:since]
      @http_cache   = @options[:http_cache]
      @commits      = []
      @commits_by_sha = {}
      @branches     = nil
      @graph        = nil
      @client = nil
      @commits_in_tag_cache = {}
    end

    def middleware
      Faraday::RackBuilder.new do |builder|
        if @http_cache
          cache_file = @options.fetch(:cache_file) { File.join(Dir.tmpdir, "github-changelog-http-cache") }
          cache_log  = @options.fetch(:cache_log) { File.join(Dir.tmpdir, "github-changelog-logger.log") }

          builder.use(
            Faraday::HttpCache,
            serializer: Marshal,
            store: ActiveSupport::Cache::FileStore.new(cache_file),
            logger: Logger.new(cache_log),
            shared_cache: false
          )
        end

        builder.use Octokit::Response::RaiseError
        builder.adapter Faraday.default_adapter
      end
    end

    def connection_options
      ca_file = @options[:ssl_ca_file] || ENV["SSL_CA_FILE"] || File.expand_path("ssl_certs/cacert.pem", __dir__)

      Octokit.connection_options.merge({ ssl: { ca_file: ca_file } })
    end

    def client_options
      options = {
        middleware: middleware,
        connection_options: connection_options
      }

      if (github_token = fetch_github_token)
        options[:access_token] = github_token
      end

      if (endpoint = @options[:github_endpoint])
        options[:api_endpoint] = endpoint
      end

      options
    end

    def client
      @client ||= Octokit::Client.new(client_options)
    end

    DEFAULT_REQUEST_OPTIONS = { per_page: PER_PAGE_NUMBER }

    # Fetch all tags from repo
    #
    # @return [Array <Hash>] array of tags
    def fetch_all_tags
      print "Fetching tags...\r" if @options[:verbose]

      check_github_response { github_fetch_tags }
    rescue Octokit::NotFound
      sys_abort("Cannot list tags for #{user_project} (HTTP 404). Check the repository owner and name. " \
                "If the repository is private, verify that your token has read access to it.")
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
        tags.concat(new_tags)
        print_in_same_line("Fetching tags... #{tags.length}")
      end
      print_empty_line

      if tags.count == 0
        Helper.log.warn "Warning: Can't find any tags in repo. \
Make sure, that you push tags to remote repo via 'git push --tags'"
      else
        Helper.log.info "Found #{tags.count} tags"
      end
      # tags are a Sawyer::Resource. Convert to hash
      tags.map { |resource| stringify_keys_deep(resource.to_hash) }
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
      print "Fetching closed issues...\r" if @options[:verbose]
      issues = []
      if @options[:max_issues]
        iterate_pages(client, "issues", **closed_pr_options) do |page|
          issues.concat(page)
          print_in_same_line("Fetching issues... #{issues.length}")
          break if issues.length >= @options[:max_issues]
        end
      else
        Sync do
          barrier = Async::Barrier.new
          semaphore = Async::Semaphore.new(MAXIMUM_CONNECTIONS, parent: barrier)
          iterate_pages(client, "issues", parent: semaphore, **closed_pr_options) do |page|
            issues.concat(page)
            print_in_same_line("Fetching issues... #{issues.length}")
          end
        end
      end
      print_empty_line
      Helper.log.info "Received issues: #{issues.count}"

      # separate arrays of issues and pull requests:
      issues, prs = issues.partition { |item| item[:pull_request].nil? }
      remove_converted_issues(issues) if @options[:exclude_converted_issues] && issues.any?
      [issues, prs].map { |items| items.map { |item| stringify_keys_deep(item.to_hash) } }
    end

    # Fetch closed pull requests to obtain their merge metadata.
    # @param numbers [Array<Integer>, nil] Limit the lookup to these PR numbers.
    # @return [Array<Hash>] matching pull requests
    def fetch_closed_pull_requests(numbers = nil)
      remaining = numbers&.to_set
      return [] if remaining && remaining.empty?

      pull_requests = []
      options = { state: "closed" }

      iterate_pages(client, "pull_requests", **options) do |new_pr|
        pull_requests.concat(remaining ? new_pr.select { |pr| remaining.delete?(pr[:number]) } : new_pr)
        print_in_same_line("Fetching merged dates... #{pull_requests.length}")
        break if remaining && remaining.empty?
      end
      print_empty_line

      Helper.log.info "Pull Request count: #{pull_requests.count}"
      pull_requests.map { |pull_request| stringify_keys_deep(pull_request.to_hash) }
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

      barrier = Async::Barrier.new
      semaphore = Async::Semaphore.new(MAXIMUM_CONNECTIONS, parent: barrier)

      Sync do
        client = self.client

        issues.each do |issue|
          semaphore.async do
            issue["events"] = []
            iterate_pages(client, "issue_events", issue["number"], **preview) do |new_event|
              issue["events"].concat(new_event)
            end
            issue["events"] = issue["events"].map { |event| stringify_keys_deep(event.to_hash) }
            current = mutex.synchronize { fetched_count += 1 }
            print_in_same_line("Fetching events for issues and PR: #{current}/#{issues.count}")
          end
        end

        barrier.wait

        # to clear line from prev print
        print_empty_line
      end

      Helper.log.info "Fetching events for issues and PR: #{fetched_count}"
    end

    # Fetch comments for PRs and add them to "comments"
    #
    # @param [Array] prs The array of PRs.
    # @return [Void] No return; PRs are updated in-place.
    def fetch_comments_async(prs)
      barrier = Async::Barrier.new
      semaphore = Async::Semaphore.new(MAXIMUM_CONNECTIONS, parent: barrier)

      Sync do
        client = self.client

        prs.each do |pr|
          semaphore.async do
            comments = []
            missing_page = false
            iterate_pages(client, "issue_comments", pr["number"]) do |page|
              if page.nil?
                missing_page = true
              else
                comments.concat(page)
              end
            end

            if missing_page
              Helper.log.warn "Omitting PR ##{pr['number']} from the changelog because GitHub returned incomplete comments needed to identify its release"
              comments.clear
            end
            pr["comments_incomplete"] = missing_page
            pr["comments"] = comments.map { |comment| stringify_keys_deep(comment.to_hash) }
          end
        end

        barrier.wait
      end

      nil
    end

    # Fetch tag time from repo
    #
    # @param [Hash] tag GitHub data item about a Tag
    #
    # @return [Time] time of specified tag
    def fetch_date_of_tag(tag)
      commit_data = fetch_commit(tag["commit"]["sha"])
      commit_data = stringify_keys_deep(commit_data.to_hash)

      commit_data["commit"]["committer"]["date"]
    end

    # Fetch commit for specified event
    #
    # @param [String] commit_id the SHA of a commit to fetch
    # @return [Hash]
    def fetch_commit(commit_id)
      @commits_by_sha.fetch(commit_id) do
        found = commits.find { |commit| commit["sha"] == commit_id }
        @commits_by_sha[commit_id] = found ? stringify_keys_deep(found.to_hash) : lookup_commit(commit_id)
      end
    end

    # Fetch all commits
    #
    # @return [Array] Commits in a repo.
    def commits
      if @commits.empty?
        Sync do
          barrier = Async::Barrier.new
          semaphore = Async::Semaphore.new(MAXIMUM_CONNECTIONS, parent: barrier)

          branch = @options[:release_branch] || default_branch
          if (since_commit = @options[:since_commit])
            iterate_pages(client, "commits_since", since_commit, branch, parent: semaphore) do |new_commits|
              @commits.concat(new_commits)
            end
          else
            iterate_pages(client, "commits", branch, parent: semaphore) do |new_commits|
              @commits.concat(new_commits)
            end
          end

          barrier.wait

          @commits.sort! do |b, a|
            a[:commit][:author][:date] <=> b[:commit][:author][:date]
          end
        end
      end
      @commits
    end

    # Return the oldest commit in a repo
    #
    # @return [Hash] Oldest commit in the github git history.
    def oldest_commit
      commits.last
    end

    # @return [String] Default branch of the repo
    def default_branch
      @default_branch ||= client.repository(user_project)[:default_branch]
    end

    # @param [String] name
    # @return [Array<String>]
    def commits_in_branch(name)
      @branches ||= begin
        all_branches = {}
        iterate_pages(client, "branches") do |branches|
          branches.each { |branch| all_branches[branch[:name]] = branch }
        end
        all_branches
      end

      if (branch = @branches[name])
        commits_in_tag(branch[:commit][:sha])
      else
        []
      end
    end

    # Fetch all SHAs occurring in or before a given tag and add them to
    # "shas_in_tag"
    #
    # @param [Array] tags The array of tags.
    # @return void
    def fetch_tag_shas(tags)
      # Reverse the tags array to gain max benefit from the @commits_in_tag_cache
      tags.reverse_each do |tag|
        tag["shas_in_tag"] = commits_in_tag(tag["commit"]["sha"])
      end
    end

    private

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
      key = commit_cache_key(commit_id) if @options[:commit_cache] && /\A[0-9a-f]{40}\z/.match?(commit_id)
      cached = read_cached_commit(key) if key
      return cached if cached

      commit = check_github_response { client.commit(user_project, commit_id) }
      data = stringify_keys_deep(commit.to_hash)
      write_cached_commit(key, data) if key && data["sha"] == commit_id
      data
    end

    def commit_cache_key(sha)
      token = @options[:token].presence || ENV[CHANGELOG_GITHUB_TOKEN]
      scope = [client.api_endpoint, user_project, token].join("\0")
      "commit-v1/#{Digest::SHA256.hexdigest(scope)}/#{sha}"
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

    # @param [Set] shas
    # @param [Object] sha
    def commits_in_tag(sha, shas = Set.new)
      # Reduce multiple runs for the same tag
      return @commits_in_tag_cache[sha] if @commits_in_tag_cache.key?(sha)

      @graph ||= commits.map { |commit| [commit[:sha], commit] }.to_h
      return shas unless (current = @graph[sha])

      queue = [current]
      while queue.any?
        commit = queue.shift
        if @commits_in_tag_cache.key?(commit[:sha])
          # If we've already processed this sha in a previous run, just grab
          # its parents from the cache
          shas.merge(@commits_in_tag_cache[commit[:sha]])
        elsif shas.include?(commit[:sha])
          # If we've already processed this sha in the current run, stop there
          # for the current commit because its parents have already been
          # queued/processed. Jump to the next queued commit.
          next
        else
          shas.add(commit[:sha])
          enqueue_parents(commit, queue, shas)
        end
      end

      @commits_in_tag_cache[sha] = shas
      shas
    end

    def enqueue_parents(commit, queue, shas)
      commit[:parents].each do |parent|
        next if shas.include?(parent[:sha])

        # --since-commit can leave parents outside the fetched history.
        parent_commit = @graph[parent[:sha]]
        queue.push(parent_commit) if parent_commit
      end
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

    # Exception raised to warn about moved repositories.
    MovedPermanentlyError = Class.new(RuntimeError)

    # Iterates through all pages until there are no more :next pages to follow
    # yields the result per page
    #
    # @param [Octokit::Client] client
    # @param [String] method (eg. 'tags')
    # @param [Array] arguments
    # @param [Async::Semaphore] parent
    #
    # @yield [Sawyer::Resource] An OctoKit-provided response (which can be empty)
    #
    # @return [void]
    # @param [Hash] options
    def iterate_pages(client, method, *arguments, parent: nil, **options)
      arguments.unshift(user_project) unless method == "get"
      options = DEFAULT_REQUEST_OPTIONS.merge(options)

      check_github_response { client.send(method, *arguments, **options) }
      last_response = client.last_response.tap do |response|
        raise(MovedPermanentlyError, response.data[:url]) if response.status == 301
      end

      yield(last_response.data)

      if parent && (last = last_response.rels[:last])
        last_page = Integer(querystring_as_hash(last.href)["page"])
        tasks = (2..last_page).map do |page|
          parent.async do
            check_github_response { client.send(method, *arguments, page: page, **options) }
          end
        end
        tasks.each { |task| yield(task.wait) }
      else
        until (next_one = last_response.rels[:next]).nil?
          last_response = check_github_response { next_one.get }
          yield(last_response.data)
        end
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
        wait_before_retry(delay)
        retry
      end
    rescue MovedPermanentlyError => e
      fail_with_message(e, "The repository has moved, update your configuration")
    rescue Octokit::Forbidden => e
      raise if rate_limited?(e)

      fail_with_message(e, "Exceeded retry limit")
    rescue Octokit::Unauthorized => e
      fail_with_message(e, "Error: wrong GitHub token")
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

    def wait_before_retry(delay)
      if (task = Async::Task.current?)
        task.sleep(delay)
      else
        sleep(delay)
      end
    end

    # Presents the exception, and the aborts with the message.
    # @param [Object] message
    # @param [Object] error
    def fail_with_message(error, message)
      Helper.log.error("#{error.class}: #{error.message}")
      sys_abort(message)
    end

    # @param [Object] msg
    def sys_abort(msg)
      abort(msg)
    end

    # Print specified line on the same string
    #
    # @param [String] log_string
    def print_in_same_line(log_string)
      print "#{log_string}\r"
    end

    # Print long line with spaces on same line to clear prev message
    def print_empty_line
      print_in_same_line("                                                                       ")
    end

    # Returns GitHub token. First try to use variable, provided by --token option,
    # otherwise try to fetch it from CHANGELOG_GITHUB_TOKEN env variable.
    #
    # @return [String]
    def fetch_github_token
      env_var = @options[:token].presence || ENV["CHANGELOG_GITHUB_TOKEN"]

      Helper.log.warn NO_TOKEN_PROVIDED unless env_var

      env_var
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
