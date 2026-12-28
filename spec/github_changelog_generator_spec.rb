# frozen_string_literal: true

module GitHubChangelogGenerator
  RSpec.describe ChangelogGenerator do
    around do |example|
      Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
    end

    let(:args) { %w[--repo org/repo] }
    let(:generator) { instance_double(Generator, compound_changelog: "# Markdown\n") }

    it "writes Markdown only to stdout by default or with -o -" do
      allow(Generator).to receive(:new).and_return(generator)
      [[], %w[-o -]].each do |flags|
        expect { described_class.new(args + flags).run }.to output("# Markdown\n").to_stdout
        expect(File).not_to exist("CHANGELOG.md")
      end
    end

    it "replaces an explicit output file only after rendering" do
      File.write("out.md", "old")
      File.chmod(0o640, "out.md")
      allow(Generator).to receive(:new).and_return(generator)
      expect { described_class.new(args + %w[-o out.md]).run }.to output(/out.md/).to_stderr
      expect(File.read("out.md")).to eq("# Markdown\n")
      expect(File.stat("out.md").mode & 0o777).to eq(0o640)
    end

    it "protects hard links to history, configuration and the effective CA bundle" do
      File.write("input", "header=Notes")
      File.link("input", "out.md")
      [%w[--history input], %w[--config input], %w[--ssl-ca-file input]].each do |flags|
        expect { described_class.new(args + flags + %w[-o out.md]) }.to raise_error(ParserError, /input files/)
      end
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("SSL_CA_FILE").and_return("input")
      expect { described_class.new(args + %w[-o input]) }.to raise_error(ParserError, /input files/)
      expect { described_class.new(args + %w[-o out.md]) }.to raise_error(ParserError, /input files/)
    end

    it "rejects dangling output symlinks and rechecks before replacement" do
      File.symlink("missing", "link")
      expect { described_class.new(args + %w[-o link]) }.to raise_error(ParserError, /symbolic link/)
      allow(Generator).to receive(:new).and_return(generator)
      command = described_class.new(args + %w[-o out.md])
      File.write("existing", "original")
      File.symlink("existing", "out.md")
      expect { command.run }.to raise_error(ParserError, /symbolic link/)
      expect(File.symlink?("out.md")).to be(true)
      expect(File.read("existing")).to eq("original")
      expect(Dir.glob(".changelog*")).to be_empty
    end

    it "keeps the original file and removes the temporary file on rename failure" do
      File.write("out.md", "original")
      allow(Generator).to receive(:new).and_return(generator)
      allow(File).to receive(:rename).and_raise(Errno::EACCES)
      expect { described_class.new(args + %w[-o out.md]).run }.to raise_error(ChangelogGeneratorError, /File operation/)
      expect(File.read("out.md")).to eq("original")
      expect(Dir.children(".")).to eq(["out.md"])
    end

    it "preserves output on bad arguments, empty selections and missing history" do
      File.write("out.md", "old")
      allow(OctoFetcher).to receive(:new).and_return(instance_double(OctoFetcher, fetch_all_tags: []))
      [%w[--tag absent], %w[--latest 0], %w[--after missing], %w[--history missing],
       %w[--history out.md], %w[--since-tag v1], %w[--tag v1 --all]].each do |flags|
        expect { described_class.new(args + %w[-o out.md] + flags).run }.to raise_error(/tag|TAG|latest|history|input|removed|Choose/i)
        expect(File.read("out.md")).to eq("old")
      end
    end
  end
end
