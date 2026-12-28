# frozen_string_literal: true

module GitHubChangelogGenerator
  RSpec.describe ReleaseSelection do
    let(:tags) { %w[v4 v3 v2 v1 1 0].map { |name| { "name" => name } } }

    def pairs(*args)
      selection = described_class.new(ArgvParser.new.parse!(args))
      selection.validate!
      selection.validate_names!(tags)
      selection.pairs(tags).map { |pair| pair.map { |tag| tag&.fetch("name") } }
    end

    {
      %w[--latest] => [%w[v3 v4]],
      %w[--latest 2] => [%w[v3 v4], %w[v2 v3]],
      %w[--tag 0] => [[nil, "0"]],
      %w[--tag 1] => [%w[0 1]],
      %w[--from v2 --through v3] => [%w[v2 v3], %w[v1 v2]],
      %w[--through v3 --from v2] => [%w[v2 v3], %w[v1 v2]],
      %w[--from v1 --before v3] => [%w[v1 v2], %w[1 v1]],
      %w[--after v1 --before v3] => [%w[v1 v2]],
      %w[--after v1 --through v3] => [%w[v2 v3], %w[v1 v2]],
      %w[--from v2 --through v2] => [%w[v1 v2]],
      %w[--before 1] => [[nil, "0"]],
      %w[--after v3] => [%w[v3 v4]],
      %w[--pending] => [],
      %w[--next v5] => [],
      %w[--latest --pending] => [%w[v3 v4]],
      %w[--match-tags ^v --ignore-tags v[24]$] => [%w[v2 v3], %w[1 v1]],
      %w[--ignore-tags v4 --match-tags ^v --latest] => [%w[v2 v3]],
      %w[--match-tags ^v2$] => [%w[v1 v2]],
      %w[--from v1 --through v3 --ignore-tags v[13]$] => [%w[v1 v2]]
    }.each do |args, expected|
      it "preserves predecessors for #{args.join(' ')}" do
        expect(pairs(*args)).to eq(expected)
      end
    end

    %w[tag from through before after].each do |key|
      it "reports an unknown --#{key} without printing its value" do
        expect { pairs("--#{key}", "SECRET") }.to raise_error(ChangelogGeneratorError, /--#{key}/) do |e|
          expect(e.message).not_to include("SECRET")
        end
      end
    end

    [%w[--after v1 --before v2], %w[--after v1 --through v1], %w[--from v2 --before v2],
     %w[--from v4 --through v1], %w[--tag v2 --ignore-tags v2], %w[--ignore-tags .*],
     %w[--next 0], %w[--after v4 --pending]].each do |args|
      it "does not widen #{args.join(' ')}" do
        expect { pairs(*args) }.to raise_error(ChangelogGeneratorError)
      end
    end

    it "orders equal timestamps independently of API order" do
      generator = Generator.new
      allow(generator).to receive(:get_time_of_tag).and_return(Time.at(1))
      expect(generator.sort_tags_by_date(tags.shuffle)).to eq(tags)
    end
  end
end
