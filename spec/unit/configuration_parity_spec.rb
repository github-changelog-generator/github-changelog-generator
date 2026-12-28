# frozen_string_literal: true

require "github_changelog_generator/cli"

module GitHubChangelogGenerator
  RSpec.describe "Configuration parity" do
    around do |example|
      Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
    end

    it "parses CLI and file settings through the same schema" do
      file = <<~FILE
        repo=org/repo
        latest=2
        skip-empty=true
        match-tags=^v
        front-matter-json={"layout":"post","published":false}
        sections={"bugs":{"prefix":"Bugs"}}
        exclude-labels=won't fix,duplicate
        issue-links=false
        date-offset=-08:00
      FILE
      File.write(ParserFile::DEFAULT, file)
      cli = Parser.parse_options(["--repo", "org/repo", "--no-config", "--latest", "2", "--skip-empty", "--match-tags", "^v",
                                  "--front-matter-json", '{"layout":"post","published":false}', "--sections", '{"bugs":{"prefix":"Bugs"}}',
                                  "--exclude-labels", "won't fix,duplicate", "--no-issue-links", "--date-offset=-08:00"])
      expect(Parser.parse_options([]).to_hash).to eq(cli.to_hash.except(:no_config))
      expect(cli[:frontmatter]).to include("layout: post", "published: false")
      expect(Parser.parse_options(["--no-config", "--repo", "org/repo", "--preamble", "{}"])[:frontmatter]).to eq("{}")
    end

    it "replaces the entire selection and retains independent file settings" do
      File.write(ParserFile::DEFAULT, "repo=org/repo\nfrom=v1\nthrough=v3\npending=true\nignore-tags=beta\nskip-empty=true\n")
      expect do
        values = Parser.parse_options(%w[--latest --no-skip-empty]).to_hash
        expect(values).to include(latest: 1, ignore_tags: /beta/, skip_empty: false)
        expect(values.keys & Settings::SELECTION).to eq([:latest])
      end.to output(/replaces the project release selection/).to_stderr
    end

    it "validates conflicts across sources without overriding settings by accident" do
      File.write(ParserFile::DEFAULT, "repo=org/repo\npreamble=notes\n")
      expect { Parser.parse_options(%w[--front-matter-json {}]) }.to raise_error(ParserError, /--preamble/)
    end

    it "requires a reviewed file for endpoints, certificates, history and commit storage" do
      File.write("history.md", "Notes")
      { "github-api" => "https://git.example.com/api/v3/", "github_site" => "https://git.example.com",
        "ssl-ca-file" => "ca.pem", "commit-cache" => "commits", "history" => "history.md" }.each do |name, value|
        File.write(ParserFile::DEFAULT, "repo=org/repo\n#{name}=#{value}\n")
        expect { Parser.parse_options([]) }.to raise_error(ParserError, /line 2.*--config/)
        options = Parser.parse_options(["--config", ParserFile::DEFAULT])
        expect(options[name.tr("-", "_").to_sym]).to eq(value)
      end
      expect(File).not_to exist("commits")
    end

    it "never accepts output or a nested config directive from an explicit file" do
      %w[output config no-config].each do |name|
        File.write("settings", "#{name}=value")
        expect { Parser.parse_options(%w[--config settings]) }.to raise_error(ParserError, /command line or in Rake/)
      end
    end

    it "requires HTTPS endpoints without credentials, query strings or fragments" do
      %w[--github-site --github-api].each do |name|
        %w[http://host.test https://user@host.test https://host.test/?key=value https://host.test/#fragment].each do |url|
          expect { Parser.parse_options([name, url]) }.to raise_error(ParserError, /HTTPS/)
        end
      end
    end

    it "does not load a project file for help, version or --no-config" do
      File.write(ParserFile::DEFAULT, "token=SECRET")
      expect do
        CLI.run(%w[--help])
        CLI.run(%w[--version])
      end.to output(/Usage:.*Version:/m).to_stdout
      expect(Parser.parse_options(%w[--no-config --repo owner/project])[:user]).to eq("owner")
    end
  end
end
