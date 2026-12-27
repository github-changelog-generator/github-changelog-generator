# frozen_string_literal: true

require "stringio"

module GitHubChangelogGenerator
  RSpec.describe "Configuration compatibility" do
    def from_file(contents)
      Parser.default_options.tap { |options| ParserFile.new(options, StringIO.new(contents)).parse! }
    end

    it "accepts CLI headings and their original internal names" do
      %w[summary deprecated removed security].each do |name|
        key = :"#{name}_prefix"
        expect(from_file("#{name}-label=Heading")[key]).to eq("Heading")
        expect(from_file("#{name}-label=1")[key]).to eq("1")
        expect(from_file("#{name}_prefix=Legacy")[key]).to eq("Legacy")
      end
    end

    it "treats numeric tag names as strings and still parses boolean switches" do
      options = from_file("since-tag=0\ndue-tag=1\nfuture-release=1\nunreleased=0\npull-requests=yes\n")
      expect(options.to_hash).to include(since_tag: "0", due_tag: "1", future_release: "1", unreleased: false, pulls: true)
    end

    it "formats JSON object front matter exactly like the CLI and preserves literal forms" do
      json = '{"layout":"post","published":false}'
      cli = {}
      ArgvParser.new(cli).parse!(["--front-matter", json])
      expect(from_file("front-matter-json=#{json}")[:frontmatter]).to eq(cli[:frontmatter])
      expect(from_file("front-matter=#{json}")[:frontmatter]).to eq(json)
      expect(from_file("front_matter=#{json}")[:frontmatter]).to eq(json)
      expect { from_file("front-matter-json={bad}") }.to raise_error(ParserError, /line #1/)
      expect(from_file("frontmatter=#{json}")[:frontmatter]).to eq(json)
      expect(from_file("front-matter={literal}")[:frontmatter]).to eq("{literal}")
      expect(from_file("front-matter=Résumé")[:frontmatter]).to eq("Résumé")
    end

    it "never executes Ruby from an automatically loaded project file" do
      options = from_file("require=demo.rb")
      expect { options.load_custom_ruby_files }.to raise_error(ArgumentError, /--require/)
      ArgvParser.new(options).parse!(%w[--require one.rb,two.rb])
      expect(options[:require]).to eq(%w[one.rb two.rb])
    end

    it "documents every CLI switch and negation in the manual" do
      manual = File.read(File.expand_path("../../man/git-generate-changelog.md", __dir__))
      documented = manual.scan(/^  (?:-\w, )?(--(?:\[no-\])?[a-z-]+)/).flatten
      switches = ArgvParser.new.parser.to_s.scan(/^ +(?:-\w, )?(--(?:\[no-\])?[a-z-]+)/).flatten
      expect(documented).to match_array(switches)
    end
  end
end
