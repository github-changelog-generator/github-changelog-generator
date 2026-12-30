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

    it "does not overwrite a concurrent creation between the final check and publication" do
      expect(File).to receive(:link).and_wrap_original do |link, source, destination|
        File.write(destination, "other writer")
        link.call(source, destination)
      end
      expect { ChangelogGenerator.new(args).run }.to raise_error(ChangelogGeneratorError, /changed during generation/)
      expect(File.read(path)).to eq("other writer")
      expect(Dir.children(".")).to eq([path])
    end

    it "respects the file lock of a writer without directory read access even when the directory is readable" do
      File.write(path, "old")
      command = ChangelogGenerator.new(args)
      allow(command).to receive(:sleep)
      File.open(path) do |writer|
        expect(writer.flock(File::LOCK_EX | File::LOCK_NB)).to eq(0)
        expect { command.run }.to raise_error(ChangelogGeneratorError, /locked/)
      end
      expect(File.read(path)).to eq("old")
      expect(Dir.children(".")).to eq([path])
    end

    it "does not recreate a file deleted during generation" do
      File.write(path, "old")
      during_generation { File.delete(path) }
      expect { ChangelogGenerator.new(args).run }.to raise_error(ChangelogGeneratorError, /changed during generation/)
      expect(Dir.children(".")).to be_empty
    end

    it "rechecks the destination after waiting for the previous writer", unless: Gem.win_platform? do
      File.write(path, "original")
      command = ChangelogGenerator.new(args)
      File.open(path) do |writer|
        expect(writer.flock(File::LOCK_EX | File::LOCK_NB)).to eq(0)
        expect(command).to receive(:sleep).once do
          File.write("replacement", "other run")
          File.rename("replacement", path)
          writer.flock(File::LOCK_UN)
        end
        expect { command.run }.to raise_error(ChangelogGeneratorError, /changed during generation/)
      end
      expect(File.read(path)).to eq("other run")
      expect(Dir.children(".")).to eq([path])
    end

    it "refuses a live writer and allows a retry when its descriptor closes" do
      allow(File).to receive(:open).and_call_original
      allow(File).to receive(:open).with(".").and_raise(Errno::EACCES)
      File.write(path, "old")
      command = ChangelogGenerator.new(args)
      File.open(path) do |writer|
        expect(writer.flock(File::LOCK_EX | File::LOCK_NB)).to eq(0)
        expect { command.run }.to raise_error(ChangelogGeneratorError, /locked/)
        expect(Dir.children(".")).to eq([path])
      end
      expect(File.read(path)).to eq("old")

      expect { command.run }.to output(/Wrote/).to_stderr
      expect(File.read(path)).to eq("# Generated\n")
    end

    it "allows the next writer after a process is killed immediately after rename", if: Process.respond_to?(:fork) do
      File.write(path, "old")
      pid = Process.fork do
        allow(File).to receive(:rename).and_wrap_original do |rename, source, destination|
          rename.call(source, destination)
          Process.kill("KILL", Process.pid)
        end
        ChangelogGenerator.new(args).run
        exit! 1
      end
      expect(Process.wait2(pid).last.termsig).to eq(Signal.list.fetch("KILL"))
      expect(File.read(path)).to eq("# Generated\n")
      expect(Dir.children(".")).to eq([path])

      allow(generator).to receive(:compound_changelog).and_return("# Retry\n")
      expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
      expect(File.read(path)).to eq("# Retry\n")
    end

    it "ignores a leftover lock directory without deleting it" do
      Dir.mkdir(".CHANGELOG.md.lock")
      expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
      expect(File.read(path)).to eq("# Generated\n")
      expect(Dir.children(".")).to contain_exactly(path, ".CHANGELOG.md.lock")
    end

    it "can replace a write-only file without reading it", unless: Gem.win_platform? do
      File.write(path, "old")
      File.chmod(0o200, path)
      expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
      expect(File.stat(path).mode & 0o777).to eq(0o200)
      File.chmod(0o600, path)
      expect(File.read(path)).to eq("# Generated\n")
    end

    it "can create the first output without a directory handle" do
      allow(File).to receive(:open).and_call_original
      expect(File).not_to receive(:open).with(".")
      expect { ChangelogGenerator.new(args).run }.to output(/Wrote/).to_stderr
      expect(File.read(path)).to eq("# Generated\n")
      expect(Dir.children(".")).to eq([path])
    end

    it "fails safely when the filesystem cannot publish a new file atomically" do
      allow(File).to receive(:link).and_raise(NotImplementedError)
      expect { ChangelogGenerator.new(args).run }.to raise_error(ChangelogGeneratorError, /safe output/)
      expect(Dir.children(".")).to be_empty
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
