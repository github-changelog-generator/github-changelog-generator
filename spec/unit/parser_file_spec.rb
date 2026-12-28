# frozen_string_literal: true

module GitHubChangelogGenerator
  RSpec.describe ParserFile do
    def parse(text)
      described_class.new.parse(text)
    end

    it "keeps comments, blank lines and equals signs out of key parsing" do
      expect(parse("\n # comment\n; another\nheader==== Changes ===\r\nissue_line_date=false\n")).to eq(header: "=== Changes ===", issue_line_date: false)
    end

    it "keeps numeric and boolean-looking text literal" do
      expect(parse("from=0\nthrough=1\nnext=false\nheader=1\nlatest=1\n")).to eq(from: "0", through: "1", next: "false", header: "1", latest: 1)
    end

    it "reads lists, numbers and booleans by declared type" do
      expect(parse("exclude-labels=duplicate, not planned\nmax_issues=123\nsimple-list=true\n")).to eq(exclude_labels: ["duplicate", "not planned"], max_issues: 123, simple_list: true)
    end

    it "never prints a raw line or a secret" do
      %w[unknown token require output config no-config latest simple-list].each do |key|
        expect { parse("# file\n#{key}=SECRET") }.to raise_error(ParserError, /line 2/) do |e|
          expect(e.message).not_to include("SECRET")
        end
      end
      expect { parse("SECRET") }.to raise_error(ParserError, /line 1/)
    end

    it "rejects duplicate keys even in a different spelling" do
      expect { parse("match-tags=one\nmatch_tags=two") }.to raise_error(ParserError, /line 2.*Duplicate/)
    end
  end
end
