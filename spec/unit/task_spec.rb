# frozen_string_literal: true

module GitHubChangelogGenerator
  RSpec.describe RakeTask do
    around do |example|
      Rake.with_application do
        Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
      end
    end

    def run_task(&block)
      described_class.new(:changelog, &block)
      allow(Generator).to receive(:new) do |options|
        @options = options
        instance_double(Generator, compound_changelog: "content")
      end
      Rake::Task[:changelog].invoke
      @options
    end

    it "generates only public setters and honors explicit false, arrays and Ruby hashes" do
      File.write(ParserFile::DEFAULT, "repo=org/repo\nlatest=3\nissue-line-body=true\n")
      expect do
        options = run_task do |task|
          Settings::DEFINITIONS.each_key { |key| expect(task).to respond_to(:"#{key}=") }
          task.latest = 2
          task.issue_line_body = false
          task.sections = { bugs: { prefix: "Fixes" } }
          task.exclude_labels = %w[bot docs]
          task.front_matter_json = { published: false }
        end
        expect(options.to_hash).to include(latest: 2, issue_line_body: false, exclude_labels: %w[bot docs], project: "repo")
        expect(options[:sections]).to eq("bugs" => { "prefix" => "Fixes" })
        expect(options[:frontmatter]).to include("published: false")
      end.to output("content\n").to_stdout
    end

    it "supports an alternate configuration and shares output handling" do
      File.write("custom.conf", "repo=owner/repo\ntag=v1\n")
      expect do
        run_task do |task|
          task.config = "custom.conf"
          task.output = "custom.md"
        end
      end.to output(/custom.md/).to_stderr
      expect(File.read("custom.md")).to eq("content")
    end

    it "can skip project configuration" do
      File.write(ParserFile::DEFAULT, "token=SECRET")
      expect do
        run_task do |task|
          task.no_config = true
          task.repo = "owner/repo"
          task.pending = true
        end
      end.to output("content\n").to_stdout
    end

    it "rejects conflicts, removed forms and malformed settings before generation" do
      expect(Generator).not_to receive(:new)
      expect { run_task { |task| task.last_tags = 3 } }.to raise_error(ParserError, /--latest/)
      expect { run_task { |task| task.latest = 0 } }.to raise_error(ParserError, /positive/)
      expect do
        run_task do |task|
          task.tag = "1"
          task.from = "2"
        end
      end.to raise_error(ParserError, /Choose one/)
    end
  end
end
