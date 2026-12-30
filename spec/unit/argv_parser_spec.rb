# frozen_string_literal: true

require "shellwords"
require "stringio"
require "github_changelog_generator/cli"

module GitHubChangelogGenerator
  RSpec.describe ArgvParser do
    def help(*args)
      previous = $stdout
      $stdout = StringIO.new
      CLI.run(args)
      $stdout.string
    ensure
      $stdout = previous
    end

    it "fits on one screen and links to the full reference" do
      short = help("--help")
      expect(help("-h")).to eq(short)
      expect(short.lines.size).to be <= 24
      expect(short.lines.map { |line| line.chomp.size }.max).to be <= 80
      expect(short).to include("--help [TOPIC]", "CHANGELOG_GITHUB_TOKEN", "--latest", "--output")
      expect(short).not_to include("--ssl-ca-file", "--sections")
    end

    it "runs every quick help example through the complete resolver" do
      examples = help("-h").lines.grep(/^ +github_changelog_generator /)
      expect(examples.size).to be >= 8
      examples.each do |line|
        args = Shellwords.split(line.split("#").first).drop(1)
        expect { Parser.parse_options(%w[--no-config --repo org/repo] + args) }.not_to raise_error
      end
    end

    it "calls the executable directly for README help topics so Git cannot intercept --help" do
      readme = File.expand_path("../../README.md", __dir__)
      commands = File.readlines(readme).grep(/^(?:git generate-changelog|git-generate-changelog|github_changelog_generator) --help /)
      expect(commands).not_to be_empty
      commands.each do |command|
        executable, *args = Shellwords.split(command)
        expect(%w[github_changelog_generator git-generate-changelog]).to include(executable)
        expect(help(*args)).to start_with("Usage:")
      end
    end

    it "shows every switch once in the right topic and the full list" do
      full = help("--help", "all")
      expect(full.lines.map { |line| line.chomp.size }.max).to be <= 80
      Settings::TOPICS.each do |topic, definitions|
        topic_help = help("--help", topic)
        definitions.each do |definition|
          expect(topic_help).to include(definition.syntax)
          expect(full.lines.count { |line| line.start_with?("  #{definition.syntax} ") }).to eq(1)
        end
      end
    end

    it "rejects an unknown help topic without printing partial help" do
      expect do
        expect { CLI.run(%w[--help release]) }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      end.to output("").to_stdout.and output(/Unknown help topic.*--help releases/).to_stderr
    end

    it "recognizes only exact commands and settings" do
      [%w[--hel], %w[--help bogus], %w[--help all extra], %w[--version extra], %w[--lat], %w[--tag],
       %w[--output --latest], %w[--latest=], %w[--all=false], %w[--pending extra], %w[--foo], %w[--tag --latest]].each do |args|
        expect { described_class.new.parse!(args) }.to raise_error(ParserError)
      end
    end

    it "does not mutate argv" do
      args = %w[-r org/repo --latest=3 --date-offset -08:00 -o -].freeze
      expect(described_class.new.parse!(args)).to eq(repo: "org/repo", latest: 3, date_offset: "-08:00", output: "-")
    end

    %w[l la last-tags due-tag since-tag exclude-tags-regex future-release unreleased-only no-base no-issues
       configure-sections release-branch token require user project bugs-label summary-labels help-all
       http-cache no-http-cache cache-file cache-log].each do |name|
      it "offers a migration hint for --#{name}" do
        expect { described_class.new.parse!(["--#{name}=SECRET"]) }.to raise_error(ParserError, /removed.*Use/) do |e|
          expect(e.message).not_to include("SECRET")
        end
      end
    end

    it "preserves the intent of negated legacy forms in hints" do
      { "--no-skip-empty-releases" => "--no-skip-empty", "--no-issues" => "--items prs",
        "--no-author" => "--authors none", "--no-pr-wo-labels" => "--unlabeled issues" }.each do |old, replacement|
        expect { described_class.new.parse!([old]) }.to raise_error(ParserError, /Use #{replacement}/)
      end
    end

    it "returns nonzero with a brief diagnostic before any GitHub requests" do
      expect(OctoFetcher).not_to receive(:new)
      expect do
        expect { CLI.run(%w[--token SECRET]) }.to raise_error(SystemExit) { |error| expect(error.status).not_to eq(0) }
      end.to output(/\AError: --token was removed.*CHANGELOG_GITHUB_TOKEN.*\n\z/).to_stderr
    end
  end
end
