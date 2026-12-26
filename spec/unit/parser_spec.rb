# frozen_string_literal: true

describe GitHubChangelogGenerator::Parser do
  let(:argv) { [] }

  before do
    # Calling abort will abort the test run, allow calls to abort to not accidentaly get positive falses
    allow(Kernel).to receive(:abort)
    allow(GitHubChangelogGenerator::GitRemote).to receive(:user_and_project).and_return(nil)
  end

  describe ".parse_options" do
    it "accepts both forms of the issue description switch" do
      base_args = %w[--user owner --project repo --config-file does_not_exist --no-verbose]

      expect(described_class.parse_options(base_args + ["--issue-line-body"])[:issue_line_body]).to be true
      expect(described_class.parse_options(base_args + ["--no-issue-line-body"])[:issue_line_body]).to be false
    end

    context "when required arguments are given" do
      let(:argv) { ["--user", "the user", "--project", "the_project"] }

      it "executes and prints the configuration" do
        expect { described_class.parse_options(argv) }.to output(/config_file=>".github_changelog_generator"/).to_stdout
      end
    end

    context "when --config-file is overridden to something that is not there" do
      let(:argv) { ["--config-file", "does_not_exist"] }

      it "aborts the execution" do
        expect(Kernel).to receive(:abort)
        expect { described_class.parse_options(argv) }.to output(/Configure which user and project to work on./).to_stderr
      end
    end

    context "when an option with incorrect type is given" do
      let(:argv) { ["--max-issues", "X"] }

      it "aborts the execution with error message from parser" do
        expect(Kernel).to receive(:abort)
        expect { described_class.parse_options(argv) }.to output(/invalid argument: --max-issues X/).to_stderr
      end
    end

    context "when path to configuration file is given" do
      let(:argv) { ["--config-file", File.join(__dir__, "..", "files", "config_example")] }

      it "uses the values from the configuration file" do
        expect { described_class.parse_options(argv) }.to output(/spec_project/).to_stdout
      end
    end

    context "when configuration file and parameters are given" do
      let(:argv) { ["--project", "stronger_project", "--config-file", File.join(__dir__, "..", "files", "config_example")] }

      it "uses the values from the arguments" do
        expect { described_class.parse_options(argv) }.to output(/stronger_project/).to_stdout
      end
    end

    context "when user and project can be inferred from the git remote" do
      let(:argv) { ["--config-file", "does_not_exist"] }

      before do
        allow(GitHubChangelogGenerator::GitRemote).to receive(:user_and_project).and_return(
          user: "remote-user",
          project: "remote-project"
        )
      end

      it "uses the values from the current repository" do
        expect { described_class.parse_options(argv) }.to output(/remote-project/).to_stdout
      end
    end

    context "when GitHub Enterprise is configured" do
      let(:argv) { ["--github-site", "https://ghe.example.com", "--config-file", "does_not_exist"] }

      it "uses the configured site when inspecting remotes" do
        allow(GitHubChangelogGenerator::GitRemote).to receive(:user_and_project)
          .with(github_site: "https://ghe.example.com").and_return(user: "remote-user", project: "remote-project")

        expect { described_class.parse_options(argv) }.to output(/remote-project/).to_stdout
      end
    end

    context "when only one required argument is given" do
      let(:argv) { ["--user", "cli-user", "--config-file", "does_not_exist"] }

      before do
        allow(GitHubChangelogGenerator::GitRemote).to receive(:user_and_project).and_return(
          user: "remote-user",
          project: "remote-project"
        )
      end

      it "only fills in the missing value from the current repository" do
        expect { described_class.parse_options(argv) }
          .to output(/:user=>"cli-user".*:project=>"remote-project"/m).to_stdout
      end
    end
  end
end
