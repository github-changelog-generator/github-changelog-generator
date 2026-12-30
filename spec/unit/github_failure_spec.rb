# frozen_string_literal: true

require "github_changelog_generator/cli"
require "tmpdir"

module GitHubChangelogGenerator
  RSpec.describe "GitHub failure handling" do
    let(:args) { %w[--no-config --repo owner/project --branch main -o out.md] }
    let(:base) { "https://api.github.com/repos/owner/project" }
    let(:sha) { "a" * 40 }
    let(:other) { "b" * 40 }
    let(:date) { "2026-01-01T00:00:00Z" }
    let(:issue) { { number: 1, title: "A fix", closed_at: date, labels: [], html_url: "https://example.org/1" } }
    let(:pull) { issue.merge(number: 2, pull_request: {}) }

    around do |example|
      Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
    end

    def respond_with(path, payload, status: 200, link: nil)
      headers = { "Content-Type" => "application/json" }
      headers["Link"] = link if link
      url = "#{base}/#{path}"
      request = stub_request(:get, url)
      request.with(query: hash_including({})) unless path.include?("?")
      request.to_return(status: status, headers: headers, body: JSON.generate(payload))
    end

    def expect_failure(message)
      expect { ChangelogGenerator.new(args).run }.to raise_error(ChangelogGeneratorError, message)
      expect(File.binread("out.md")).to eq("previous\n")
      expect(Dir.children(".")).to eq(["out.md"])
    end

    def expect_cli_failure(message)
      expect do
        expect { CLI.run(args) }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      end.to output("").to_stdout.and output(message).to_stderr
      expect(File.binread("out.md")).to eq("previous\n")
      expect(Dir.children(".")).to eq(["out.md"])
    end

    def numbered_issues(page, records, link: nil)
      headers = { "Content-Type" => "application/json" }
      headers["Link"] = link if link
      stub_request(:get, "#{base}/issues").with(query: hash_including("page" => page.to_s))
                                          .to_return(status: 200, body: JSON.generate(records), headers: headers)
    end

    before do
      File.binwrite("out.md", "previous\n")
      respond_with("tags", [{ name: "v1", commit: { sha: sha } }])
      respond_with("commits", [{ sha: sha, parents: [], commit: { author: { date: date }, committer: { date: date } } }])
      respond_with("issues", [issue])
      respond_with("issues/1/events", [])
    end

    it "does not replace a file or print Markdown when a closing commit request fails" do
      respond_with("issues/1/events", [{ event: "closed", commit_id: other }])
      respond_with("commits/#{other}", { message: "unavailable" }, status: 500)
      expect do
        expect { CLI.run(args) }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      end.to output("").to_stdout.and output(/GitHub request failed/).to_stderr
      expect(File.binread("out.md")).to eq("previous\n")
    end

    it "allows a missing external closing commit and uses closed_at" do
      respond_with("issues/1/events", [{ event: "closed", commit_id: other }])
      respond_with("commits/#{other}", { message: "not found" }, status: 404)
      expect { ChangelogGenerator.new(args).run }.to output(/another repo/).to_stderr
      expect(File.read("out.md")).to include("A fix")
    end

    it "does not mistake a missing branch for an external closing commit before the first tag" do
      args.concat(%w[--pending --no-compare-link])
      respond_with("tags", [])
      respond_with("issues/1/events", [{ event: "closed", commit_id: other }])
      respond_with("commits", { message: "not found" }, status: 404)
      expect_failure(/commit history/)
    end

    it "leaves stdout empty and preserves the previous file when retries are exhausted" do
      allow_any_instance_of(OctoFetcher).to receive(:wait_before_retry)
      respond_with("issues/1/events", [{ event: "closed", commit_id: other }])
      request = respond_with("commits/#{other}", { message: "API rate limit exceeded" }, status: 403)
      expect { expect_failure(/GitHub request failed/) }.to output("").to_stdout
      expect(request).to have_been_requested.times(OctoFetcher::MAX_RATE_LIMIT_RETRIES + 1)
    end

    it "rejects a missing page of comments even when an earlier page matched a tagged SHA" do
      respond_with("issues", [issue, pull])
      respond_with("pulls", [{ number: 2, merged_at: date }])
      respond_with("issues/2/events", [])
      respond_with("issues/2/comments", [{ body: "rebased commit: #{sha}" }],
                   link: %(<#{base}/issues/2/comments?page=2>; rel="next"))
      respond_with("issues/2/comments?page=2", nil)
      expect_failure(/issue_comments/)
    end

    it "fails when the closed pulls response omits a requested PR" do
      respond_with("issues", [issue, pull])
      respond_with("pulls", [])
      expect_failure(/pull request/i)
    end

    it "distinguishes an absent merge status from an explicitly unmerged PR" do
      respond_with("issues", [issue, pull])
      respond_with("pulls", [{ number: 2 }])
      expect_failure(/pull request/i)
      respond_with("pulls", [{ number: 2, merged_at: nil }])
      expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
      expect(File.read("out.md")).to include("A fix")
    end

    it "does not request merge details for an explicitly unmerged PR in the issue list" do
      respond_with("issues", [issue, pull.merge(pull_request: { merged_at: nil }, title: "Declined")])
      expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
      expect(File.read("out.md")).not_to include("Declined")
      expect(WebMock).not_to have_requested(:get, %r{/pulls})
    end

    it "checks a conflicting merge date on a page already fetched for another PR" do
      declined = pull.merge(pull_request: { merged_at: nil }, title: "Declined")
      respond_with("issues", [issue, declined, pull.merge(number: 3, title: "Another fix")])
      respond_with("issues/3/events", [])
      records = [3, 2].map { |number| { number: number, merged_at: date, merge_commit_sha: sha } }
      respond_with("pulls", records)
      expect_failure(/conflicting.*pull request/i)
      respond_with("pulls", records.reverse)
      expect_cli_failure(/conflicting.*pull request/i)
    end

    it "accepts a matching null merge date alongside a merged PR" do
      declined = pull.merge(pull_request: { merged_at: nil }, title: "Declined")
      respond_with("issues", [declined, pull.merge(number: 3, title: "Another fix")])
      respond_with("issues/3/events", [])
      respond_with("pulls", [{ number: 2, merged_at: nil }, { number: 3, merged_at: date, merge_commit_sha: sha }])
      expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
      expect(File.read("out.md")).to include("Another fix")
      expect(File.read("out.md")).not_to include("Declined")
    end

    it "checks previously unmerged PRs on later pages without fetching pages just for them" do
      declined = pull.merge(pull_request: { merged_at: nil }, title: "Declined")
      respond_with("issues", [declined, pull.merge(number: 3, title: "Another fix")])
      respond_with("issues/3/events", [])
      respond_with("pulls", [{ number: 4, merged_at: nil }], link: %(<#{base}/pulls?page=2>; rel="next"))
      merged = { number: 3, merged_at: date, merge_commit_sha: sha }
      respond_with("pulls?page=2", [merged, merged.merge(number: 2)])
      expect_failure(/conflicting.*pull request/i)

      respond_with("pulls?page=2", [merged], link: %(<#{base}/pulls?page=3>; rel="next"))
      expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
      expect(File.read("out.md")).to include("Another fix")
      expect(File.read("out.md")).not_to include("Declined")
      expect(WebMock).not_to have_requested(:get, "#{base}/pulls?page=3")
    end

    it "still needs merge details for a merged PR with a matching milestone" do
      respond_with("issues", [pull.merge(pull_request: { merged_at: date }, milestone: { state: "closed", title: "v1" })])
      respond_with("pulls", [])
      expect_failure(/pull request/i)
    end

    it "does not silently drop a merged PR when the pulls endpoint reports it as unmerged" do
      respond_with("issues", [issue, pull.merge(title: "Merged fix", pull_request: { merged_at: date })])
      respond_with("pulls", [{ number: 2, merged_at: nil }])
      expect_failure(/conflicting.*pull request/i)
      expect_cli_failure(/conflicting.*pull request/i)
    end

    it "requires both merge timestamps to describe the same instant" do
      respond_with("issues", [issue, pull.merge(title: "Merged fix", pull_request: { merged_at: date })])
      respond_with("issues/2/events", [])
      respond_with("pulls", [{ number: 2, merged_at: "2026-01-02T00:00:00Z", merge_commit_sha: sha }])
      expect_failure(/conflicting.*pull request/i)

      respond_with("pulls", [{ number: 2, merged_at: date, merge_commit_sha: sha }])
      expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
      expect(File.read("out.md")).to include("A fix", "Merged fix")
    end

    it "rejects contradictory reports of the same PR in either order on one page" do
      respond_with("issues", [issue, pull])
      merged = { number: 2, merged_at: date, merge_commit_sha: sha }
      declined = { number: 2, merged_at: nil }
      [[merged, declined], [declined, merged]].each do |records|
        respond_with("pulls", records)
        expect_failure(/conflicting.*pull request/i)
      end
    end

    it "rejects a partial HTTP response even if the first page looks usable" do
      respond_with("issues", [issue], status: 206)
      expect_failure(/issues/)
    end

    it "rejects a missing numbered page" do
      respond_with("issues", [issue], link: %(<#{base}/issues?page=2>; rel="last"))
      stub_request(:get, "#{base}/issues").with(query: hash_including("page" => "2"))
                                          .to_return(status: 200, body: "null", headers: { "Content-Type" => "application/json" })
      expect_failure(/issues/)
    end

    it "rejects a growing last page instead of writing only 200 of 201 issues" do
      records = (1..201).map { |n| issue.merge(number: n, milestone: { state: "closed", title: "v1" }) }
      respond_with("issues", records.first(100), link: %(<#{base}/issues?page=2>; rel="next", <#{base}/issues?page=2>; rel="last"))
      numbered_issues(2, records[100, 100], link: %(<#{base}/issues?page=3>; rel="next", <#{base}/issues?page=3>; rel="last"))
      numbered_issues(3, records.last(1))
      expect_failure(/pagination.*issues/)
      expect_cli_failure(/pagination.*issues/)
    end

    it "rejects a next link past the final parallel page even without a new last link" do
      respond_with("issues", [issue], link: %(<#{base}/issues?page=2>; rel="last"))
      numbered_issues(2, [issue.merge(number: 3)], link: %(<#{base}/issues?page=3>; rel="next"))
      respond_with("issues/3/events", [])
      expect_failure(/pagination.*issues/)
    end

    it "rejects a changed boundary on an intermediate parallel page" do
      respond_with("issues", [issue], link: %(<#{base}/issues?page=3>; rel="last"))
      numbered_issues(2, [issue.merge(number: 3)], link: %(<#{base}/issues?page=2>; rel="last"))
      numbered_issues(3, [issue.merge(number: 4)])
      respond_with("issues/3/events", [])
      respond_with("issues/4/events", [])
      expect_failure(/pagination.*issues/)
    end

    it "checks a parallel page's next link even when the last page number is unchanged" do
      respond_with("issues", [issue], link: %(<#{base}/issues?page=3>; rel="last"))
      numbered_issues(2, [issue.merge(number: 3)], link: %(<#{base}/issues?page=4>; rel="next", <#{base}/issues?page=3>; rel="last"))
      numbered_issues(3, [issue.merge(number: 4)])
      expect_failure(/pagination.*issues/)
    end

    it "distinguishes an empty collection from an empty first page with a continuation" do
      respond_with("issues", [], link: %(<#{base}/issues?page=2>; rel="next", <#{base}/issues?page=2>; rel="last"))
      expect_failure(/pagination.*issues/)
    end

    it "rejects an invalid events response instead of treating it as no closing event" do
      respond_with("issues/1/events", nil)
      expect_failure(/issue_events/)
    end

    it "requires a usable date for closed issues" do
      respond_with("issues", [issue.except(:closed_at)])
      expect_failure(/closing date/)
    end

    it "rejects a tag without a commit and a tag commit without a date" do
      respond_with("tags", [{ name: "broken" }])
      expect_failure(/tag data/)
      respond_with("tags", [{ name: "v2", commit: { sha: other } }])
      [{}, { committer: false }].each do |metadata|
        respond_with("commits", [{ sha: other, parents: [], commit: metadata.merge(author: { date: date }) }])
        expect_failure(/tag commit date/)
      end
    end

    it "rejects incomplete ancestry instead of treating an unknown parent list as a root" do
      respond_with("commits", [{ sha: sha, commit: { author: { date: date }, committer: { date: date } } }])
      expect_failure(/commit history/)
    end

    it "rejects a malformed closing commit instead of treating it as a 404" do
      respond_with("issues/1/events", [{ event: "closed", commit_id: other }])
      respond_with("commits/#{other}", { sha: other, commit: {} })
      expect_failure(/commit data/)
    end

    it "does not publish or cache a partial response from an individual commit lookup" do
      respond_with("issues/1/events", [{ event: "closed", commit_id: other }])
      commit = { sha: other, parents: [], commit: { author: { date: date }, committer: { date: date } } }
      Dir.mktmpdir do |cache|
        args.concat(["--commit-cache", cache])
        respond_with("commits/#{other}", commit, status: 206)
        expect_failure(/commit data/)
        respond_with("commits/#{other}", commit)
        expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
        expect(WebMock).to have_requested(:get, "#{base}/commits/#{other}").twice
      end
    end

    it "rejects malformed metadata in a tag outside the branch" do
      respond_with("tags", [{ name: "v2", commit: { sha: other } }])
      respond_with("commits/#{other}", { sha: other, commit: { committer: false } })
      expect_failure(/commit data/)
    end

    it "uses the loaded branch for a pending merge even with an empty event list" do
      args << "--pending"
      respond_with("commits", [{ sha: other, parents: [{ sha: sha }], commit: { author: { date: date }, committer: { date: date } } },
                               { sha: sha, parents: [], commit: { author: { date: date }, committer: { date: date } } }])
      respond_with("issues", [pull])
      respond_with("pulls", [{ number: 2, merged_at: date, merge_commit_sha: other }])
      respond_with("issues/2/events", [])
      expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
      expect(File.read("out.md")).to include("compare/v1...main", "A fix")
    end

    it "rejects a broken chain of next links" do
      respond_with("issues/1/events", [{ event: "labeled" }],
                   link: %(<#{base}/issues/1/events?page=3>; rel="last", <#{base}/issues/1/events?page=2>; rel="next"))
      respond_with("issues/1/events?page=2", [{ event: "labeled" }])
      expect_failure(/pagination/)
    end

    it "honors a last link first seen on a later events page even when next is missing" do
      respond_with("issues/1/events", [{ event: "labeled" }], link: %(<#{base}/issues/1/events?page=2>; rel="next"))
      respond_with("issues/1/events?page=2", [{ event: "unlabeled" }], link: %(<#{base}/issues/1/events?page=3>; rel="last"))
      respond_with("issues/1/events?page=3", [{ event: "closed", commit_id: sha }])
      expect_failure(/pagination.*issue_events/)
      expect_cli_failure(/pagination.*issue_events/)
    end

    it "remembers a late last link across pages that omit it" do
      respond_with("issues/1/events", [{ event: "labeled" }], link: %(<#{base}/issues/1/events?page=2>; rel="next"))
      respond_with("issues/1/events?page=2", [{ event: "unlabeled" }],
                   link: %(<#{base}/issues/1/events?page=3>; rel="next", <#{base}/issues/1/events?page=4>; rel="last"))
      respond_with("issues/1/events?page=3", [{ event: "labeled" }])
      expect_failure(/pagination.*issue_events/)
    end

    it "accepts a complete chain when the first page only supplies a cursor" do
      respond_with("issues/1/events", [{ event: "labeled" }], link: %(<#{base}/issues/1/events?after=abc>; rel="next"))
      respond_with("issues/1/events?after=abc", [{ event: "unlabeled" }],
                   link: %(<#{base}/issues/1/events?page=3>; rel="next", <#{base}/issues/1/events?page=3>; rel="last"))
      last = respond_with("issues/1/events?page=3", [{ event: "closed", commit_id: sha }])
      expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
      expect(last).to have_been_requested.once
      expect(File.read("out.md")).to include("A fix")
    end

    it "does not follow a skipped, repeated or off-site events page" do
      ["#{base}/issues/1/events?page=3", "#{base}/issues/1/events?page=1", "https://other.example.com/events?page=2"].each do |url|
        respond_with("issues/1/events", [{ event: "labeled" }], link: %(<#{url}>; rel="next"))
        request = stub_request(:get, url).to_return(status: 500)
        expect_failure(/pagination/)
        expect(request).not_to have_been_requested
      end
    end

    it "rejects overlapping issue pages before requesting events" do
      respond_with("issues", [issue], link: %(<#{base}/issues?page=2>; rel="next"))
      respond_with("issues?page=2", [issue])
      expect_failure(/duplicate.*issue/i)
      expect(WebMock).not_to have_requested(:get, %r{/issues/1/events})
    end

    it "rejects malformed fields with generation errors before rendering" do
      [issue.except(:title), issue.except(:number), issue.except(:html_url), issue.except(:labels),
       issue.merge(labels: [{}]), issue.merge(milestone: {}), issue.merge(closed_at: "invalid")].each do |bad|
        respond_with("issues", [bad])
        expect_failure(/GitHub issue/)
      end
    end

    it "rejects a non-date merge status instead of publishing the PR" do
      respond_with("issues", [pull])
      respond_with("pulls", [{ number: 2, merged_at: false, merge_commit_sha: sha }])
      expect_failure(/pull request/i)
    end

    it "rejects malformed tag details without leaking a Ruby type error" do
      [{ name: 123, commit: { sha: sha } }, { name: "v1", commit: "missing" }].each do |tag|
        respond_with("tags", [tag])
        expect_failure(/tag data/)
      end
    end

    it "rejects duplicate commits and gaps in the loaded branch" do
      record = { sha: sha, parents: [], commit: { author: { date: date }, committer: { date: date } } }
      [[], [record, record], [record.merge(parents: [{ sha: other }])], [record.merge(commit: false)]].each do |history|
        respond_with("commits", history)
        expect_failure(/commit history/)
      end
    end

    it "does not cache part of a branch history when a later page fails" do
      respond_with("commits", [{ sha: sha, parents: [], commit: { author: { date: date } } }],
                   link: %(<#{base}/commits?page=2>; rel="last"))
      stub_request(:get, "#{base}/commits").with(query: hash_including("page" => "2"))
                                           .to_return(status: 500, body: "unavailable")
      generator = ChangelogGenerator.new(args)
      2.times do
        expect { generator.run }.to raise_error(ChangelogGeneratorError, /GitHub request failed/)
        expect(File.binread("out.md")).to eq("previous\n")
      end
    end
  end
end
