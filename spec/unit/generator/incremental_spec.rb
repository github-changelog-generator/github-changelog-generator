# frozen_string_literal: true

require "tempfile"

module GitHubChangelogGenerator
  RSpec.describe Generator, "incremental generation" do
    let(:cutoff) { Time.utc(2026, 1, 1) }
    let(:old) { cutoff - 3600 }
    let(:requested) { [] }
    let(:fetcher) { instance_double(OctoFetcher) }

    def item(number, updated, milestone = nil)
      { "number" => number, "title" => "Item #{number}", "labels" => [], "updated_at" => updated,
        "closed_at" => updated || cutoff + 1, "milestone" => milestone }
    end

    def generate(*flags)
      options = Parser.parse_options(%w[--repo org/repo] + (flags.include?("--config") ? [] : ["--no-config"]) + flags)
      described_class.new(options).compound_changelog
    end

    before do
      allow(OctoFetcher).to receive(:new).and_return(fetcher)
      allow(fetcher).to receive(:fetch_all_tags) do
        [{ "name" => "v2", "commit" => { "sha" => "7" } }, { "name" => "v1", "commit" => { "sha" => "5" } }]
      end
      allow(fetcher).to receive(:fetch_date_of_tag) { |tag| tag["name"] == "v1" ? cutoff : cutoff + 3600 }
      allow(fetcher).to receive(:oldest_commit).and_return("sha" => "root")
      allow(fetcher).to receive(:fetch_closed_issues_and_pr) do
        issues = [item(1, old), item(2, cutoff), item(3, nil), item(4, old, "title" => "v2", "state" => "closed")]
        prs = [5, 6, 7].map { |n| item(n, old).merge("pull_request" => {}) }
        [issues, prs]
      end
      allow(fetcher).to receive(:fetch_closed_pull_requests).and_return(
        [5, 6, 7].map { |n| { "number" => n, "merged_at" => old, "merge_commit_sha" => n == 7 ? nil : n.to_s } }
      )
      allow(fetcher).to receive(:branch_commit?).and_return(true)
      allow(fetcher).to receive(:release_history) do |tags|
        graph = { "7" => { parents: [{ sha: "6" }] }, "6" => { parents: [{ sha: "5" }] },
                  "5" => { parents: [{ sha: "root" }] }, "root" => { parents: [] } }
        ReleaseHistory.new(tags, graph)
      end
      allow(fetcher).to receive(:fetch_events_async) do |items|
        requested << items.map { |i| i["number"] }
        items.each do |i|
          i["events"] = i["pull_request"] ? [{ "event" => "merged", "commit_id" => i["number"].to_s }] : [{ "event" => "closed" }]
        end
      end
      allow(fetcher).to receive(:fetch_commit).and_return("commit" => { "author" => { "date" => old } })
    end

    it "keeps the previous release boundary when an exclusion regex leaves a single tag" do
      expected = generate("--after", "v1")
      actual = generate("--ignore-tags", "^(?!v2$)")

      expect(actual).to eq(expected)
      expect(actual).to include("compare/v1...v2", "Item 3", "Item 6")
      expect(actual).not_to include("Item 1", "Item 5", "## [v1]")
    end

    it "keeps the root comparison for the first release and later releases out of Unreleased" do
      actual = generate("--ignore-tags", "^(?!v1$)")

      expect(actual).to include("compare/root...v1", "Item 5")
      expect(actual).not_to include("## [v2]", "Item 6", "## [Unreleased]")
    end

    it "uses the oldest matching tag and fetches events for unknown or absent merge SHAs" do
      allow(fetcher).to receive(:fetch_closed_pull_requests).and_return(
        [{ "number" => 5, "merged_at" => old, "merge_commit_sha" => "5" },
         { "number" => 6, "merged_at" => old, "merge_commit_sha" => "unknown" },
         { "number" => 7, "merged_at" => old }]
      )
      output = generate("--after", "v1")
      expect(fetcher).to have_received(:release_history).once
      expect(requested.last).to eq([1, 2, 3, 4, 6, 7])
      expect(output).not_to include("Item 5")
      expect(output).to include("Item 6", "Item 7")
    end

    it "keeps later merges, missing metadata, milestones and timestamps at the boundary" do
      full = generate("--after", "v1")
      fast = generate("--after", "v1", "--incremental")
      expect(requested).to eq([[1, 2, 3, 4, 7], [2, 3, 4, 7]])
      expect(fast).to include("Item 4", "Item 6", "Item 7")
      expect(fast).to eq(full)
    end

    it "uses an explicit tag and preserves its manual notes" do
      Tempfile.create do |file|
        file.write("## [v1]\n\nManual notes\n")
        file.flush
        full = generate("--after", "v1", "--history", file.path)
        expect(generate("--after", "v1", "--history", file.path, "--incremental")).to eq(full)
        expect(full).to include("Manual notes")
        expect(requested.last).to eq([2, 3, 4, 7])
      end
    end

    it "only removes a preamble without a newline when followed by a generated heading" do
      Tempfile.create do |file|
        args = ["--after", "v1", "--history", file.path, "--preamble", "Man"]
        File.write(file.path, "Manual notes\n")
        expect(generate(*args)).to include("Manual notes\n")
        File.write(file.path, "Man# Changelog\n\n## [v1]\n")
        expect(generate(*args).scan("Man")).to eq(["Man"])
        File.write(file.path, "Man## [v1](https://example.com)\n")
        expect(generate(*args, "--header", "").scan("Man")).to eq(["Man"])
      end
    end

    it "uses the supplied tag and appends UTF-8 notes even under an ASCII locale" do
      original = Encoding.default_external
      Tempfile.create do |file|
        file.binmode
        file.write("## [v1]\n\nMünchen 東京\n")
        file.flush
        Encoding.default_external = Encoding::US_ASCII
        output = generate("--after", "v1", "--history", file.path)
        expect(output).to include("compare/v1...v2", "## [v1]\n\nMünchen 東京")
        expect(output).not_to include("Item 1")
      end
    ensure
      Encoding.default_external = original
    end

    it "accepts legacy notes in Ruby's external encoding and still prefers valid UTF-8" do
      original = Encoding.default_external
      legacy = Encoding.find("Windows-1252")
      notes = "## [v1]\n\n## Changelog details\n\nCafé costs €2.\n"
      Encoding.default_external = legacy
      [legacy, Encoding::UTF_8].each do |encoding|
        Tempfile.create do |file|
          file.binmode
          file.write(notes.encode(encoding))
          file.flush
          output = generate("--after", "v1", "--history", file.path)
          expect(output.encoding).to eq(Encoding::UTF_8)
          expect(output).to include("compare/v1...v2", notes)
          expect(output).not_to include("Item 1")
        end
      end
    ensure
      Encoding.default_external = original
    end

    it "accepts a multiline Markdown header read by the shell" do
      header = "# Changes\n\n**Legend**\n\n- Fixes"
      expect(generate("--header", header)).to start_with("#{header}\n\n## [v2]")
    end

    it "accepts UTF-8 header bytes passed by an ASCII-locale shell without a base" do
      header = "# Änderungen"
      argument = header.b.freeze
      expect(generate("--header", argument)).to start_with("#{header}\n\n## [v2]")
      expect(argument.encoding).to eq(Encoding::BINARY)
    end

    context "when reusing a generated base file" do
      def with_base(text, *flags)
        Tempfile.create do |file|
          file.binmode
          file.write(text)
          file.flush
          generate("--after", "v1", "--history", file.path, *flags)
        end
      end

      let(:notes) { "## [v1]\n\n## Changelog details\n\nSee # Changelog.  \nNext line.\n" }
      let(:wrapped) { "# Changelog\n\n#{notes}\n\n#{Generator::CREDIT_LINE}" }

      it "removes a UTF-8 BOM and blank lines before the old heading only" do
        ["\uFEFF", "\n", "\uFEFF\r\n \t\n"].each do |prefix|
          expect(with_base(prefix + wrapped)).to eq(with_base(notes))
        end
        expect(with_base("\uFEFF#{notes}")).to eq(with_base(notes))
      end

      it "keeps a single credit after repeated generation with trailing blank lines" do
        output = with_base("#{wrapped}\n \t\r\n\r\n")
        expect(output).to eq(with_base(notes))
        expect(output.scan(Generator::CREDIT_LINE).length).to eq(1)
      end

      it "recognizes a binary UTF-8 header when regenerating a base" do
        header = "# Änderungen"
        base = wrapped.sub("# Changelog", header)
        expect(with_base(base, "--header", header.b)).to eq(with_base(notes, "--header", header.b))
      end

      context "with a Windows-1252 locale" do
        let(:legacy) { Encoding.find("Windows-1252") }
        let(:header) { "# Änderungen" }
        let(:history) { "#{header}\n\n## [v1]\n\nCafé costs €2.\n" }

        around do |example|
          original = Encoding.default_external
          Encoding.default_external = legacy
          example.run
        ensure
          Encoding.default_external = original
        end

        it "matches and reinserts a legacy CLI header with both legacy and UTF-8 history" do
          flags = ["--header", header.encode(legacy)]
          output = with_base(history.encode(legacy), *flags)
          expect(output.encoding).to eq(Encoding::UTF_8)
          expect(output).to include("## [v1]\n\nCafé costs €2.")
          expect(output.scan(header).length).to eq(1)
        end

        it "inserts a legacy header above newly generated entries without changing manual notes" do
          output = with_base("## [v1]\n\nCafé.\n".encode(legacy), "--header", header.encode(legacy))
          expect(output).to start_with("#{header}\n\n## [v2]")
          expect(output).to include("## [v1]\n\nCafé.\n")
        end

        it "uses the same encoding for configured front matter, header and base" do
          Tempfile.create do |config|
            config.binmode
            config.write("preamble=Résumé\nheader=#{header}\n".encode(legacy))
            config.flush
            text = "Résumé#{history}"
            output = with_base(text.encode(legacy), "--config", config.path)
            expect(output).to start_with("Résumé#{header}\n\n## [v2]")
            expect(with_base("\uFEFF\n#{text}", "--config", config.path)).to eq(output)
          end
        end
      end
    end

    it "requires a precise cutoff for the optimization" do
      expect { generate("--incremental") }.to raise_error(ParserError, /--after/)
    end

    it "allows opting back into full event history" do
      generate("--after", "v1", "--no-incremental")
      expect(requested.last).to eq([1, 2, 3, 4, 7])
    end
  end
end
