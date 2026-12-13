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
