# frozen_string_literal: true

require "shellwords"

module GitHubChangelogGenerator
  RSpec.describe "CLI documentation" do
    let(:base) { File.expand_path("../../man/git-generate-changelog", __dir__) }
    let(:manual) { File.read("#{base}.md") }
    let(:html) { File.read("#{base}.1.html") }
    let(:roff) { File.read("#{base}.1").gsub("\\-", "-") }

    it "ships each canonical option with its complete syntax in every manual format" do
      options = Settings::DEFINITIONS.values
      section = manual.split("## OPTIONS\n").last.split("## CONFIGURATION\n").first
      expect(section.scan(/^\* `(.+)`:$/).flatten).to eq(options.map(&:syntax))
      options.each do |option|
        expect(section).to include("* `#{option.syntax}`:\n  #{option.description}")
        expect(html).to include("<code>#{option.syntax}</code>")
        expect(roff).to include("\\fB#{option.syntax}\\fR")
      end
      expect(html).to eq(File.read("#{base}.html"))
    end

    it "parses selection examples from the README, migration guide and manual" do
      readme = File.read(File.expand_path("../../README.md", __dir__))
      examples = readme.scan(/\| `git generate-changelog([^`]*)` \|/).flatten
      examples += manual.scan(/^    git generate-changelog(.*)$/).flatten
      migration = File.read(File.expand_path("../../MIGRATING.md", __dir__))
      commands = migration.split("## Commands\n").last.split("## Repository").first
      commands.lines.grep(/^\| /).each { |line| examples.concat(line.split("|")[2].scan(/`(-[^`]+)`/).flatten) }
      examples += migration.scan(/^git generate-changelog(.*)$/).flatten
      expect(examples).to include("--after v1 --pending --history HISTORY.md -o CHANGELOG.md")
      expect(examples.size).to be >= 30
      Dir.mktmpdir do |dir|
        Dir.chdir(dir) do
          File.write("HISTORY.md", "Older releases")
          examples.each do |args|
            expect { Parser.parse_options(%w[--repo owner/project --no-config] + Shellwords.split(args)) }.not_to raise_error
          end
        end
      end
    end
  end
end
