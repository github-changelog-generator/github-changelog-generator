# frozen_string_literal: true

RSpec.describe GitHubChangelogGenerator::GitRemote do
  describe ".user_and_project" do
    let(:status) { instance_double(Process::Status, success?: success) }
    let(:success) { true }

    before do
      allow(Open3).to receive(:capture2)
        .with("git", "config", "--get-regexp", "^remote\\..*\\.url$")
        .and_return([git_config_output, status])
    end

    context "when origin is configured with an SSH remote" do
      let(:git_config_output) do
        <<~OUTPUT
          remote.upstream.url https://github.com/acme/changelog.git
          remote.origin.url git@github.com:github-changelog-generator/github-changelog-generator.git
        OUTPUT
      end

      it "prefers origin and extracts the owner and repository" do
        expect(described_class.user_and_project).to eq(
          user: "github-changelog-generator",
          project: "github-changelog-generator"
        )
      end
    end

    context "when the remote uses an HTTPS URL" do
      let(:git_config_output) do
        "remote.origin.url https://github.com/octo-org/octo-repo.git\n"
      end

      it "extracts the owner and repository from the URL" do
        expect(described_class.user_and_project).to eq(
          user: "octo-org",
          project: "octo-repo"
        )
      end
    end

    context "when origin points to a different hosting provider" do
      let(:git_config_output) do
        <<~OUTPUT
          remote.origin.url git@gitlab.com:example/wrong.git
          remote.upstream.url https://github.com/example/right.git
        OUTPUT
      end

      it "uses the GitHub remote" do
        expect(described_class.user_and_project).to eq(user: "example", project: "right")
      end
    end

    context "when no remote matches the configured site" do
      let(:git_config_output) { "remote.origin.url https://gitlab.com/example/wrong.git\n" }

      it "returns nil" do
        expect(described_class.user_and_project).to be_nil
      end
    end

    context "when GitHub SSH uses port 443" do
      let(:git_config_output) { "remote.origin.url ssh://git@ssh.github.com:443/example/project.git\n" }

      it "recognizes GitHub's SSH host" do
        expect(described_class.user_and_project).to eq(user: "example", project: "project")
      end
    end

    context "when git is not available or there are no configured remotes" do
      let(:git_config_output) { "" }
      let(:success) { false }

      it "returns nil" do
        expect(described_class.user_and_project).to be_nil
      end
    end

    context "when git is not installed" do
      let(:git_config_output) { "" }
      let(:success) { false }

      before do
        # Override the shared before block to raise instead
        allow(Open3).to receive(:capture2)
          .with("git", "config", "--get-regexp", "^remote\\..*\\.url$")
          .and_raise(Errno::ENOENT)
      end

      it "returns nil" do
        expect(described_class.user_and_project).to be_nil
      end
    end

    context "when the remote has a path prefix (e.g. GitHub Enterprise)" do
      let(:git_config_output) do
        "remote.origin.url https://ghe.example.com/prefix/octo-org/octo-repo.git\n"
      end

      it "matches the configured site and extracts the last two path segments" do
        expect(described_class.user_and_project(github_site: "https://ghe.example.com/prefix")).to eq(
          user: "octo-org",
          project: "octo-repo"
        )
      end
    end

    context "when the remote name contains dots" do
      let(:git_config_output) do
        "remote.my.fork.url git@github.com:my-user/my-project.git\n"
      end

      it "correctly parses the remote name and extracts user/project" do
        expect(described_class.user_and_project).to eq(
          user: "my-user",
          project: "my-project"
        )
      end
    end
  end
end
