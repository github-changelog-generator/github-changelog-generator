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
    let(:next_page) { instance_double(Sawyer::Relation) }

    before do
      allow(fetcher).to receive(:client).and_return(client)
      allow(client).to receive(:issue_comments)
      allow(client).to receive(:last_response).and_return(
        instance_double(Sawyer::Response, status: 200, data: [{ body: "older comment" }], rels: { next: next_page })
      )
    end

    it "discards partial comments when a later page is missing" do
      allow(next_page).to receive(:get).and_return(
        instance_double(Sawyer::Response, data: nil, rels: {})
      )

      fetcher.fetch_comments_async([pr])

      expect(pr["comments"]).to eq([])
      expect(pr["comments_incomplete"]).to be(true)
    end

    it "keeps complete comment pages in order" do
      allow(next_page).to receive(:get).and_return(
        instance_double(Sawyer::Response, data: [{ body: "newer comment" }], rels: {})
      )

      fetcher.fetch_comments_async([pr])

      expect(pr["comments"]).to eq([{ "body" => "older comment" }, { "body" => "newer comment" }])
      expect(pr["comments_incomplete"]).to be(false)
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
      it "aborts" do
        expect(fetcher).to receive(:sys_abort).with("Error: wrong GitHub token")
        fetcher.send(:check_github_response) { raise(Octokit::Unauthorized) }
      end
    end

    context "when raises Octokit::Forbidden" do
      it "aborts without retrying" do
        expect(fetcher).not_to receive(:sleep)
        expect(fetcher).to receive(:sys_abort).with("Exceeded retry limit")
        fetcher.send(:check_github_response) { raise(Octokit::Forbidden) }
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

  describe "#fetch_all_tags" do
    it "explains repository access when GitHub returns 404 for the tag list" do
      client = instance_double(Octokit::Client)
      allow(fetcher).to receive(:client).and_return(client)
      allow(client).to receive(:tags).and_raise(Octokit::NotFound)

      expect { fetcher.fetch_all_tags }.to raise_error(
        SystemExit, %r{github-changelog-generator/changelog_test.*404.*private.*token}i
      )
    end

    it "requests the first page only once and keeps the following page" do
      client = instance_double(Octokit::Client)
      next_page = instance_double(Sawyer::Relation)
      allow(fetcher).to receive(:client).and_return(client)
      expect(client).to receive(:tags).once
      allow(client).to receive(:last_response).and_return(
        instance_double(Sawyer::Response, status: 200, data: [{ name: "v2" }], rels: { next: next_page })
      )
      allow(next_page).to receive(:get).and_return(
        instance_double(Sawyer::Response, data: [{ name: "v1" }], rels: {})
      )

      expect(fetcher.fetch_all_tags).to eq([{ "name" => "v2" }, { "name" => "v1" }])
    end

    context "when github_fetch_tags returns tags" do
      it "returns tags" do
        mock_tags = ["tag"]
        allow(fetcher).to receive(:github_fetch_tags).and_return(mock_tags)
        expect(fetcher.fetch_all_tags).to eq(mock_tags)
      end
    end
  end

  describe "#fetch_tag_shas" do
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

    context "when --since-commit excludes some parents" do
      let(:commits) do
        [
          { sha: "0", parents: [{ sha: "missing" }, { sha: "1" }] },
          { sha: "1", parents: [{ sha: "older" }] }
        ]
      end

      it "follows available merge parents and stops at the history boundary" do
        fetcher.fetch_tag_shas([tag0])
        expect(tag0["shas_in_tag"]).to eq(Set.new(%w[0 1]))
      end
    end

    it "should find all shas with single parents" do
      fetcher.fetch_tag_shas([tag1])
      expect(tag1["shas_in_tag"]).to eq(Set.new(%w[1 2 3 4 5]))
    end

    it "should find all shas with multiple parents" do
      fetcher.fetch_tag_shas([tag6])
      expect(tag6["shas_in_tag"]).to eq(Set.new(%w[6 7 8 9 10 11 12]))
    end

    it "should find all shas with mixed parents" do
      fetcher.fetch_tag_shas([tag0])
      expect(tag0["shas_in_tag"]).to eq(Set.new(%w[0 1 2 3 4 5 6 7 8 9 10 11 12]))
    end
  end

  describe "#github_fetch_tags" do
    context "when wrong token provided", :vcr do
      let(:options) do
        {
          user: "github-changelog-generator",
          project: "changelog_test",
          token: INVALID_TOKEN
        }
      end

      it "should raise Unauthorized error" do
        expect { fetcher.github_fetch_tags }.to raise_error SystemExit, "Error: wrong GitHub token"
      end
    end

    context "when API call is valid", :vcr do
      it "should return tags" do
        expected_tags = [{ "name" => "v0.0.3",
                           "zipball_url" =>
                             "https://api.github.com/repos/skywinder/changelog_test/zipball/v0.0.3",
                           "tarball_url" =>
                             "https://api.github.com/repos/skywinder/changelog_test/tarball/v0.0.3",
                           "commit" =>
                             { "sha" => "a0cba2b1a1ea9011ab07ee1ac140ba5a5eb8bd90",
                               "url" =>
                                 "https://api.github.com/repos/skywinder/changelog_test/commits/a0cba2b1a1ea9011ab07ee1ac140ba5a5eb8bd90" } },
                         { "name" => "v0.0.2",
                           "zipball_url" =>
                             "https://api.github.com/repos/skywinder/changelog_test/zipball/v0.0.2",
                           "tarball_url" =>
                             "https://api.github.com/repos/skywinder/changelog_test/tarball/v0.0.2",
                           "commit" =>
                             { "sha" => "9b35bb13dcd15b68e7bcbf10cde5eb937a54f710",
                               "url" =>
                                 "https://api.github.com/repos/skywinder/changelog_test/commits/9b35bb13dcd15b68e7bcbf10cde5eb937a54f710" } },
                         { "name" => "v0.0.1",
                           "zipball_url" =>
                             "https://api.github.com/repos/skywinder/changelog_test/zipball/v0.0.1",
                           "tarball_url" =>
                             "https://api.github.com/repos/skywinder/changelog_test/tarball/v0.0.1",
                           "commit" =>
                             { "sha" => "4c2d6d1ed58bdb24b870dcb5d9f2ceed0283d69d",
                               "url" =>
                                 "https://api.github.com/repos/skywinder/changelog_test/commits/4c2d6d1ed58bdb24b870dcb5d9f2ceed0283d69d" } },
                         { "name" => "0.0.4",
                           "zipball_url" =>
                             "https://api.github.com/repos/skywinder/changelog_test/zipball/0.0.4",
                           "tarball_url" =>
                             "https://api.github.com/repos/skywinder/changelog_test/tarball/0.0.4",
                           "commit" =>
                             { "sha" => "ece0c3ab7142b21064b885061c55ede00ef6ce94",
                               "url" =>
                                 "https://api.github.com/repos/skywinder/changelog_test/commits/ece0c3ab7142b21064b885061c55ede00ef6ce94" } }]

        expect(fetcher.github_fetch_tags).to eq(expected_tags)
      end

      it "should return tags count" do
        tags = fetcher.github_fetch_tags
        expect(tags.size).to eq(4)
      end
    end
  end

  describe "#fetch_closed_issues_and_pr" do
    it "keeps closed issues and makes no Discussions request by default" do
      issue = { number: 37, state_reason: "completed" }
      expect(fetcher).to receive(:iterate_pages).once.with(anything, "issues", any_args).and_yield([issue])

      expect(fetcher.fetch_closed_issues_and_pr.first).to eq([{ "number" => 37, "state_reason" => "completed" }])
    end

    it "keeps ambiguous matches even when the discussion filter is enabled" do
      original = { number: 37, title: "Repeated", user: { id: 7 }, created_at: Time.utc(2020, 12, 24) }
      runner = described_class.new(options.merge(exclude_converted_issues: true))
      allow(runner).to receive(:iterate_pages).with(anything, "issues", any_args).and_yield([original, original.merge(number: 38)])
      allow(runner).to receive(:iterate_pages).with(anything, "get", any_args).and_yield([original.merge(number: 185)])

      expect(runner.fetch_closed_issues_and_pr.first.map { |issue| issue["number"] }).to eq([37, 38])
    end

    it "filters converted issues across discussion pages only when requested" do
      created = Time.utc(2020, 12, 24, 5, 25, 47)
      original = { number: 37, title: "Encrypt with age", user: { id: 7 }, created_at: created, body: "Example" }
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
      next_page = instance_double(Sawyer::Relation)
      capped_fetcher = described_class.new(options.merge(max_issues: 1))
      allow(capped_fetcher).to receive(:client).and_return(client)
      allow(client).to receive(:last_response).and_return(
        instance_double(Sawyer::Response, status: 200, data: [{ number: 1 }], rels: { next: next_page })
      )

      issues, = capped_fetcher.fetch_closed_issues_and_pr
      expect(issues).to eq([{ "number" => 1 }])
    end

    it "fetches numbered pages concurrently and keeps API order" do
      client = instance_double(Octokit::Client)
      last_page = instance_double(Sawyer::Relation, href: "https://api.github.com/issues?page=3")
      first = instance_double(Sawyer::Response, status: 200, data: [{ number: 1 }], rels: { last: last_page })
      allow(fetcher).to receive(:client).and_return(client)
      allow(client).to receive(:last_response).and_return(first)
      allow(client).to receive(:issues).and_return(first.data)
      completed = []
      allow(client).to receive(:issues).with(anything, hash_including(page: 2)) do
        sleep 0.01
        completed << 2
        [{ number: 2 }]
      end
      allow(client).to receive(:issues).with(anything, hash_including(page: 3)) do
        completed << 3
        [{ number: 3 }]
      end

      issues, = fetcher.fetch_closed_issues_and_pr
      expect(completed).to eq([3, 2])
      expect(issues.map { |issue| issue["number"] }).to eq([1, 2, 3])
    end

    context "when API call is valid", :vcr do
      it "returns issues" do
        issues, pull_requests = fetcher.fetch_closed_issues_and_pr
        expect(issues.size).to eq(7)
        expect(pull_requests.size).to eq(14)
      end

      it "returns issue with proper key/values" do
        issues, _pull_requests = fetcher.fetch_closed_issues_and_pr

        expected_issue = { "url" => "https://api.github.com/repos/skywinder/changelog_test/issues/14",
                           "repository_url" => "https://api.github.com/repos/skywinder/changelog_test",
                           "labels_url" =>
                             "https://api.github.com/repos/skywinder/changelog_test/issues/14/labels{/name}",
                           "comments_url" =>
                             "https://api.github.com/repos/skywinder/changelog_test/issues/14/comments",
                           "events_url" =>
                             "https://api.github.com/repos/skywinder/changelog_test/issues/14/events",
                           "html_url" => "https://github.com/skywinder/changelog_test/issues/14",
                           "id" => 95_419_412,
                           "number" => 14,
                           "title" => "Issue closed from commit from PR",
                           "user" =>
                             { "login" => "skywinder",
                               "id" => 3_356_474,
                               "avatar_url" => "https://avatars.githubusercontent.com/u/3356474?v=3",
                               "gravatar_id" => "",
                               "url" => "https://api.github.com/users/skywinder",
                               "html_url" => "https://github.com/skywinder",
                               "followers_url" => "https://api.github.com/users/skywinder/followers",
                               "following_url" =>
                                 "https://api.github.com/users/skywinder/following{/other_user}",
                               "gists_url" => "https://api.github.com/users/skywinder/gists{/gist_id}",
                               "starred_url" =>
                                 "https://api.github.com/users/skywinder/starred{/owner}{/repo}",
                               "subscriptions_url" => "https://api.github.com/users/skywinder/subscriptions",
                               "organizations_url" => "https://api.github.com/users/skywinder/orgs",
                               "repos_url" => "https://api.github.com/users/skywinder/repos",
                               "events_url" => "https://api.github.com/users/skywinder/events{/privacy}",
                               "received_events_url" =>
                                 "https://api.github.com/users/skywinder/received_events",
                               "type" => "User",
                               "site_admin" => false },
                           "labels" => [],
                           "state" => "closed",
                           "locked" => false,
                           "assignee" => nil,
                           "assignees" => [],
                           "milestone" => nil,
                           "comments" => 0,
                           "created_at" => "2015-07-16T12:06:08Z",
                           "updated_at" => "2015-07-16T12:21:42Z",
                           "closed_at" => "2015-07-16T12:21:42Z",
                           "body" => "" }

        # Convert times to Time
        expected_issue.each_pair do |k, v|
          expected_issue[k] = Time.parse(v) if v.to_s.start_with?("2015-")
        end

        expect(issues.first).to eq(expected_issue)
      end

      it "returns pull request with proper key/values" do
        _issues, pull_requests = fetcher.fetch_closed_issues_and_pr

        expected_pr = { "url" => "https://api.github.com/repos/skywinder/changelog_test/issues/21",
                        "repository_url" => "https://api.github.com/repos/skywinder/changelog_test",
                        "labels_url" =>
                          "https://api.github.com/repos/skywinder/changelog_test/issues/21/labels{/name}",
                        "comments_url" =>
                          "https://api.github.com/repos/skywinder/changelog_test/issues/21/comments",
                        "events_url" =>
                          "https://api.github.com/repos/skywinder/changelog_test/issues/21/events",
                        "html_url" => "https://github.com/skywinder/changelog_test/pull/21",
                        "id" => 124_925_759,
                        "number" => 21,
                        "title" => "Merged br (should appear in change log with  #20)",
                        "user" =>
                          { "login" => "skywinder",
                            "id" => 3_356_474,
                            "avatar_url" => "https://avatars.githubusercontent.com/u/3356474?v=3",
                            "gravatar_id" => "",
                            "url" => "https://api.github.com/users/skywinder",
                            "html_url" => "https://github.com/skywinder",
                            "followers_url" => "https://api.github.com/users/skywinder/followers",
                            "following_url" =>
                              "https://api.github.com/users/skywinder/following{/other_user}",
                            "gists_url" => "https://api.github.com/users/skywinder/gists{/gist_id}",
                            "starred_url" =>
                              "https://api.github.com/users/skywinder/starred{/owner}{/repo}",
                            "subscriptions_url" => "https://api.github.com/users/skywinder/subscriptions",
                            "organizations_url" => "https://api.github.com/users/skywinder/orgs",
                            "repos_url" => "https://api.github.com/users/skywinder/repos",
                            "events_url" => "https://api.github.com/users/skywinder/events{/privacy}",
                            "received_events_url" =>
                              "https://api.github.com/users/skywinder/received_events",
                            "type" => "User",
                            "site_admin" => false },
                        "labels" => [],
                        "state" => "closed",
                        "locked" => false,
                        "assignee" => nil,
                        "assignees" => [],
                        "milestone" => nil,
                        "comments" => 0,
                        "created_at" => "2016-01-05T09:24:08Z",
                        "updated_at" => "2016-01-05T09:26:53Z",
                        "closed_at" => "2016-01-05T09:24:27Z",
                        "pull_request" =>
                          { "url" => "https://api.github.com/repos/skywinder/changelog_test/pulls/21",
                            "html_url" => "https://github.com/skywinder/changelog_test/pull/21",
                            "diff_url" => "https://github.com/skywinder/changelog_test/pull/21.diff",
                            "patch_url" => "https://github.com/skywinder/changelog_test/pull/21.patch" },
                        "body" =>
                          "to test https://github.com/skywinder/github-changelog-generator/pull/305\r\nshould appear in change log with #20" }

        # Convert times to Time
        expected_pr.each_pair do |k, v|
          expected_pr[k] = Time.parse(v) if v.to_s.start_with?("2016-01")
        end

        expect(pull_requests.first).to eq(expected_pr)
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
      next_page = instance_double(Sawyer::Relation)
      allow(fetcher).to receive(:client).and_return(client)
      allow(client).to receive(:last_response).and_return(
        instance_double(Sawyer::Response, status: 200, data: [{ number: 1 }, { number: 2 }], rels: { next: next_page })
      )

      expect(fetcher.fetch_closed_pull_requests([2])).to eq([{ "number" => 2 }])
    end

    context "when API call is valid", :vcr do
      it "returns pull requests" do
        pull_requests = fetcher.fetch_closed_pull_requests
        expect(pull_requests.size).to eq(14)
      end

      it "returns correct pull request keys" do
        pull_requests = fetcher.fetch_closed_pull_requests

        pr = pull_requests.first
        expect(pr.keys).to eq(%w[url id html_url diff_url patch_url issue_url number state locked title user body created_at updated_at closed_at merged_at merge_commit_sha assignee assignees milestone commits_url review_comments_url review_comment_url comments_url statuses_url head base _links])
      end
    end
  end

  describe "#fetch_events_async" do
    context "when API call is valid", :vcr do
      it "populates issues" do
        issues = [{ "url" => "https://api.github.com/repos/skywinder/changelog_test/issues/14",
                    "repository_url" => "https://api.github.com/repos/skywinder/changelog_test",
                    "labels_url" =>
                      "https://api.github.com/repos/skywinder/changelog_test/issues/14/labels{/name}",
                    "comments_url" =>
                      "https://api.github.com/repos/skywinder/changelog_test/issues/14/comments",
                    "events_url" =>
                      "https://api.github.com/repos/skywinder/changelog_test/issues/14/events",
                    "html_url" => "https://github.com/skywinder/changelog_test/issues/14",
                    "id" => 95_419_412,
                    "number" => 14,
                    "title" => "Issue closed from commit from PR",
                    "user" =>
                      { "login" => "skywinder",
                        "id" => 3_356_474,
                        "avatar_url" => "https://avatars.githubusercontent.com/u/3356474?v=3",
                        "gravatar_id" => "",
                        "url" => "https://api.github.com/users/skywinder",
                        "html_url" => "https://github.com/skywinder",
                        "followers_url" => "https://api.github.com/users/skywinder/followers",
                        "following_url" =>
                          "https://api.github.com/users/skywinder/following{/other_user}",
                        "gists_url" => "https://api.github.com/users/skywinder/gists{/gist_id}",
                        "starred_url" =>
                          "https://api.github.com/users/skywinder/starred{/owner}{/repo}",
                        "subscriptions_url" =>
                          "https://api.github.com/users/skywinder/subscriptions",
                        "organizations_url" => "https://api.github.com/users/skywinder/orgs",
                        "repos_url" => "https://api.github.com/users/skywinder/repos",
                        "events_url" => "https://api.github.com/users/skywinder/events{/privacy}",
                        "received_events_url" =>
                          "https://api.github.com/users/skywinder/received_events",
                        "type" => "User",
                        "site_admin" => false },
                    "labels" => [],
                    "state" => "closed",
                    "locked" => false,
                    "assignee" => nil,
                    "assignees" => [],
                    "milestone" => nil,
                    "comments" => 0,
                    "created_at" => "2015-07-16T12:06:08Z",
                    "updated_at" => "2015-07-16T12:21:42Z",
                    "closed_at" => "2015-07-16T12:21:42Z",
                    "body" => "" }]

        # Check that they are blank to begin with
        expect(issues.first["events"]).to be_nil

        fetcher.fetch_events_async(issues)
        issue_events = issues.first["events"]

        expected_events = [{ "id" => 357_462_189,
                             "url" =>
                               "https://api.github.com/repos/skywinder/changelog_test/issues/events/357462189",
                             "actor" =>
                               { "login" => "skywinder",
                                 "id" => 3_356_474,
                                 "avatar_url" => "https://avatars.githubusercontent.com/u/3356474?v=3",
                                 "gravatar_id" => "",
                                 "url" => "https://api.github.com/users/skywinder",
                                 "html_url" => "https://github.com/skywinder",
                                 "followers_url" => "https://api.github.com/users/skywinder/followers",
                                 "following_url" =>
                                   "https://api.github.com/users/skywinder/following{/other_user}",
                                 "gists_url" => "https://api.github.com/users/skywinder/gists{/gist_id}",
                                 "starred_url" =>
                                   "https://api.github.com/users/skywinder/starred{/owner}{/repo}",
                                 "subscriptions_url" =>
                                   "https://api.github.com/users/skywinder/subscriptions",
                                 "organizations_url" => "https://api.github.com/users/skywinder/orgs",
                                 "repos_url" => "https://api.github.com/users/skywinder/repos",
                                 "events_url" => "https://api.github.com/users/skywinder/events{/privacy}",
                                 "received_events_url" =>
                                   "https://api.github.com/users/skywinder/received_events",
                                 "type" => "User",
                                 "site_admin" => false },
                             "event" => "referenced",
                             "commit_id" => "decfe840d1a1b86e0c28700de5362d3365a29555",
                             "commit_url" =>
                               "https://api.github.com/repos/skywinder/changelog_test/commits/decfe840d1a1b86e0c28700de5362d3365a29555",
                             "created_at" => "2015-07-16T12:21:16Z" },
                           { "id" => 357_462_542,
                             "url" =>
                               "https://api.github.com/repos/skywinder/changelog_test/issues/events/357462542",
                             "actor" =>
                               { "login" => "skywinder",
                                 "id" => 3_356_474,
                                 "avatar_url" => "https://avatars.githubusercontent.com/u/3356474?v=3",
                                 "gravatar_id" => "",
                                 "url" => "https://api.github.com/users/skywinder",
                                 "html_url" => "https://github.com/skywinder",
                                 "followers_url" => "https://api.github.com/users/skywinder/followers",
                                 "following_url" =>
                                   "https://api.github.com/users/skywinder/following{/other_user}",
                                 "gists_url" => "https://api.github.com/users/skywinder/gists{/gist_id}",
                                 "starred_url" =>
                                   "https://api.github.com/users/skywinder/starred{/owner}{/repo}",
                                 "subscriptions_url" =>
                                   "https://api.github.com/users/skywinder/subscriptions",
                                 "organizations_url" => "https://api.github.com/users/skywinder/orgs",
                                 "repos_url" => "https://api.github.com/users/skywinder/repos",
                                 "events_url" => "https://api.github.com/users/skywinder/events{/privacy}",
                                 "received_events_url" =>
                                   "https://api.github.com/users/skywinder/received_events",
                                 "type" => "User",
                                 "site_admin" => false },
                             "event" => "closed",
                             "commit_id" => "decfe840d1a1b86e0c28700de5362d3365a29555",
                             "commit_url" =>
                               "https://api.github.com/repos/skywinder/changelog_test/commits/decfe840d1a1b86e0c28700de5362d3365a29555",
                             "created_at" => "2015-07-16T12:21:42Z" }]

        # Convert times to Time
        expected_events.map! do |event|
          event.each_pair do |k, v|
            event[k] = Time.parse(v) if v.to_s =~ /^201[56]-/
          end
        end

        expect(issue_events).to eq(expected_events)
      end
    end
  end

  describe "#fetch_date_of_tag" do
    context "when API call is valid", :vcr do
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
    it "leaves individual commit lookup failures to the caller" do
      client = instance_double(Octokit::Client)
      allow(fetcher).to receive_messages(client: client, commits: [])
      allow(client).to receive(:commit).and_raise(Octokit::NotFound)

      expect { fetcher.fetch_commit("missing") }.to raise_error(Octokit::NotFound)
    end

    it "reuses a successful lookup outside the fetched branch history" do
      client = instance_double(Octokit::Client)
      allow(fetcher).to receive_messages(client: client, commits: [])
      expect(client).to receive(:commit).with("github-changelog-generator/changelog_test", "abc").once
                                        .and_return({ sha: "abc" })

      expect(Array.new(2) { fetcher.fetch_commit("abc") }).to eq([{ "sha" => "abc" }, { "sha" => "abc" }])
    end

    it "shares full-SHA lookups across runs with the same credentials only" do
      Dir.mktmpdir do |dir|
        sha = "a" * 40
        date = Time.utc(2026, 1, 1)
        commit = { sha: sha, commit: { author: { date: date } } }
        client = instance_double(Octokit::Client, api_endpoint: "https://api.github.com")
        expect(client).to receive(:commit).with(anything, sha).twice.and_return(commit)

        %w[token-a token-a token-b].each do |token|
          runner = described_class.new(options.merge(commit_cache: dir, token: token))
          allow(runner).to receive_messages(client: client, commits: [])
          expect(runner.fetch_commit(sha)).to eq("sha" => sha, "commit" => { "author" => { "date" => date } })
        end
      end
    end

    context "when API call is valid", :vcr do
      it "returns commit" do
        event = { "id" => 357_462_189,
                  "url" =>
                    "https://api.github.com/repos/skywinder/changelog_test/issues/events/357462189",
                  "actor" =>
                    { "login" => "github-changelog-generator",
                      "id" => 3_356_474,
                      "avatar_url" => "https://avatars.githubusercontent.com/u/3356474?v=3",
                      "gravatar_id" => "",
                      "url" => "https://api.github.com/users/skywinder",
                      "html_url" => "https://github.com/skywinder",
                      "followers_url" => "https://api.github.com/users/skywinder/followers",
                      "following_url" =>
                        "https://api.github.com/users/skywinder/following{/other_user}",
                      "gists_url" => "https://api.github.com/users/skywinder/gists{/gist_id}",
                      "starred_url" =>
                        "https://api.github.com/users/skywinder/starred{/owner}{/repo}",
                      "subscriptions_url" => "https://api.github.com/users/skywinder/subscriptions",
                      "organizations_url" => "https://api.github.com/users/skywinder/orgs",
                      "repos_url" => "https://api.github.com/users/skywinder/repos",
                      "events_url" => "https://api.github.com/users/skywinder/events{/privacy}",
                      "received_events_url" =>
                        "https://api.github.com/users/skywinder/received_events",
                      "type" => "User",
                      "site_admin" => false },
                  "event" => "referenced",
                  "commit_id" => "decfe840d1a1b86e0c28700de5362d3365a29555",
                  "commit_url" =>
                    "https://api.github.com/repos/skywinder/changelog_test/commits/decfe840d1a1b86e0c28700de5362d3365a29555",
                  "created_at" => "2015-07-16T12:21:16Z" }
        commit = fetcher.fetch_commit(event["commit_id"])

        expectations = [
          %w[sha decfe840d1a1b86e0c28700de5362d3365a29555],
          ["url",
           "https://api.github.com/repos/github-changelog-generator/changelog_test/commits/decfe840d1a1b86e0c28700de5362d3365a29555"],
          # OLD API: "https://api.github.com/repos/skywinder/changelog_test/git/commits/decfe840d1a1b86e0c28700de5362d3365a29555"],
          ["html_url",
           "https://github.com/github-changelog-generator/changelog_test/commit/decfe840d1a1b86e0c28700de5362d3365a29555"],
          ["author",
           { "login" => "skywinder", "node_id" => "MDQ6VXNlcjMzNTY0NzQ=", "id" => 3_356_474, "avatar_url" => "https://avatars.githubusercontent.com/u/3356474?v=4", "gravatar_id" => "", "url" => "https://api.github.com/users/skywinder", "html_url" => "https://github.com/skywinder", "followers_url" => "https://api.github.com/users/skywinder/followers", "following_url" => "https://api.github.com/users/skywinder/following{/other_user}", "gists_url" => "https://api.github.com/users/skywinder/gists{/gist_id}", "starred_url" => "https://api.github.com/users/skywinder/starred{/owner}{/repo}", "subscriptions_url" => "https://api.github.com/users/skywinder/subscriptions", "organizations_url" => "https://api.github.com/users/skywinder/orgs", "repos_url" => "https://api.github.com/users/skywinder/repos", "events_url" => "https://api.github.com/users/skywinder/events{/privacy}", "received_events_url" => "https://api.github.com/users/skywinder/received_events", "type" => "User", "site_admin" => false }],
          ["committer",
           { "login" => "skywinder", "node_id" => "MDQ6VXNlcjMzNTY0NzQ=", "id" => 3_356_474, "avatar_url" => "https://avatars.githubusercontent.com/u/3356474?v=4", "gravatar_id" => "", "url" => "https://api.github.com/users/skywinder", "html_url" => "https://github.com/skywinder", "followers_url" => "https://api.github.com/users/skywinder/followers", "following_url" => "https://api.github.com/users/skywinder/following{/other_user}", "gists_url" => "https://api.github.com/users/skywinder/gists{/gist_id}", "starred_url" => "https://api.github.com/users/skywinder/starred{/owner}{/repo}", "subscriptions_url" => "https://api.github.com/users/skywinder/subscriptions", "organizations_url" => "https://api.github.com/users/skywinder/orgs", "repos_url" => "https://api.github.com/users/skywinder/repos", "events_url" => "https://api.github.com/users/skywinder/events{/privacy}", "received_events_url" => "https://api.github.com/users/skywinder/received_events", "type" => "User", "site_admin" => false }],
          ["parents",
           [{ "sha" => "7ec095e5e3caceacedabf44d0b9b10da17c92e51",
              "url" =>
               "https://api.github.com/repos/github-changelog-generator/changelog_test/commits/7ec095e5e3caceacedabf44d0b9b10da17c92e51",
              # OLD API: "https://api.github.com/repos/skywinder/changelog_test/git/commits/7ec095e5e3caceacedabf44d0b9b10da17c92e51",
              "html_url" =>
               "https://github.com/github-changelog-generator/changelog_test/commit/7ec095e5e3caceacedabf44d0b9b10da17c92e51" }]]
        ]

        expectations.each do |property, value|
          case value
          when String, Array
            expect(commit[property]).to eq(value)
          when Hash
            expect(commit[property]).to include(value)
          end
        end
      end
    end
  end

  describe "#commits" do
    context "when API is valid", :vcr do
      subject do
        fetcher.commits
      end

      it "returns commits" do
        expect(subject.last["sha"]).to eq("4c2d6d1ed58bdb24b870dcb5d9f2ceed0283d69d")
      end
    end
  end
end
