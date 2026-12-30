# frozen_string_literal: true

module GitHubChangelogGenerator
  RSpec.describe Generator, "parallel releases" do
    let(:options) { Parser.default_options.tap { |opts| opts.merge!(user: "org", project: "repo", verbose: false) } }
    let(:generator) { described_class.new(options) }
    let(:fetcher) { OctoFetcher.new(options) }
    let(:tags) do
      %w[0.2.4 0.3.1 0.2.5 0.3.2].map { |name| { "name" => name, "commit" => { "sha" => name } } }
    end

    before do
      allow(OctoFetcher).to receive(:new).and_return(fetcher)
      allow(fetcher).to receive(:fetch_all_tags).and_return(tags)
      allow(fetcher).to receive(:fetch_closed_issues_and_pr).and_return([[], []])
      allow(fetcher).to receive(:fetch_date_of_tag) { |tag| Time.utc(2026, 1, tags.index(tag) + 1) }
      allow(fetcher).to receive(:commits).and_return(
        [{ sha: "0.3.2", parents: [{ sha: "intermediate" }] },
         { sha: "intermediate", parents: [{ sha: "0.3.1" }] },
         { sha: "0.3.1", parents: [] },
         { sha: "0.2.5", parents: [{ sha: "0.2.4" }] },
         { sha: "0.2.4", parents: [] }]
      )
    end

    it "compares each release with its latest tagged ancestor even without PRs" do
      output = generator.compound_changelog
      expect(output).to include("compare/0.2.4...0.2.5", "compare/0.3.1...0.3.2")
      expect(output).not_to include("compare/0.2.5...0.3.2", "compare/0.3.1...0.2.5")
    end

    it "uses a tagged direct parent when the maintenance tag is outside the loaded branch" do
      allow(fetcher).to receive(:commits).and_return([])
      allow(fetcher).to receive(:fetch_commit).and_return("parents" => [])
      allow(fetcher).to receive(:fetch_commit).with("0.2.5").and_return("parents" => [{ "sha" => "0.2.4" }])
      allow(fetcher).to receive(:oldest_commit).and_return(nil)
      expect(generator.compound_changelog).to include("compare/0.2.4...0.2.5")
    end

    it "keeps the comparison ancestor even outside the selected range" do
      options[:after] = "0.3.1"
      output = generator.compound_changelog
      expect(output).to include("compare/0.3.1...0.3.2")
      expect(output).to include("compare/0.2.4...0.2.5")
      expect(output).not_to include("## [0.2.4]")
    end

    context "when only the main branch graph is loaded" do
      before do
        options[:branch] = "main"
        allow(fetcher).to receive(:commits).and_return([{ sha: "0.3.2", parents: [{ sha: "0.3.1" }] }, { sha: "0.3.1", parents: [] }])
        allow(fetcher).to receive(:fetch_commit).with("0.2.5").and_return("parents" => [{ "sha" => "intermediate" }])
      end

      it "recognizes a maintenance tip directly without moving issues or guessing a comparison across a gap" do
        options[:tag] = "0.2.5"
        item = { "title" => "Issue", "labels" => [], "closed_at" => Time.utc(2026, 1, 3) }
        issues = [item.merge("number" => 1), item.merge("number" => 2, "closed_at" => Time.utc(2026, 1, 2))]
        pull = item.merge("number" => 3, "title" => "Maintenance", "pull_request" => {})
        allow(fetcher).to receive(:fetch_closed_issues_and_pr) { [issues, [pull.dup]] }
        allow(fetcher).to receive(:fetch_closed_pull_requests).with([3], unmerged: Set.new).and_return(
          [{ "number" => 3, "merge_commit_sha" => "0.2.5", "merged_at" => Time.utc(2026, 1, 2) }]
        )
        expect(fetcher).to receive(:fetch_events_async).with(issues).twice
        expect(fetcher).not_to receive(:fetch_comments_async)
        output = generator.compound_changelog
        expect(output).to include("## [0.2.5]", "\\#1", "\\#3")
        expect(output.scan("Maintenance").size).to eq(1)
        expect(output).not_to include("\\#2", "Full Changelog")
        options[:compare_link] = false
        expect(described_class.new(options).compound_changelog).to eq(output)
        expect(fetcher).to have_received(:fetch_commit).once
      end

      it "uses the newest reachable tag for pending comparisons and the newest repository tag for issue dates" do
        options[:pending] = true
        allow(fetcher).to receive(:commits).and_return([{ sha: "0.3.1", parents: [] }])
        issues = [4, 5].map { |day| { "number" => day, "title" => "Day #{day}", "labels" => [], "closed_at" => Time.utc(2026, 1, day) } }
        allow(fetcher).to receive(:fetch_closed_issues_and_pr).and_return([issues, []])
        allow(fetcher).to receive(:fetch_events_async)
        output = generator.compound_changelog
        expect(output).to include("compare/0.3.1...main", "Day 5")
        expect(output).not_to include("Day 4", "compare/0.3.2...main")
      end
    end
  end
end
