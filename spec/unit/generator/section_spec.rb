# frozen_string_literal: true

module GitHubChangelogGenerator
  RSpec.describe Section do
    let(:options) { {} }
    subject(:section) { described_class.new(options) }

    describe "#generate_content" do
      let(:options) { { issues: [issue], options: { issue_line_labels: selection } } }
      let(:issue) do
        {
          "title" => "Fix rendering",
          "number" => 42,
          "html_url" => "https://github.com/org/repo/issues/42",
          "labels" => %w[bug docs].map do |name|
            { "name" => name, "url" => "https://api.github.com/repos/org/repo/labels/#{name}" }
          end
        }
      end
      let(:line) { '- Fix rendering [\#42](https://github.com/org/repo/issues/42)' }
      let(:bug) { "[[bug](https://github.com/org/repo/labels/bug)]" }
      let(:docs) { "[[docs](https://github.com/org/repo/labels/docs)]" }

      context "with ALL labels requested" do
        let(:selection) { ["ALL"] }

        it "links each label in issue order using the web URL" do
          expect(section.generate_content).to eq "#{line} #{bug} #{docs}\n\n"
        end
      end

      context "with specific labels requested" do
        let(:selection) { %w[docs enhancement] }

        it "only links matching labels" do
          expect(section.generate_content).to eq "#{line} #{docs}\n\n"
        end
      end

      context "with no labels requested" do
        let(:selection) { [] }

        it "leaves the issue line unchanged" do
          expect(section.generate_content).to eq "#{line}\n\n"
        end
      end
    end

    describe "#encapsulate_string" do
      let(:string) { "" }

      context "with the empty string" do
        it "returns the string" do
          expect(section.send(:encapsulate_string, string)).to eq string
        end
      end

      context "with a string with an escape-needing character in it" do
        let(:string) { "<Inside> and outside" }

        it "returns the string escaped" do
          expect(section.send(:encapsulate_string, string)).to eq '\\<Inside\\> and outside'
        end
      end

      context "with a backticked string with an escape-needing character in it" do
        let(:string) { 'back `\` slash' }

        it "returns the string" do
          expect(section.send(:encapsulate_string, string)).to eq 'back `\` slash'
        end
      end
    end

    describe "#normalize_body" do
      context "it should remove CR" do
        let(:body) { "Some content from GitHub\r\n\r\nUser is describing something" }
        it "returns a cleaned body" do
          expect(section.send(:normalize_body, body)).to eq "Some content from GitHub\n\nUser is describing something"
        end
      end
    end
  end
end
