# frozen_string_literal: true

require "tempfile"

module GitHubChangelogGenerator
  RSpec.describe Generator, "release output" do
    let(:fetcher) { instance_double(OctoFetcher) }
    let(:issues) { [issue(1, 1), issue(3, 3)] }
    let(:pulls) { [] }
    let(:graph) do
      %w[root v1 v2 7 8 9 v3].each_with_object({}) do |sha, history|
        history[sha] = { parents: history.empty? ? [] : [{ sha: history.keys.last }] }
      end
    end

    def issue(number, day)
      { "number" => number, "title" => "Change #{number}", "labels" => [],
        "html_url" => "https://example.com/#{number}", "closed_at" => Time.utc(2026, 1, day) }
    end

    def generate(*flags)
      options = Parser.parse_options(%w[--repo org/repo] + (flags.include?("--config") ? [] : ["--no-config"]) + flags)
      described_class.new(options).compound_changelog
    end

    before do
      allow(OctoFetcher).to receive(:new).and_return(fetcher)
      allow(fetcher).to receive(:fetch_all_tags) { %w[v2 v1 v3].map { |name| { "name" => name, "commit" => { "sha" => name } } } }
      allow(fetcher).to receive(:fetch_date_of_tag) { |tag| Time.utc(2026, 1, tag["name"][-1].to_i) }
      allow(fetcher).to receive(:oldest_commit).and_return("sha" => "root")
      allow(fetcher).to receive(:fetch_closed_issues_and_pr) { [issues, pulls] }
      allow(fetcher).to receive(:branch_commit?) { |sha| graph.key?(sha) }
      allow(fetcher).to receive(:release_history) { |tags| ReleaseHistory.new(tags, graph) }
      allow(fetcher).to receive(:fetch_events_async) do |items|
        items.each { |item| item["events"] = [{ "event" => "closed" }] }
      end
    end

    it "defaults to tagged releases only, without inferring a starting tag" do
      issues << issue(4, 4)
      Dir.mktmpdir do |dir|
        Dir.chdir(dir) do
          File.write("HISTORY.md", "## [absent]\n\nManual notes\n")
          expect(generate).to include("## [v3]", "## [v2]", "## [v1]")
          expect(generate).not_to include("Manual notes", "Change 4")
          expect(generate("--history", "HISTORY.md", "--latest")).to include("Manual notes", "compare/v2...v3")
          expect(generate("--all", "--pending")).to include("Change 4", "## [v1]")
        end
      end
    end

    it "uses the original lower-exclusive and upper-inclusive times, down to fractions of a second" do
      issues << issue(2, 2)
      issues << issue(4, 2).merge("closed_at" => Time.utc(2026, 1, 2) + 0.1)
      output = generate("--tag", "v3")
      expect(output).to include("compare/v2...v3", "Change 3", "Change 4")
      expect(output).not_to include("## [v2]", "Change 1", "Change 2")
      expect(generate("--latest")).to eq(output)
      expect(generate("--latest", "20")).to eq(generate)
    end

    it "falls back to closed_at if GitHub supplies no closing event" do
      allow(fetcher).to receive(:fetch_events_async) { |items| items.each { |item| item["events"] = [] } }
      expect(generate("--latest")).to include("Change 3")
      expect(generate("--latest")).not_to include("Change 1")
    end

    it "rejects unknown names before fetching any commit history" do
      expect(fetcher).not_to receive(:fetch_date_of_tag)
      expect { generate("--tag", "unknown") }.to raise_error(ChangelogGeneratorError, /Unknown tag/)
      expect { generate("--next", "v3") }.to raise_error(ChangelogGeneratorError, /new tag/)
    end

    it "counts tags before hiding empty bodies, without backfilling older releases" do
      expect(generate).to include("## [v2]")
      output = generate("--latest", "2", "--skip-empty", "--next", "v4")
      expect(output).to include("## [v4]", "compare/v2...v3", "## [v3]")
      expect(output).not_to include("## [v2]", "## [v1]")
      expect { generate("--tag", "v2", "--skip-empty") }.to raise_error(ChangelogGeneratorError, /No entries/)
    end

    it "keeps summaries when ordinary issues are hidden" do
      issues.last.merge!("labels" => [{ "name" => "summary" }], "body" => "Release summary")
      output = generate("--items", "prs", "--after", "v1", "--skip-empty")
      expect(output).to include("## [v3]", "Release summary")
      expect(output).not_to include("## [v2]", "## [v1]")
    end

    it "applies section edits and supports complete replacement" do
      issues.last["labels"] = [{ "name" => "bug" }]
      expect(generate("--sections", '{"bugs":{"prefix":"Repairs"}}')).to include("Repairs", "Change 3")
      expect(generate("--sections", '{"defaults":false,"issues":{"prefix":"Other"}}')).to include("Other")
      expect(generate("--sections", '{"defaults":false}')).not_to include("Fixed bugs")
    end

    it "keeps the Type labels in their original sections" do
      { "Enhancement" => "Implemented enhancements", "Bug" => "Fixed bugs", "Deprecated" => "Deprecated",
        "Removed" => "Removed", "Security" => "Security fixes" }.each do |label, heading|
        issues.last["labels"] = [{ "name" => "Type: #{label}" }]
        expect(generate("--latest")).to include("**#{heading}:**\n\n- Change 3")
      end
    end

    it "escapes tag and label links for the configured GitHub host" do
      allow(fetcher).to receive(:fetch_all_tags).and_return(
        [{ "name" => "rel/α#(3", "commit" => { "sha" => "v3" } }, { "name" => "v+1", "commit" => { "sha" => "v1" } }]
      )
      issues.last["labels"] = [{ "name" => "ui [fix]/#1" }]
      output = generate("--latest", "--github-site", "https://git.example.com/", "--issue-line-labels", "ALL")
      expect(output).to include("https://git.example.com/org/repo/tree/rel/%CE%B1%23%283",
                                "compare/v%2B1...rel/%CE%B1%23%283",
                                "[ui \\[fix\\]/#1](https://git.example.com/org/repo/labels/ui%20%5Bfix%5D%2F%231)")
      expect(generate("--latest", "--release-url", "https://example.com/%s")).to include("https://example.com/rel/%CE%B1%23%283")
    end

    it "keeps the newest tag as the pending boundary even when hidden or out of range" do
      issues << issue(4, 4)
      output = generate("--before", "v3", "--pending", "--ignore-tags", "^v2$")
      expect(output).to include("## [Unreleased]", "compare/v3...HEAD", "Change 4", "## [v1]")
      expect(output).not_to include("## [v3]", "## [v2]", "Change 3")
      expect(generate("--pending")).not_to include("## [v1]", "Change 3")
      expect(generate("--next", "v4")).to include("## [v4]", "compare/v3...HEAD", "Change 4")
      expect(generate("--next", "v4", "--branch", "stable")).to include("compare/v3...stable")
    end

    it "shows an empty named draft and omits empty pending entries" do
      expect(generate("--all", "--pending")).to eq(generate)
      expect(generate("--next", "v4")).to include("## [v4]")
      expect { generate("--pending") }.to raise_error(ChangelogGeneratorError, /No entries/)
    end

    it "supports a first release without any tags" do
      allow(fetcher).to receive(:fetch_all_tags).and_return([])
      expect(generate("--pending")).to include("Change 1", "Change 3")
      expect(generate("--next", "v1")).to include("compare/root...HEAD")
      expect { generate }.to raise_error(ChangelogGeneratorError, /No Git tags/)
    end

    it "fails before fetching issues on bad remote selections" do
      expect(fetcher).not_to receive(:fetch_closed_issues_and_pr)
      [%w[--tag typo], %w[--after v3], %w[--through typo], %w[--from v3 --through v2],
       %w[--before v1 --pending], %w[--match-tags missing], %w[--next v1]].each do |args|
        expect { generate(*args) }.to raise_error(ChangelogGeneratorError)
      end
    end

    it "assigns closed milestones across hidden tags and never duplicates open ones" do
      issues.last["milestone"] = { "title" => "v1", "state" => "closed" }
      expect(generate("--latest")).not_to include("Change 3")
      expect(generate("--latest", "--milestones", "ignore")).to include("Change 3")
      issues.last["milestone"]["state"] = "open"
      expect(generate.scan("Change 3").size).to eq(1)
      expect(generate("--milestones", "closed")).not_to include("Change 3")
    end

    it "uses the oldest name on tied timestamps and never moves a hidden issue forward" do
      allow(fetcher).to receive(:fetch_date_of_tag) { |tag| Time.utc(2026, 1, tag["name"] == "v3" ? 3 : 1) }
      issues << issue(2, 2)

      expect(generate("--tag", "v1")).to include("Change 1")
      expect(generate("--tag", "v2")).not_to include("Change 1", "Change 2", "Change 3")
      expect(generate("--ignore-tags", "^v1$")).not_to include("Change 1")
      expect(generate("--tag", "v3").scan(/Change [123]/)).to eq(["Change 3", "Change 2"])
    end

    it "requests events for unmatched milestones and keeps the displayed close date for matched ones" do
      issues.first["milestone"] = { "state" => "closed", "title" => "v3" }
      issues.last["milestone"] = { "state" => "closed", "title" => "other" }
      output = generate("--latest", "--issue-line-date")

      expect(fetcher).to have_received(:fetch_events_async).with([issues.last]).once
      expect(output.scan(/2026-01-0. Change ./)).to eq(["2026-01-03 Change 3", "2026-01-01 Change 1"])
      generate("--latest", "--milestones", "ignore")
      expect(fetcher).to have_received(:fetch_events_async).with(issues).once
    end

    it "keeps diagnostics out of stdout" do
      expect { generate("--verbose") }.to output("").to_stdout.and output(/Fetching tag/).to_stderr
    end

    it "shifts only displayed dates and preserves the UTC boundary" do
      output = generate("--issue-line-date", "--date-offset=-08:00", "--date-format", "%F %R %z", "--latest")
      expect(output).to include("tree/v3) (2026-01-02 16:00 -0800)", "- 2026-01-02 16:00 -0800 Change 3")
      expect(output).not_to include("## [v2]", "Change 1")
      expect(generate("--date-offset", "+05:30", "--date-format", "%R")).to include("tree/v3) (05:30)")
      expect(generate).to include("tree/v3) (2026-01-03)", "- Change 3")
    end

    it "rejects invalid offsets before requesting data" do
      expect(fetcher).not_to receive(:fetch_all_tags)
      %w[24:00 +24:00 -02:60 UTC].each do |value|
        expect { generate("--date-offset", value) }.to raise_error(ParserError, /signed UTC offset/)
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
      end

      it "preserves issue and merged PR summaries in every mode while respecting filters" do
        issues.last.merge!("labels" => [{ "name" => "summary" }], "body" => "Issue summary")
        pulls.first.merge!("labels" => [{ "name" => "bug" }, { "name" => "summary" }], "body" => "PR summary")
        %w[all issues prs summaries].each do |mode|
          output = generate("--items", mode)
          expect(output.scan(/(?:Issue|PR) summary/)).to eq(["Issue summary", "PR summary"])
          expect(output.include?("Change 1")).to eq(%w[all issues].include?(mode))
          expect(output.include?("Change 9")).to eq(%w[all prs].include?(mode))
        end
        expect(generate("--items", "summaries", "--exclude-labels", "bug")).not_to include("PR summary")
      end

      it "uses the winning summary rule independently of body formatting" do
        pulls.first.merge!("labels" => [{ "name" => "topic" }], "body" => "Original text")
        args = %w[--items summaries --sections]
        output = generate(*args, '{"defaults":false,"summary":{"labels":["topic"],"body_only":false}}')
        expect(output).to include("- Change 8")
        expect(output).not_to include("Original text", "Change 7")
        expect(generate(*args, '{"defaults":false,"docs":{"labels":["topic"]},"summary":{"labels":["topic"]}}')).not_to include("Change 8")
      end

      it "keeps shipped PRs out of the selected release when their original tag is hidden" do
        graph["7"][:parents] = [{ sha: "v1" }]
        graph["v2"][:parents] = [{ sha: "7" }]
        graph["8"][:parents] = [{ sha: "v2" }]
        output = generate("--match-tags", "^v3$", "--latest")
        expect(output).to include("Change 8", "Change 9", "compare/v2...v3")
        expect(output).not_to include("Change 7")
      end

      it "uses merge dates and descending PR numbers only when requested" do
        expect(generate.scan(/Change [789]/)).to eq(["Change 8", "Change 7", "Change 9"])
        output = generate("--sort-prs-by-merge-date", "--issue-line-date", "--no-issue-links")
        expect(output.scan(/Change [789]/)).to eq(["Change 7", "Change 9", "Change 8"])
        expect(output).to include("2026-01-02 Change 7 \\#7 ([OctoCat](https://example.com/user))", "compare/v2...v3")
        expect(output).not_to include("https://example.com/7")
      end

      it "omits open milestones before merging PR details only in closed mode" do
        pulls.first["milestone"] = { "state" => "open", "title" => "v3" }
        expect(generate("--milestones", "closed")).not_to include("Change 8")
        expect(fetcher).to have_received(:fetch_closed_pull_requests).with([7, 9], unmerged: Set.new)
        expect(generate("--milestones", "match")).to include("Change 8")
        expect(fetcher).to have_received(:fetch_closed_pull_requests).with([8, 7, 9], unmerged: Set.new)
      end

      it "filters PR logins before lookups and retains issues and deleted accounts" do
        issues.last["user"] = { "login" => "OctoCat" }
        output = generate("--exclude-pr-authors", "bot,octocat")
        expect(fetcher).to have_received(:fetch_closed_pull_requests).with([8, 9], unmerged: Set.new)
        expect(output).to include("Change 3", "Change 8", "Change 9")
        expect(output).not_to include("Change 7")
      end
    end
  end
end
