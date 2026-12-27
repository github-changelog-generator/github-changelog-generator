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

    it "keeps the formerly unambiguous last-tags abbreviations" do
      expect(generate("--l", "2")).to eq(generate("--last-tags", "2"))
      expect(generate("--la=1")).to eq(generate("--last-tags", "1"))
    end

    it "renders the latest selected tag without pending changes or automatic history" do
      issues << issue(4, 4)
      Dir.mktmpdir do |dir|
        Dir.chdir(dir) do
          File.write("HISTORY.md", "## [absent]\n\nManual notes\n")
          File.write(".github_changelog_generator", "unreleased-only=true\nlast-tags=2\n")
          options = Parser.parse_options(%w[-u org -p repo --no-verbose --latest])
          output = described_class.new(options).compound_changelog
          expect(output).to eq(generate("--last-tags", "1", "--no-unreleased"))
          expect(generate("--latest", "--due-tag", "v3")).to include("## [v2]")
        end
      end
    end

    it "honors later flags and keeps an explicit empty base working" do
      expect(generate("--latest", "--last-tags", "2", "--unreleased", "--future-release", "v4"))
        .to eq(generate("--last-tags", "2", "--future-release", "v4"))
      expect(generate("--unreleased-only", "--latest")).to eq(generate("--latest"))

      Tempfile.create do |file|
        file.write("Manual notes\n")
        file.flush
        expect(generate("--base", file.path, "--no-base")).to eq(generate("--base", ""))
        expect(generate("--latest", "--base", file.path)).to include("Manual notes")
        expect(generate("--no-base", "-b", file.path)).to include("Manual notes")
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

    it "warns once per ignored option and still renders only the pending entry" do
      expect do
        expect(generate("--no-unreleased", "--unreleased-only", "--last-tags", "1", "--future-release", "v4")).to include("## [v4]")
      end.to output(<<~WARNINGS).to_stderr
        Warning: --unreleased-only overrides --no-unreleased.
        Warning: --unreleased-only ignores --last-tags.
      WARNINGS
    end

    it "preserves the suppression of a named future release" do
      expect do
        expect(generate("--no-unreleased", "--future-release", "v4")).not_to include("## [v4]")
      end.to output("Warning: --no-unreleased ignores --future-release.\n").to_stderr
    end

    it "checks the final configuration without exposing values" do
      Tempfile.create do |file|
        file.write("add-sections={}\nexclude-tags-regex=v2\nunreleased=false\n")
        file.flush
        expect do
          result = generate("--config-file", file.path, "--configure-sections", "{}", "--exclude-tags", "v1",
                            "--unreleased", "--future-release", "v4")
          expect(result).to include("## [v2]", "## [v4]")
          expect(result).not_to include("## [v1]")
        end.to output(<<~WARNINGS).to_stderr
          Warning: --exclude-tags overrides --exclude-tags-regex.
          Warning: --configure-sections overrides --add-sections.
        WARNINGS
      end
    end

    it "keeps configured sections when a project file disables additional sections" do
      rules = '{"bugs":{"prefix":"Bugs","labels":["bug"]}}'
      issues.last["labels"] = [{ "name" => "bug" }]
      Tempfile.create do |file|
        file.puts("configure-sections=#{rules}", "add-sections=false")
        file.flush
        expected = generate("--configure-sections", rules)
        expect(expected).to include("Bugs", "Change 3")
        expect do
          expect(generate("--config-file", file.path)).to eq(expected)
        end.not_to output.to_stderr
      end
    end

    it "stays quiet for compatible options and defaults" do
      expect do
        generate
        generate("--last-tags", "1", "--no-unreleased", "--skip-empty-releases")
        generate("--add-sections", "{}", "--future-release", "v4", "--unreleased-only")
      end.not_to output.to_stderr
    end

    it "rejects invalid counts before requesting data" do
      expect(fetcher).not_to receive(:fetch_all_tags)
      %w[0 -1 1.5 abc].each do |value|
        expect { generate("--last-tags", value) }.to raise_error(ChangelogGeneratorError, /positive integer/)
      end
    end

    it "shifts only displayed dates and preserves the UTC boundary" do
      output = generate("--issue-line-date", "--date-offset=-08:00", "--date-format", "%F %R %z", "--last-tags", "1")
      expect(output).to include("tree/v3) (2026-01-02 16:00 -0800)", "- 2026-01-02 16:00 -0800 Change 3")
      expect(output).not_to include("## [v2]", "Change 1")
      expect(generate("--date-offset", "+05:30", "--date-format", "%R")).to include("tree/v3) (05:30)")
      expect(generate).to include("tree/v3) (2026-01-03)", "- Change 3")
    end

    it "rejects invalid offsets before requesting data" do
      expect(fetcher).not_to receive(:fetch_all_tags)
      %w[24:00 +24:00 -02:60 UTC].each do |value|
        expect { generate("--date-offset", value) }.to raise_error(ChangelogGeneratorError, /signed UTC offset/)
      end
    end

    it "keeps summary bodies intact when displaying dates and plain issue numbers" do
      issues.first.merge!("labels" => [{ "name" => "summary" }], "body" => "Manual [link](https://example.com)")
      output = generate("--no-issue-links", "--issue-line-date")
      expect(output).to include("2026-01-03 Change 3 \\#3", "\nManual [link](https://example.com)\n")
      expect(output).not_to include("https://example.com/3")
    end

    it "never strips the configured header from a generated release summary" do
      issues.first.merge!("labels" => [{ "name" => "summary" }], "body" => "## Changelog details\n\nSee # Changelog.")
      expect(generate).to include("## Changelog details\n\nSee # Changelog.")
    end

    context "with pull requests" do
      let(:pulls) do
        [8, 7, 9].map do |number|
          user = { "login" => number == 7 ? "OctoCat" : "other", "html_url" => "https://example.com/user" }
          issue(number, 3).merge("pull_request" => {}, "user" => number == 9 ? nil : user)
        end
      end

      before do
        allow(fetcher).to receive(:fetch_closed_pull_requests) do |numbers|
          numbers.map do |number|
            { "number" => number, "merged_at" => Time.utc(2026, 1, number == 7 ? 2 : 1), "merge_commit_sha" => number.to_s }
          end
        end
        allow(fetcher).to receive(:fetch_tag_shas) do |tags|
          tags.each { |tag| tag["shas_in_tag"] = tag["name"] == "v3" ? %w[7 8 9] : [] }
        end
      end

      it "uses merge dates and descending PR numbers only when requested" do
        expect(generate.scan(/Change [789]/)).to eq(["Change 8", "Change 7", "Change 9"])
        output = generate("--sort-prs-by-merge-date", "--issue-line-date", "--no-issue-links")
        expect(output.scan(/Change [789]/)).to eq(["Change 7", "Change 9", "Change 8"])
        expect(output).to include("2026-01-02 Change 7 \\#7 ([OctoCat](https://example.com/user))", "compare/v2...v3")
        expect(output).not_to include("https://example.com/7")
      end

      it "filters PR logins before lookups and retains issues and deleted accounts" do
        issues.last["user"] = { "login" => "OctoCat" }
        output = generate("--exclude-pr-authors", "bot,octocat")
        expect(fetcher).to have_received(:fetch_closed_pull_requests).with([8, 9])
        expect(output).to include("Change 3", "Change 8", "Change 9")
        expect(output).not_to include("Change 7")
      end
    end
  end
end
