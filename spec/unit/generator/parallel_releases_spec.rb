# frozen_string_literal: true

module GitHubChangelogGenerator
  RSpec.describe Generator, "parallel releases" do
    let(:options) { Parser.default_options.tap { |opts| opts.merge!(user: "org", project: "repo", base: "", verbose: false) } }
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

    it "respects the lower bound when the previous ancestor is outside the range" do
      options[:since_tag] = "0.3.1"
      output = generator.compound_changelog
      expect(output).to include("compare/0.3.1...0.3.2")
      expect(output).not_to include("compare/0.2.4...0.2.5")
    end
  end
end
