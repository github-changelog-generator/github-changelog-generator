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

  it "includes the local files linked by the README and migration guide" do
    %w[README.md MIGRATING.md].each do |name|
      text = File.read(File.expand_path("../../#{name}", __dir__))
      paths = text.scan(/\]\(([^)#]+)(?:#[^)]*)?\)/).flatten.reject { |path| path.start_with?("https://") }
      expect(paths - package.files).to be_empty
    end
  end

  it "excludes development files and previous builds" do
    expect(package.files.grep(%r{\A(?:spec/|coverage/|Rakefile|Gemfile)|\.(?:gem|log)\z})).to be_empty
  end
end
