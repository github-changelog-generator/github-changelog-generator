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
      options = Parser.parse_options(%w[--user org --project repo --no-verbose --config-file missing] + ["--base", ""] + flags)
      described_class.new(options).compound_changelog
    end

    before do
      allow(OctoFetcher).to receive(:new).and_return(fetcher)
      allow(fetcher).to receive(:fetch_all_tags) { %w[v2 v1].map { |name| { "name" => name } } }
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
      allow(fetcher).to receive(:fetch_tag_shas) do |tags|
        tags.each { |tag| tag["shas_in_tag"] = tag["name"] == "v1" ? %w[5] : %w[5 6 7] }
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
      expected = generate("--since-tag", "v1", "--no-unreleased")
      actual = generate("--exclude-tags-regex", "^(?!v2$)", "--no-unreleased")

      expect(actual).to eq(expected)
      expect(actual).to include("compare/v1...v2", "Item 3", "Item 6")
      expect(actual).not_to include("Item 1", "Item 5", "## [v1]")
    end

    it "keeps the root comparison for the first release and later releases out of Unreleased" do
      actual = generate("--exclude-tags-regex", "^(?!v1$)")

      expect(actual).to include("compare/root...v1", "Item 5")
      expect(actual).not_to include("## [v2]", "Item 6", "## [Unreleased]")
    end

    it "uses the oldest matching tag and fetches events for unknown or absent merge SHAs" do
      allow(fetcher).to receive(:fetch_closed_pull_requests).and_return(
        [{ "number" => 5, "merged_at" => old, "merge_commit_sha" => "5" },
         { "number" => 6, "merged_at" => old, "merge_commit_sha" => "unknown" },
         { "number" => 7, "merged_at" => old }]
      )
      output = generate("--since-tag", "v1")
      expect(fetcher).to have_received(:fetch_tag_shas).once
      expect(requested.last).to eq([1, 2, 3, 4, 6, 7])
      expect(output).not_to include("Item 5")
      expect(output).to include("Item 6", "Item 7")
    end

    it "keeps later merges, missing metadata, milestones and timestamps at the boundary" do
      full = generate("--since-tag", "v1")
      fast = generate("--since-tag", "v1", "--incremental")
      expect(requested).to eq([[1, 2, 3, 4, 7], [2, 3, 4, 7]])
      expect(fast).to include("Item 4", "Item 6", "Item 7")
      expect(fast).to eq(full)
    end

    it "uses the base file's tag and preserves its manual notes" do
      Tempfile.create do |file|
        file.write("## [v1]\n\nManual notes\n")
        file.flush
        full = generate("--base", file.path)
        expect(generate("--base", file.path, "--incremental")).to eq(full)
        expect(full).to include("Manual notes")
        expect(requested.last).to eq([2, 3, 4, 7])
      end
    end

    it "infers a tag and appends UTF-8 notes even under an ASCII locale" do
      original = Encoding.default_external
      Tempfile.create do |file|
        file.binmode
        file.write("## [v1]\n\nMünchen 東京\n")
        file.flush
        Encoding.default_external = Encoding::US_ASCII
        output = generate("--base", file.path)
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
          output = generate("--base", file.path)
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
      expect(generate("--header-label", header)).to start_with("#{header}\n\n## [v2]")
    end

    it "accepts UTF-8 header bytes passed by an ASCII-locale shell without a base" do
      header = "# Änderungen"
      argument = header.b.freeze
      expect(generate("--header-label", argument)).to start_with("#{header}\n\n## [v2]")
      expect(argument.encoding).to eq(Encoding::BINARY)
    end

    context "when reusing a generated base file" do
      def with_base(text, *flags)
        Tempfile.create do |file|
          file.binmode
          file.write(text)
          file.flush
          generate("--no-unreleased", "--base", file.path, *flags)
        end
      end

      let(:notes) { "## [v2]\n\n## Changelog details\n\nSee # Changelog.  \nNext line.\n" }
      let(:wrapped) { "# Changelog\n\n#{notes}\n\n#{Generator::CREDIT_LINE}" }

      it "removes a UTF-8 BOM and blank lines before the old heading only" do
        ["\uFEFF", "\n", "\uFEFF\r\n \t\n"].each do |prefix|
          expect(with_base(prefix + wrapped)).to eq(wrapped)
        end
        expect(with_base("\uFEFF#{notes}")).to eq(wrapped)
      end

      it "keeps a single credit after repeated generation with trailing blank lines" do
        output = with_base("#{wrapped}\n \t\r\n\r\n")
        expect(output).to eq(wrapped)
        expect(with_base(output)).to eq(wrapped)
      end

      it "recognizes a binary UTF-8 header when regenerating a base" do
        header = "# Änderungen"
        base = wrapped.sub("# Changelog", header)
        expect(with_base(base, "--header-label", header.b)).to eq(base)
      end

      context "with a Windows-1252 locale" do
        let(:legacy) { Encoding.find("Windows-1252") }
        let(:header) { "# Änderungen" }
        let(:history) { "#{header}\n\n## [v2]\n\nCafé costs €2.\n" }

        around do |example|
          original = Encoding.default_external
          Encoding.default_external = legacy
          example.run
        ensure
          Encoding.default_external = original
        end

        it "matches and reinserts a legacy CLI header with both legacy and UTF-8 history" do
          flags = ["--header-label", header.encode(legacy)]
          output = with_base(history.encode(legacy), *flags)
          expect(output.encoding).to eq(Encoding::UTF_8)
          expect(output).to eq("#{history}\n\n#{Generator::CREDIT_LINE}")
          expect(with_base(output, *flags)).to eq(output)
        end

        it "inserts a legacy header above newly generated entries without changing manual notes" do
          output = with_base("## [v1]\n\nCafé.\n".encode(legacy), "--header-label", header.encode(legacy))
          expect(output).to start_with("#{header}\n\n## [v2]")
          expect(output).to include("## [v1]\n\nCafé.\n")
        end

        it "uses the same encoding for configured front matter, header and base" do
          Tempfile.create do |config|
            config.binmode
            config.write("front-matter=Résumé\nheader-label=#{header}\n".encode(legacy))
            config.flush
            text = "Résumé#{history}"
            output = with_base(text.encode(legacy), "--config-file", config.path)
            expect(output).to eq("#{text}\n\n#{Generator::CREDIT_LINE}")
            expect(with_base("\uFEFF\n#{output}", "--config-file", config.path)).to eq(output)
          end
        end
      end
    end

    it "keeps older issues without a lower bound" do
      generate("--incremental")
      expect(requested.last).to eq([1, 2, 3, 4, 7])
    end

    it "allows opting back into full issue history" do
      generate("--since-tag", "v1", "--incremental", "--no-incremental")
      expect(requested.last).to eq([1, 2, 3, 4, 7])
    end
  end
end
