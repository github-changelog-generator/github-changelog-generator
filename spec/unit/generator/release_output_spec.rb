# frozen_string_literal: true

require "tempfile"

module GitHubChangelogGenerator
  RSpec.describe Generator, "release output" do
    let(:fetcher) { instance_double(OctoFetcher) }
    let(:issues) { [issue(1, 1), issue(3, 3)] }
    let(:pulls) { [] }

    def issue(number, day)
      { "number" => number, "title" => "Change #{number}", "labels" => [],
        "html_url" => "https://example.com/#{number}", "closed_at" => Time.utc(2026, 1, day) }
    end

    def generate(*flags)
      options = Parser.parse_options(%w[--user org --project repo --config-file missing --no-verbose] + ["--base", ""] + flags)
      described_class.new(options).compound_changelog
    end

    before do
      allow(OctoFetcher).to receive(:new).and_return(fetcher)
      allow(fetcher).to receive(:fetch_all_tags) { %w[v2 v1 v3].map { |name| { "name" => name } } }
      allow(fetcher).to receive(:fetch_date_of_tag) { |tag| Time.utc(2026, 1, tag["name"][-1].to_i) }
      allow(fetcher).to receive(:oldest_commit).and_return("sha" => "root")
      allow(fetcher).to receive(:fetch_closed_issues_and_pr) { [issues, pulls] }
      allow(fetcher).to receive(:fetch_tag_shas)
      allow(fetcher).to receive(:fetch_events_async) do |items|
        items.each { |item| item["events"] = [{ "event" => "closed" }] }
      end
    end

    it "selects the latest release by date without widening its issue window" do
      output = generate("--last-tags", "1", "--no-unreleased")
      expect(output).to include("compare/v2...v3", "Change 3")
      expect(output).not_to include("## [v2]", "Change 1")
      expect(generate("--last-tags", "20")).to eq(generate)
    end

    it "counts only visible tagged releases and keeps the original comparison" do
      expect(generate).to include("## [v2]")
      output = generate("--last-tags", "2", "--skip-empty-releases", "--future-release", "v4")
      expect(output).to include("## [v4]", "compare/v2...v3", "## [v1]")
      expect(output).not_to include("## [v2]")
    end

    it "keeps a summary and respects a lower bound when ordinary issues are hidden" do
      issues.last.merge!("labels" => [{ "name" => "summary" }], "body" => "Release summary")
      output = generate("--no-issues", "--since-tag", "v1", "--skip-empty-releases")
      expect(output).to include("## [v3]", "Release summary")
      expect(output).not_to include("## [v2]", "## [v1]")
    end

    it "applies file settings and allows command-line overrides" do
      Tempfile.create do |file|
        file.write("last-tags=1\nskip-empty-releases=true\n")
        file.flush
        expect(generate("--config-file", file.path)).to eq(generate("--last-tags", "1"))
        expect(generate("--config-file", file.path, "--last-tags", "2")).to include("## [v1]")
        expect(generate("--config-file", file.path, "--last-tags", "2", "--no-skip-empty-releases")).to include("## [v2]")
      end
    end

    it "rejects invalid counts before requesting data" do
      expect(fetcher).not_to receive(:fetch_all_tags)
      %w[0 -1 1.5 abc].each do |value|
        expect { generate("--last-tags", value) }.to raise_error(ChangelogGeneratorError, /positive integer/)
      end
    end
  end
end
