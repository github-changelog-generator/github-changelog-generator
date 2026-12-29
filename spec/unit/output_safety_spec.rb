# frozen_string_literal: true

require "tmpdir"
require "github_changelog_generator/cli"

module GitHubChangelogGenerator
  RSpec.describe "Changelog output safety" do
    around do |example|
      Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } }
    end

    let(:args) { %w[--no-config --repo org/repo -o CHANGELOG.md] }
    let(:path) { "CHANGELOG.md" }

    let(:generator) { instance_double(Generator, compound_changelog: "# Generated\n") }

    before { allow(Generator).to receive(:new).and_return(generator) }

    def during_generation
      allow(generator).to receive(:compound_changelog) do
        yield
        "# Generated\n"
      end
    end

    it "leaves an in-place edit intact and reports the conflict only on stderr" do
      File.write(path, "old")
      during_generation { File.write(path, "manual edit") }
      expect do
        expect { CLI.run(args) }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
      end.to output("").to_stdout.and output(/Error: .*changed during generation/).to_stderr
      expect(File.read(path)).to eq("manual edit")
      expect(Dir.children(".")).to eq([path])
    end

    it "preserves an editor's replacement even with the same size and modification time" do
      File.write(path, "old")
      during_generation do
        File.write("replacement", "new")
        File.utime(File.atime(path), File.mtime(path), "replacement")
        File.rename("replacement", path)
      end
      expect { ChangelogGenerator.new(args).run }.to raise_error(ChangelogGeneratorError, /changed during generation/)
      expect(File.read(path)).to eq("new")
      expect(Dir.children(".")).to eq([path])
    end

    it "does not overwrite a file created by a concurrent run" do
      during_generation { File.write(path, "other run") }
      expect { ChangelogGenerator.new(args).run }.to raise_error(ChangelogGeneratorError, /changed during generation/)
      expect(File.read(path)).to eq("other run")
      expect(Dir.children(".")).to eq([path])
    end

    it "does not recreate a file deleted during generation" do
      File.write(path, "old")
      during_generation { File.delete(path) }
      expect { ChangelogGenerator.new(args).run }.to raise_error(ChangelogGeneratorError, /changed during generation/)
      expect(Dir.children(".")).to be_empty
    end

    it "leaves an existing lock and the output alone, and allows a later retry" do
      File.write(path, "old")
      Dir.mkdir(".CHANGELOG.md.lock")
      command = ChangelogGenerator.new(args)
      expect { command.run }.to raise_error(ChangelogGeneratorError, /locked/)
      expect(File.read(path)).to eq("old")
      expect(Dir.children(".")).to contain_exactly(path, ".CHANGELOG.md.lock")

      Dir.rmdir(".CHANGELOG.md.lock")
      expect { command.run }.to output(/Wrote/).to_stderr
      expect(File.read(path)).to eq("# Generated\n")
      expect(Dir.children(".")).to eq([path])
    end

    it "leaves the old file intact if syncing the temporary file fails" do
      File.write(path, "old")
      allow_any_instance_of(File).to receive(:fsync).and_raise(Errno::ENOSPC)
      expect { ChangelogGenerator.new(args).run }.to raise_error(ChangelogGeneratorError, /File operation/)
      expect(File.read(path)).to eq("old")
      expect(Dir.children(".")).to eq([path])
    end
  end
end
