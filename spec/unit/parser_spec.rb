# frozen_string_literal: true

module GitHubChangelogGenerator
  RSpec.describe Parser do
    def parse(*args)
      described_class.parse_options(%w[--no-config --repo owner/repo] + args)
    end

    it "uses a GitHub remote when no repository was specified" do
      allow(GitRemote).to receive(:user_and_project).with(github_site: "https://ghe.example.com")
                                                    .and_return(user: "remote", project: "project")
      options = described_class.parse_options(%w[--no-config --github-site https://ghe.example.com])
      expect(options.to_hash).to include(user: "remote", project: "project", output: "-")
    end

    it "requires an explicit repository without a GitHub remote" do
      allow(GitRemote).to receive(:user_and_project).and_return(nil)
      expect { described_class.parse_options(%w[--no-config]) }.to raise_error(ParserError, /--repo/)
    end

    it "reads the selected file and applies stronger values" do
      config = File.expand_path("../files/config_example", __dir__)
      options = described_class.parse_options(["--config", config, "--repo", "other/project"])
      expect(options.to_hash).to include(user: "other", project: "project", after: "1.0.0", next: "5.0.0")
    end

    it "fails on missing explicit files" do
      expect { described_class.parse_options(%w[--config does_not_exist]) }.to raise_error(ParserError, /--config/)
      expect { parse("--history", "does_not_exist") }.to raise_error(ParserError, /--history/)
    end

    {
      %w[--tag v1] => %w[--latest --all],
      %w[--from v1] => ["--after v1", "--all", "--latest", "--tag v3"],
      %w[--through v3] => ["--before v4", "--latest 3", "--tag v2", "--all"],
      %w[--pending] => ["--next v4", "--match-tags v", "--skip-empty"],
      %w[--next v4] => ["--ignore-tags rc"],
      %w[--skip-empty] => ["--no-skip-empty", "--skip-empty"],
      %w[--preamble text] => ["--front-matter-json {}"],
      %w[--tag v2] => ["--tag v1"],
      %w[--config project] => ["--no-config"]
    }.each do |left, cases|
      cases.each do |right|
        it "rejects #{left.join(' ')} with #{right} in either order before fetching" do
          expect(OctoFetcher).not_to receive(:new)
          [left, right.split].permutation do |args|
            expect { described_class.parse_options(args.flatten) }.to raise_error(ParserError, /--/)
          end
        end
      end
    end

    it "gives equivalent settings for every ordering of compatible options" do
      [%w[--pending], %w[--after v1], %w[--through v4], %w[--ignore-tags beta]].permutation do |args|
        expect(parse(*args.flatten).to_hash).to include(pending: true, after: "v1", through: "v4", ignore_tags: /beta/)
      end
    end

    it "rejects malformed settings without echoing values" do
      [%w[--latest 0], %w[--latest -1], %w[--latest 1.5], %w[--max-issues text], %w[--date-offset +24:00],
       ["--match-tags", "[SECRET"], ["--tag", ""], %w[--tag v1..v3], %w[--ignore-tags=],
       %w[--github-api https://SECRET@example.org], %w[--release-url URL], %w[--authors invalid],
       %w[--items all,prs], %w[--front-matter-json [1]], %w[--sections false], %w[--sections {SECRET}],
       ["--sections", '{"fix":{"labels":"SECRET"}}'], ["--sections", '{"defaults":"false"}'],
       %w[--exclude-labels a,,b], ["-o", ""]].each do |args|
        expect { parse(*args) }.to raise_error(ParserError) { |e| expect(e.message).not_to include("SECRET") }
      end
    end

    it "keeps display settings independent of release selection" do
      options = parse("--tag", "0", "--items", "prs", "--authors", "logins-below", "--unlabeled", "issues", "--exclude-labels", "")
      expect(options.to_hash).to include(tag: "0", exclude_labels: [], issues: false, pulls: true, add_pr_wo_labels: false,
                                         add_issues_wo_labels: true, author: true, usernames_as_github_logins: true, contributors_on_own_line: true)
    end
  end
end
