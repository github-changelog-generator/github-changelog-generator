# frozen_string_literal: true

RSpec.describe "Gem contents" do
  let(:package) do
    Dir.chdir(File.expand_path("../..", __dir__)) do
      Gem::Specification.load("github_changelog_generator.gemspec")
    end
  end

  it "ships both entry points, library, bundled CA and user documentation" do
    expect(package.version.to_s).to eq(GitHubChangelogGenerator::VERSION)
    expect(package.executables).to contain_exactly("github_changelog_generator", "git-generate-changelog")
    expect(package.files).to include(
      "bin/github_changelog_generator", "bin/git-generate-changelog", "lib/github_changelog_generator.rb",
      "lib/github_changelog_generator/cli.rb", "lib/github_changelog_generator/task.rb",
      "lib/github_changelog_generator/ssl_certs/cacert.pem", "man/git-generate-changelog.1",
      "man/git-generate-changelog.md", "README.md", "MIGRATING.md", "images/logo.svg", "LICENSE"
    )
  end

  it "excludes development files and previous builds" do
    expect(package.files.grep(%r{\A(?:spec/|coverage/|Rakefile|Gemfile)|\.(?:gem|log)\z})).to be_empty
  end
end
