# frozen_string_literal: true

require "tmpdir"

RSpec.describe GitHubChangelogGenerator::RakeTask do
  around do |example|
    Rake.with_application do
      Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
    end
  end

  def run_task(&block)
    described_class.new(:changelog, &block)
    allow(GitHubChangelogGenerator::Generator).to receive(:new) do |options|
      @options = options
      instance_double(GitHubChangelogGenerator::Generator, compound_changelog: "content")
    end
    Rake::Task[:changelog].invoke
    @options
  end

  it "reads the project file and gives explicit task settings precedence" do
    File.write(".github_changelog_generator", "user=owner\nproject=repo\nfuture-release=v2\nunreleased=true\n")
    options = run_task do |task|
      task.project = "other"
      task.unreleased = false
    end

    expect(options[:user]).to eq("owner")
    expect(options[:project]).to eq("other")
    expect(options[:future_release]).to eq("v2")
    expect(options[:unreleased]).to be(false)
  end

  it "passes release selection and formatting settings through to the generator" do
    File.write(".github_changelog_generator", "user=owner\nproject=repo\nexclude-pr-authors=bot,octocat\nissue-links=true\n")
    options = run_task do |task|
      task.last_tags = 2
      task.skip_empty_releases = true
      task.date_offset = "+05:30"
      task.issue_line_date = true
      task.issue_links = false
      task.sort_prs_by_merge_date = true
    end

    expect(options.to_hash).to include(last_tags: 2, skip_empty_releases: true, date_offset: "+05:30",
                                       issue_line_date: true, issue_links: false, sort_prs_by_merge_date: true,
                                       exclude_pr_authors: %w[bot octocat])
  end

  it "provides setters for all generator settings and lets Rake override file values" do
    File.write(".github_changelog_generator", "user=org\nproject=repo\nissue-line-body=true\nsecurity-prefix=Old\n")
    options = run_task do |task|
      GitHubChangelogGenerator::Options::KNOWN_OPTIONS.each { |key| expect(task).to respond_to(:"#{key}=") }
      task.issue_line_body = false
      task.security_prefix = "Fixes"
      task.due_tag = "v3"
    end

    expect(options.to_hash).to include(issue_line_body: false, security_prefix: "Fixes", due_tag: "v3")
  end

  it "supports an alternate path" do
    File.write("custom.conf", "user=owner\nproject=repo\noutput=custom.md\n")
    run_task { |task| task.config_file = "custom.conf" }
    expect(File.read("custom.md")).to eq("content")
  end

  it "can skip project configuration" do
    File.write(".github_changelog_generator", "future-release=v2\n")
    options = run_task do |task|
      task.config_file = false
      task.user = "owner"
      task.project = "repo"
    end
    expect(options[:future_release]).to be_nil
  end
end
