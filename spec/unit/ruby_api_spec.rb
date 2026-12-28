# frozen_string_literal: true

module GitHubChangelogGenerator
  RSpec.describe "Ruby API" do
    let(:args) { %w[--no-config --repo org/repo --branch main --latest --no-compare-link] }
    let(:base) { "https://api.github.com/repos/org/repo" }
    let(:json) { { "Content-Type" => "application/json" } }

    def page(name)
      [{ name: name, commit: { sha: "a" * 40 } }].to_json
    end

    it "reads each page once without inheriting or changing the embedding application's Octokit settings" do
      previous = [Octokit.auto_paginate, Octokit.api_endpoint, Octokit.access_token]
      Octokit.auto_paginate = true
      Octokit.api_endpoint = "https://other.example.test/"
      Octokit.access_token = "other-app"
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("CHANGELOG_GITHUB_TOKEN").and_return(nil)

      url = "#{base}/tags?per_page=100"
      second = "#{url}&page=2"
      first_page = stub_request(:get, url).to_return(headers: json.merge("Link" => %(<#{second}>; rel="next")), body: page("v2"))
      next_page = stub_request(:get, second).to_return(headers: json, body: page("v1"))
      fetcher = OctoFetcher.new(Parser.parse_options(args))
      expect(fetcher.fetch_all_tags.map { |tag| tag["name"] }).to eq(%w[v2 v1])
      expect(first_page).to have_been_requested.once
      expect(next_page).to have_been_requested.once
      expect(fetcher.client.access_token).to be_falsey
      expect(Octokit.auto_paginate).to be(true)
      expect(Octokit.api_endpoint).to eq("https://other.example.test/")
      expect(Octokit.access_token).to eq("other-app")
    ensure
      Octokit.auto_paginate, Octokit.api_endpoint, Octokit.access_token = previous
    end

    it "returns Markdown without printing it and uses a fresh history for each generator" do
      time = "2026-01-01T00:00:00Z"
      commit = { sha: "a" * 40, parents: [], commit: { author: { date: time }, committer: { date: time } } }
      stub_request(:get, %r{/repos/org/repo/tags\?}).to_return(%w[v1 v2 v2].map { |name| { headers: json, body: page(name) } })
      stub_request(:get, %r{/repos/org/repo/commits\?}).to_return(headers: json, body: [commit].to_json)
      stub_request(:get, %r{/repos/org/repo/issues\?}).to_return(headers: json, body: "[]")
      output = nil
      expect do
        options = Parser.parse_options(args)
        expect(Generator.new(options).compound_changelog).to include("## [v1]")
        output = Generator.new(options).compound_changelog
        expect(output).to include("## [v2]")
        expect(output).not_to include("## [v1]")
      end.to output("").to_stdout
      expect { ChangelogGenerator.new(args).run }.to output(output).to_stdout
    end

    it "reports invalid input and CLI commands to Ruby callers without exiting" do
      [%w[--help], %w[--version], %w[--latest 0]].each do |argv|
        expect { ChangelogGenerator.new(argv).run }.to raise_error(ParserError)
      end
    end

    [401, 403, 404, 429, 500].each do |status|
      it "raises a generation error for HTTP #{status} and keeps the host process running" do
        allow_any_instance_of(OctoFetcher).to receive(:wait_before_retry)
        stub_request(:get, %r{/repos/org/repo/tags\?}).to_return(status: status, headers: json, body: '{"message":"private details"}')
        expect { ChangelogGenerator.new(args).run }.to raise_error(ChangelogGeneratorError) do |error|
          expect(error.message).not_to include("private details")
        end
      end
    end
  end
end
