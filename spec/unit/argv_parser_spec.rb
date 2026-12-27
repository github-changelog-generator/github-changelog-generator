# frozen_string_literal: true

require "shellwords"
require "stringio"

module GitHubChangelogGenerator
  RSpec.describe ArgvParser do
    def help(flag)
      previous = $stdout
      $stdout = StringIO.new
      expect { described_class.new.parse!([flag]) }.to raise_error(SystemExit) { |error| expect(error.status).to eq(0) }
      $stdout.string
    ensure
      $stdout = previous
    end

    it "fits the common options on one screen and points to the full list" do
      short = help("--help")
      expect(help("-h")).to eq(short)
      expect(short.lines.size).to be <= 24
      expect(short.lines.map { |line| line.chomp.size }.max).to be <= 80
      expect(short).to include("--help-all", "CHANGELOG_GITHUB_TOKEN", "CHANGELOG.md", "--since-tag", "--latest", "--output")
      expect(short).not_to include("--ssl-ca-file", "--configure-sections")
    end

    it "shows examples that parse and write to separate preview files" do
      commands = help("-h").lines.grep(/^ +github_changelog_generator /)
      expect(commands.size).to be >= 2
      commands.each do |command|
        options = {}
        described_class.new(options).parse!(Shellwords.split(command).drop(1))
        expect(options.fetch(:output)).not_to eq("CHANGELOG.md")
      end
    end

    it "shows the registered options once in topic groups" do
      full = help("--help-all")
      expect(full).to eq(described_class.new.parser.to_s)
      headings = ["Repository and files", "Releases and tags", "Issues and pull requests", "Sections and labels",
                  "Markdown formatting", "Fetching and caching", "GitHub Enterprise and tools"]
      expect(full.lines.map(&:chomp) & headings).to eq(headings)
      expect(full).to include("--date-offset OFFSET", "--bugs-label", "--bug-labels", "--[no-]incremental", "--ssl-ca-file", "SSL_CA_FILE")
      switches = full.scan(/^ +(?:-\w, )?--(?:\[no-\])?([a-z-]+)/).flatten
      expect(switches.size).to be >= 76
      expect(switches.uniq).to eq(switches)
    end

    it "keeps parse errors brief and exits unsuccessfully" do
      expect do
        expect { described_class.new.parse!(%w[--max-issues invalid]) }
          .to raise_error(SystemExit) { |error| expect(error.status).not_to eq(0) }
      end.to output(/\Ainvalid argument: --max-issues invalid\n[^\n]*--help[^\n]*\n\z/).to_stderr
    end
  end
end
