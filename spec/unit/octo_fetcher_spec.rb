# frozen_string_literal: true

require "tmpdir"

VALID_TOKEN = "0123456789abcdef"
INVALID_TOKEN = "0000000000000000"

describe GitHubChangelogGenerator::OctoFetcher do
  let(:options) do
    {
      user: "github-changelog-generator",
      project: "changelog_test"
    }
  end

  let(:fetcher) { GitHubChangelogGenerator::OctoFetcher.new(options) }

  describe "#fetch_comments_async" do
    let(:client) { instance_double(Octokit::Client) }
    let(:pr) { { "number" => 123 } }
    let(:next_page) { instance_double(Sawyer::Relation, href: "https://api.github.com/items?page=2") }

    before do
      allow(fetcher).to receive(:client).and_return(client)
      allow(client).to receive(:issue_comments)
      allow(client).to receive(:last_response).and_return(
        instance_double(Sawyer::Response, status: 200, data: [{ body: "older comment" }], rels: { next: next_page })
      )
    end

    it "discards partial comments when a later page is missing" do
      allow(next_page).to receive(:get).and_return(
        instance_double(Sawyer::Response, status: 200, data: nil, rels: {})
      )

      expect { fetcher.fetch_comments_async([pr]) }.to raise_error(GitHubChangelogGenerator::ChangelogGeneratorError, /issue_comments/)
      expect(pr).not_to have_key("comments")
    end

    it "keeps complete comment pages in order" do
      allow(next_page).to receive(:get).and_return(
        instance_double(Sawyer::Response, status: 200, data: [{ body: "newer comment" }], rels: {})
      )

      fetcher.fetch_comments_async([pr])

      expect(pr["comments"]).to eq([{ "body" => "older comment" }, { "body" => "newer comment" }])
    end
  end

  describe "#check_github_response" do
    context "when returns successfully" do
      it "returns block value" do
        expect(fetcher.send(:check_github_response) { 1 + 1 }).to eq(2)
      end
    end

    context "when the TLS connection closes unexpectedly" do
      before { allow(fetcher).to receive(:sleep) }

      it "retries and returns the successful response" do
        attempts = 0
        result = fetcher.send(:check_github_response) do
          attempts += 1
          raise Faraday::SSLError, "SSL_read: unexpected eof while reading" if attempts < 3

          :ok
        end

        expect(result).to eq(:ok)
        expect(attempts).to eq(3)
      end

      it "raises after two retries" do
        attempts = 0
        expect do
          fetcher.send(:check_github_response) do
            attempts += 1
            raise Faraday::SSLError, "SSL_read: unexpected eof while reading"
          end
        end.to raise_error(Faraday::SSLError)
        expect(attempts).to eq(3)
      end

      it "does not retry certificate validation errors" do
        expect(fetcher).not_to receive(:sleep)
        expect do
          fetcher.send(:check_github_response) { raise Faraday::SSLError, "certificate verify failed" }
        end.to raise_error(Faraday::SSLError)
      end
    end

    context "when GitHub throttles requests" do
      def rate_limit_error(status, body, headers = {})
        Octokit::Error.from_response(status: status, body: body, response_headers: headers)
      end

      it "honors Retry-After on a 429 response" do
        error = rate_limit_error(429, "Too many requests", "Retry-After" => "17")
        expect(fetcher).to receive(:sleep).with(17)
        operation = [error, :ok]

        result = fetcher.send(:check_github_response) do
          response = operation.shift
          raise response if response.is_a?(Exception)

          response
        end
        expect(result).to eq(:ok)
      end

      it "shares a Retry-After pause with new requests from the same fetcher" do
        error = rate_limit_error(429, "Too many requests", "Retry-After" => "17")
        now = 0
        waits = []
        starts = []
        allow(fetcher).to receive(:monotonic_time) { now }
        allow(fetcher).to receive(:wait_before_retry) do |seconds|
          waits << seconds
          if waits.one?
            now += 2
            fetcher.send(:check_github_response) { starts << [:another, now] }
          else
            now += seconds
          end
        end

        fetcher.send(:check_github_response) do
          starts << [:original, now]
          raise error if starts.one?
        end
        expect(waits).to eq([17, 15])
        expect(starts).to eq([[:original, 0], [:another, 17], [:original, 17]])
      end

      it "does not retry an entire tag list after exhausting the page retry budget" do
        error = rate_limit_error(429, "Too many requests")
        client = instance_double(Octokit::Client)
        allow(fetcher).to receive(:client).and_return(client)
        allow(fetcher).to receive(:wait_before_retry)
        expect(client).to receive(:tags).exactly(described_class::MAX_RATE_LIMIT_RETRIES + 1).times.and_raise(error)
        expect { fetcher.fetch_all_tags }.to raise_error(error.class)
      end

      it "backs off twice and propagates a persistent secondary limit" do
        error = rate_limit_error(403, "You have exceeded a secondary rate limit")
        expect(fetcher).to receive(:sleep).with(60).ordered
        expect(fetcher).to receive(:sleep).with(120).ordered

        expect do
          fetcher.send(:check_github_response) { raise error }
        end.to raise_error(Octokit::TooManyRequests)
      end

      it "waits for the primary limit reset if the remaining quota is zero" do
        allow(Time).to receive(:now).and_return(Time.at(100))
        error = rate_limit_error(403, "API rate limit exceeded",
                                 "x-ratelimit-remaining" => "0", "x-ratelimit-reset" => "200")
        expect(fetcher).to receive(:sleep).with(101)
        expect(fetcher).to receive(:sleep).with(202)

        expect do
          fetcher.send(:check_github_response) { raise error }
        end.to raise_error(Octokit::TooManyRequests)
      end
    end

    context "when raises Octokit::Unauthorized" do
      it "reports authentication failure without exiting the host process" do
        expect { fetcher.send(:check_github_response) { raise Octokit::Unauthorized } }
          .to raise_error(GitHubChangelogGenerator::ChangelogGeneratorError, /401/)
      end
    end

    context "when raises Octokit::Forbidden" do
      it "reports a permission failure without retrying" do
        expect(fetcher).not_to receive(:sleep)
        expect { fetcher.send(:check_github_response) { raise Octokit::Forbidden } }
          .to raise_error(GitHubChangelogGenerator::ChangelogGeneratorError, /403/)
      end
    end
  end

  describe "#fetch_github_token" do
    token = GitHubChangelogGenerator::OctoFetcher::CHANGELOG_GITHUB_TOKEN
    context "when token in ENV exist" do
      before { stub_const("ENV", ENV.to_hash.merge(token => VALID_TOKEN)) }
      subject { fetcher.send(:fetch_github_token) }
      it { is_expected.to eq(VALID_TOKEN) }
    end

    context "when token in ENV is nil" do
      before { stub_const("ENV", ENV.to_hash.merge(token => nil)) }
      subject { fetcher.send(:fetch_github_token) }
      it { is_expected.to be_nil }
    end

    context "when token in options and ENV is nil" do
      let(:options) { { token: VALID_TOKEN } }

      before do
        stub_const("ENV", ENV.to_hash.merge(token => nil))
      end

      subject { fetcher.send(:fetch_github_token) }
      it { is_expected.to eq(VALID_TOKEN) }
    end

    context "when token in options and ENV specified" do
      let(:options) { { token: VALID_TOKEN } }

      before do
        stub_const("ENV", ENV.to_hash.merge(token => "no_matter_what"))
      end

      subject { fetcher.send(:fetch_github_token) }
      it { is_expected.to eq(VALID_TOKEN) }
    end
  end

  describe "ordered batches" do
    it "delivers each batch before requesting the next one" do
      events = []
      consume = ->(number) { events << [:processed, number] }
      fetcher.send(:parallel_requests, 1..4, batch_size: 2, on_result: consume) do |number|
        events << [:requested, number]
        number
      end
      expect(events).to eq([[:requested, 1], [:requested, 2], [:processed, 1], [:processed, 2],
                            [:requested, 3], [:requested, 4], [:processed, 3], [:processed, 4]])
    end

    it "does not deliver a partial batch or start another after a failure" do
      requested = []
      processed = []
      expect do
        fetcher.send(:parallel_requests, 1..6, batch_size: 2, on_result: processed.method(:push)) do |number|
          requested << number
          raise Octokit::ServerError if number == 4

          number
        end
      end.to raise_error(Octokit::ServerError)
      expect(requested).to eq([1, 2, 3, 4])
      expect(processed).to eq([1, 2])
    end
  end

  describe "#fetch_all_tags" do
    it "explains repository access when GitHub returns 404 for the tag list" do
      client = instance_double(Octokit::Client)
      allow(fetcher).to receive(:client).and_return(client)
      allow(client).to receive(:tags).and_raise(Octokit::NotFound)

      expect { fetcher.fetch_all_tags }.to raise_error(
        GitHubChangelogGenerator::ChangelogGeneratorError, %r{github-changelog-generator/changelog_test.*404.*private.*token}i
      )
    end

    it "requests the first page only once and keeps the following page" do
      client = instance_double(Octokit::Client)
      next_page = instance_double(Sawyer::Relation, href: "https://api.github.com/items?page=2")
      allow(fetcher).to receive(:client).and_return(client)
      expect(client).to receive(:tags).once
      allow(client).to receive(:last_response).and_return(
        instance_double(Sawyer::Response, status: 200, data: [{ name: "v2", commit: { sha: "b" } }], rels: { next: next_page })
      )
      allow(next_page).to receive(:get).and_return(
        instance_double(Sawyer::Response, status: 200, data: [{ name: "v1", commit: { sha: "a" } }], rels: {})
      )

      expect(fetcher.fetch_all_tags.map { |tag| tag["name"] }).to eq(%w[v2 v1])
    end

    context "when github_fetch_tags returns tags" do
      it "returns tags" do
        mock_tags = ["tag"]
        allow(fetcher).to receive(:github_fetch_tags).and_return(mock_tags)
        expect(fetcher.fetch_all_tags).to eq(mock_tags)
      end
    end
  end

  describe "#release_history" do
    let(:commits) do
      [
        { sha: "0", parents: [{ sha: "1" }, { sha: "6" }] },
        { sha: "1", parents: [{ sha: "2" }] },
        { sha: "2", parents: [{ sha: "3" }] },
        { sha: "3", parents: [{ sha: "4" }] },
        { sha: "4", parents: [{ sha: "5" }] },
        { sha: "5", parents: [] },
        { sha: "6", parents: [{ sha: "7" }, { sha: "8" }] },
        { sha: "7", parents: [{ sha: "9" }, { sha: "10" }] },
        { sha: "8", parents: [{ sha: "11" }, { sha: "12" }] },
        { sha: "9", parents: [] },
        { sha: "10", parents: [] },
        { sha: "11", parents: [] },
        { sha: "12", parents: [] }
      ]
    end

    let(:tag0) { { "name" => "tag-0", "commit" => { "sha" => "0" } } }
    let(:tag1) { { "name" => "tag-1", "commit" => { "sha" => "1" } } }
    let(:tag6) { { "name" => "tag-6", "commit" => { "sha" => "6" } } }

    before do
      allow(fetcher).to receive(:commits).and_return(commits)
    end

    context "when the branch graph lacks some parents" do
      let(:commits) do
        [
          { sha: "0", parents: [{ sha: "missing" }, { sha: "1" }] },
          { sha: "1", parents: [{ sha: "older" }] }
        ]
      end

      it "follows available merge parents and stops at the history boundary" do
        history = fetcher.release_history([tag0])
        expect(history.commits_in(tag0)).to eq(Set.new(%w[0 1]))
      end
    end

    it "should find all shas with single parents" do
      history = fetcher.release_history([tag1])
      expect(history.commits_in(tag1)).to eq(Set.new(%w[1 2 3 4 5]))
    end

    it "should find all shas with multiple parents" do
      history = fetcher.release_history([tag6])
      expect(history.commits_in(tag6)).to eq(Set.new(%w[6 7 8 9 10 11 12]))
    end

    it "should find all shas with mixed parents" do
      history = fetcher.release_history([tag0])
      expect(history.commits_in(tag0)).to eq(Set.new(%w[0 1 2 3 4 5 6 7 8 9 10 11 12]))
    end
  end

  describe "#github_fetch_tags" do
    context "when wrong token provided", vcr: { cassette_name: "unauthorized", record: :none } do
      let(:options) do
        {
          user: "github-changelog-generator",
          project: "changelog_test",
          token: INVALID_TOKEN
        }
      end

      it "should raise Unauthorized error" do
        expect { fetcher.github_fetch_tags }.to raise_error GitHubChangelogGenerator::ChangelogGeneratorError, /401/
      end
    end

    context "when API call is valid", vcr: { cassette_name: "tags", record: :none } do
      it "should return tags" do
        expect(fetcher.github_fetch_tags).to match([
                                                     hash_including("name" => "v0.0.3", "commit" => hash_including("sha" => "a0cba2b1a1ea9011ab07ee1ac140ba5a5eb8bd90")),
                                                     hash_including("name" => "v0.0.2", "commit" => hash_including("sha" => "9b35bb13dcd15b68e7bcbf10cde5eb937a54f710")),
                                                     hash_including("name" => "v0.0.1", "commit" => hash_including("sha" => "4c2d6d1ed58bdb24b870dcb5d9f2ceed0283d69d")),
                                                     hash_including("name" => "0.0.4", "commit" => hash_including("sha" => "ece0c3ab7142b21064b885061c55ede00ef6ce94"))
                                                   ])
      end

      it "should return tags count" do
        tags = fetcher.github_fetch_tags
        expect(tags.size).to eq(4)
      end
    end
  end

  describe "#fetch_closed_issues_and_pr" do
    def closed_issue(number)
      { number: number, title: "Change", labels: [], closed_at: Time.utc(2026), html_url: "https://example.org/#{number}" }
    end

    it "keeps closed issues and makes no Discussions request by default" do
      issue = closed_issue(37).merge(state_reason: "completed")
      expect(fetcher).to receive(:iterate_pages).once.with(anything, "issues", any_args).and_yield([issue])

      expect(fetcher.fetch_closed_issues_and_pr.first).to contain_exactly(hash_including("number" => 37, "state_reason" => "completed"))
    end

    it "keeps ambiguous matches even when the discussion filter is enabled" do
      original = closed_issue(37).merge(title: "Repeated", user: { id: 7 }, created_at: Time.utc(2020, 12, 24))
      runner = described_class.new(options.merge(exclude_converted_issues: true))
      allow(runner).to receive(:iterate_pages).with(anything, "issues", any_args).and_yield([original, original.merge(number: 38)])
      allow(runner).to receive(:iterate_pages).with(anything, "get", any_args).and_yield([original.merge(number: 185)])

      expect(runner.fetch_closed_issues_and_pr.first.map { |issue| issue["number"] }).to eq([37, 38])
    end

    it "filters converted issues across discussion pages only when requested" do
      created = Time.utc(2020, 12, 24, 5, 25, 47)
      original = closed_issue(37).merge(title: "Encrypt with age", user: { id: 7 }, created_at: created, body: "Example")
      issues = [original, original.merge(number: 38, created_at: created + 1),
                original.merge(number: 39, user: { id: 8 }), original.merge(number: 40, pull_request: {}),
                original.merge(number: 41, title: "Another issue", body: nil)]
      runner = described_class.new(options.merge(exclude_converted_issues: true))
      allow(runner).to receive(:iterate_pages).with(anything, "issues", any_args).and_yield(issues)
      expect(runner).to receive(:iterate_pages).with(anything, "get", "repos/github-changelog-generator/changelog_test/discussions")
                                               .and_yield([]).and_yield([original.merge(number: 185, title: "Renamed")])

      kept, prs = runner.fetch_closed_issues_and_pr
      expect(kept.map { |issue| issue["number"] }).to eq([38, 39, 41])
      expect(prs.map { |pr| pr["number"] }).to eq([40])
    end

    it "stops fetching pages at max_issues" do
      client = instance_double(Octokit::Client, issues: [])
      next_page = instance_double(Sawyer::Relation, href: "https://api.github.com/items?page=2")
      capped_fetcher = described_class.new(options.merge(max_issues: 1))
      allow(capped_fetcher).to receive(:client).and_return(client)
      allow(client).to receive(:last_response).and_return(
        instance_double(Sawyer::Response, status: 200, data: [closed_issue(1)], rels: { next: next_page })
      )

      issues, = capped_fetcher.fetch_closed_issues_and_pr
      expect(issues.map { |issue| issue["number"] }).to eq([1])
    end

    it "fetches numbered pages concurrently and keeps API order" do
      client = instance_double(Octokit::Client)
      last_page = instance_double(Sawyer::Relation, href: "https://api.github.com/issues?page=3")
      first = instance_double(Sawyer::Response, status: 200, data: [closed_issue(1)], rels: { last: last_page })
      allow(fetcher).to receive(:client).and_return(client)
      last_response = first
      allow(client).to receive(:last_response) { last_response }
      allow(client).to receive(:issues).and_return(first.data)
      completed = []
      allow(client).to receive(:issues).with(anything, hash_including(page: 2)) do
        sleep 0.01
        completed << 2
        last_response = instance_double(Sawyer::Response, status: 200, data: [closed_issue(2)], rels: { next: last_page, last: last_page })
        last_response.data
      end
      allow(client).to receive(:issues).with(anything, hash_including(page: 3)) do
        completed << 3
        last_response = instance_double(Sawyer::Response, status: 200, data: [closed_issue(3)], rels: {})
        last_response.data
      end

      issues, = fetcher.fetch_closed_issues_and_pr
      expect(completed).to eq([3, 2])
      expect(issues.map { |issue| issue["number"] }).to eq([1, 2, 3])
    end

    context "when API call is valid", vcr: { cassette_name: "issues", record: :none } do
      it "returns issues" do
        issues, pull_requests = fetcher.fetch_closed_issues_and_pr
        expect(issues.size).to eq(7)
        expect(pull_requests.size).to eq(14)
      end

      it "returns closed issues with string keys and parsed dates" do
        issues, = fetcher.fetch_closed_issues_and_pr
        expect(issues.first).to include(
          "number" => 14, "title" => "Issue closed from commit from PR",
          "user" => hash_including("login" => "skywinder"), "labels" => [],
          "state" => "closed", "closed_at" => Time.utc(2015, 7, 16, 12, 21, 42)
        )
        expect(issues.first).not_to have_key("pull_request")
      end

      it "keeps pull request metadata separate from issue data" do
        _, pull_requests = fetcher.fetch_closed_issues_and_pr
        expect(pull_requests.first).to include(
          "number" => 21, "state" => "closed", "closed_at" => Time.utc(2016, 1, 5, 9, 24, 27),
          "user" => hash_including("login" => "skywinder"),
          "pull_request" => hash_including("html_url" => "https://github.com/skywinder/changelog_test/pull/21")
        )
      end

      it "returns issues with labels" do
        issues, _pull_requests = fetcher.fetch_closed_issues_and_pr
        expected = [[], [], ["Bug"], [], ["enhancement"], ["some label"], []]
        expect(issues.map { |i| i["labels"].map { |l| l["name"] } }).to eq(expected)
      end

      it "returns pull_requests with labels" do
        _issues, pull_requests = fetcher.fetch_closed_issues_and_pr
        expected = [[], [], [], [], [], ["enhancement"], [], [], ["invalid"], [], [], [], [], ["invalid"]]
        expect(pull_requests.map { |i| i["labels"].map { |l| l["name"] } }).to eq(expected)
      end
    end
  end

  describe "#fetch_closed_pull_requests" do
    it "stops before the next page when all candidates were found" do
      client = instance_double(Octokit::Client, pull_requests: [])
      next_page = instance_double(Sawyer::Relation, href: "https://api.github.com/items?page=2")
      allow(fetcher).to receive(:client).and_return(client)
      allow(client).to receive(:last_response).and_return(
        instance_double(Sawyer::Response, status: 200, data: [{ number: 1 }, { number: 2, merged_at: nil }], rels: { next: next_page })
      )

      expect(fetcher.fetch_closed_pull_requests([2])).to eq([{ "number" => 2, "merged_at" => nil }])
    end

    context "when API call is valid", vcr: { cassette_name: "pulls", record: :none } do
      it "returns pull requests" do
        pull_requests = fetcher.fetch_closed_pull_requests
        expect(pull_requests.size).to eq(14)
      end

      it "returns a parsed merge timestamp and its commit SHA" do
        pull_requests = fetcher.fetch_closed_pull_requests

        pr = pull_requests.first
        expect(pr).to include("number" => 21, "state" => "closed", "user" => hash_including("login" => "skywinder"),
                              "merged_at" => Time.utc(2016, 1, 5, 9, 24, 27),
                              "merge_commit_sha" => "48de6bd90d839c8fbe377c499d6d093a26f83f39")
      end
    end
  end

  describe "#fetch_events_async" do
    context "when API call is valid", vcr: { cassette_name: "events", record: :none } do
      it "populates issues" do
        issues = [{ "number" => 14 }]
        fetcher.fetch_events_async(issues)

        sha = "decfe840d1a1b86e0c28700de5362d3365a29555"
        expect(issues.first["events"]).to match([
                                                  hash_including("event" => "referenced", "commit_id" => sha, "created_at" => Time.utc(2015, 7, 16, 12, 21, 16)),
                                                  hash_including("event" => "closed", "commit_id" => sha, "created_at" => Time.utc(2015, 7, 16, 12, 21, 42))
                                                ])
      end
    end
  end

  describe "#fetch_date_of_tag" do
    context "when API call is valid", vcr: { cassette_name: "tag_date", record: :none } do
      it "returns date" do
        tag = { "name" => "v0.0.3",
                "zipball_url" =>
                  "https://api.github.com/repos/skywinder/changelog_test/zipball/v0.0.3",
                "tarball_url" =>
                  "https://api.github.com/repos/skywinder/changelog_test/tarball/v0.0.3",
                "commit" =>
                  { "sha" => "a0cba2b1a1ea9011ab07ee1ac140ba5a5eb8bd90",
                    "url" =>
                      "https://api.github.com/repos/skywinder/changelog_test/commits/a0cba2b1a1ea9011ab07ee1ac140ba5a5eb8bd90" } }

        skywinder = GitHubChangelogGenerator::OctoFetcher.new(
          user: "skywinder",
          project: "changelog_test"
        )
        dt = skywinder.fetch_date_of_tag(tag)
        expect(dt).to eq(Time.parse("2015-03-04 19:01:48 UTC"))
      end
    end
  end

  describe "#querystring_as_hash" do
    it "works on the blank URL" do
      expect { fetcher.send(:querystring_as_hash, "") }.not_to raise_error
    end

    it "where there are no querystring params" do
      expect { fetcher.send(:querystring_as_hash, "http://example.com") }.not_to raise_error
    end

    it "returns a String-keyed Hash of querystring params" do
      expect(fetcher.send(:querystring_as_hash, "http://example.com/o.html?str=18&wis=12")).to include("wis" => "12", "str" => "18")
    end
  end

  describe "#fetch_commit" do
    let(:sha) { "a" * 40 }
    let(:date) { Time.utc(2026, 1, 1) }
    let(:commit) { { sha: sha, parents: [], commit: { author: { date: date }, committer: { date: date } } } }
    let(:response) { instance_double(Sawyer::Response, status: 200) }
    let(:client) { instance_double(Octokit::Client, api_endpoint: "https://api.github.com", last_response: response) }

    it "leaves individual commit lookup failures to the caller" do
      allow(fetcher).to receive_messages(client: client, commits: [])
      allow(client).to receive(:commit).and_raise(Octokit::NotFound)

      expect { fetcher.fetch_commit("missing") }.to raise_error(Octokit::NotFound)
    end

    it "reuses a successful lookup outside the fetched branch history" do
      allow(fetcher).to receive_messages(client: client, commits: [])
      expect(client).to receive(:commit).with("github-changelog-generator/changelog_test", sha).once.and_return(commit)

      expect(Array.new(2) { fetcher.fetch_commit(sha)["sha"] }).to eq([sha, sha])
    end

    it "retries a lookup on the same fetcher after a mismatched SHA or incomplete metadata" do
      allow(fetcher).to receive_messages(client: client, commits: [])
      bad = [commit.merge(sha: "b" * 40), commit.merge(parents: [nil]), commit.except(:parents),
             commit.merge(commit: { author: { date: false }, committer: { date: date } })]
      allow(client).to receive(:commit).and_return(*bad, commit)
      bad.size.times do
        expect { fetcher.fetch_commit(sha) }.to raise_error(GitHubChangelogGenerator::ChangelogGeneratorError, /commit data/)
      end
      expect(fetcher.fetch_commit(sha)["sha"]).to eq(sha)
    end

    it "refreshes a cached commit with incomplete data" do
      runner = described_class.new(options.merge(commit_cache: "cache"))
      allow(runner).to receive_messages(client: client, commits: [], read_cached_commit: { "sha" => sha })
      expect(client).to receive(:commit).with(anything, sha).and_return(commit)
      expect(runner).to receive(:write_cached_commit).with(anything, hash_including("sha" => sha, "parents" => []))
      expect(runner.fetch_commit(sha).dig("commit", "author", "date")).to eq(date)
    end

    it "shares full-SHA lookups across runs with the same credentials only" do
      Dir.mktmpdir do |dir|
        expect(client).to receive(:commit).with(anything, sha).twice.and_return(commit)

        %w[token-a token-a token-b].each do |token|
          runner = described_class.new(options.merge(commit_cache: dir, token: token))
          allow(runner).to receive_messages(client: client, commits: [])
          expect(runner.fetch_commit(sha).dig("commit", "author", "date")).to eq(date)
        end
      end
    end

    context "when API call is valid", vcr: { cassette_name: "commit", record: :none } do
      it "returns commit" do
        sha = "decfe840d1a1b86e0c28700de5362d3365a29555"
        commit = fetcher.fetch_commit(sha)
        expect(commit).to include(
          "sha" => sha,
          "author" => hash_including("login" => "skywinder"),
          "committer" => hash_including("login" => "skywinder"),
          "parents" => [hash_including("sha" => "7ec095e5e3caceacedabf44d0b9b10da17c92e51")]
        )
        expect(commit.dig("commit", "author", "date")).to be_a(Time)
      end
    end
  end

  describe "#commits" do
    it "keeps graph links, distinct dates and nullable authors without retaining response bodies" do
      authored = Time.utc(2025)
      committed = Time.utc(2026)
      metadata = { author: { date: authored }, committer: { date: committed }, message: "Large message" }
      head = { sha: "head", commit: metadata, author: nil, parents: [{ sha: "root", url: "unused" }] }
      root = { sha: "root", commit: metadata, parents: [] }
      expect(fetcher).to receive(:iterate_pages).once.and_yield([head]).and_yield([root])

      result = fetcher.fetch_commit("head")
      expect(result["parents"]).to eq([{ "sha" => "root" }])
      expect(result["author"]).to be_nil
      expect(result.fetch("commit")).not_to have_key("message")
      expect(result.dig("commit", "author", "date")).to eq(authored)
      expect(fetcher.fetch_date_of_tag("commit" => { "sha" => "head" })).to eq(committed)
      expect(fetcher.branch_commit?("root")).to be(true)
    end

    context "when API is valid", vcr: { cassette_name: "commits", record: :none } do
      subject do
        fetcher.commits
      end

      it "returns commits" do
        expect(subject.last["sha"]).to eq("4c2d6d1ed58bdb24b870dcb5d9f2ceed0283d69d")
      end
    end
  end
end
