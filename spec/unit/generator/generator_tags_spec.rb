# frozen_string_literal: true

describe GitHubChangelogGenerator::Generator do
  def tag_with_name(tag)
    {
      "name" => tag
    }
  end

  def tags_from_strings(tags_strings)
    tags_strings.map do |tag|
      tag_with_name(tag)
    end
  end

  describe "#detect_link_tag_time" do
    let(:newer_tag) { nil }

    let(:default_options) { GitHubChangelogGenerator::Parser.default_options.merge(verbose: false) }
    let(:options) do
      {
        next: "2.0.0"
      }
    end
    let(:generator) { described_class.new(default_options.merge(options)) }

    subject do
      generator.detect_link_tag_time(newer_tag)
    end

    context "When the local date is not the same as the UTC date" do
      before do
        # 2020-12-27T17:00:00-10:00 is 2020-12-28T03:00:00Z.
        # GitHub API date & time use UTC, so this instant when converted as a
        # date should be 2020-12-28.
        expect(Time).to receive(:new).and_return(Time.new(2020, 12, 27, 17, 0, 0, "-10:00"))
      end

      it { is_expected.to eq(["HEAD", "2.0.0", Time.gm(2020, 12, 28, 3)]) }
    end
  end

  describe "#get_time_of_tag" do
    current_time = Time.now
    before(:all) { @generator = GitHubChangelogGenerator::Generator.new }
    context "run with nil parameter" do
      it "should raise ChangelogGeneratorError" do
        expect { @generator.get_time_of_tag nil }.to raise_error(GitHubChangelogGenerator::ChangelogGeneratorError)
      end
    end
    context "fetch already filled tag" do
      before { @generator.instance_variable_set :@tag_times_hash, "valid_tag" => current_time }
      subject { @generator.get_time_of_tag tag_with_name("valid_tag") }
      it { is_expected.to be_a_kind_of(Time) }
      it { is_expected.to eq(current_time) }
    end
    context "fetch not filled tag" do
      before do
        mock = double("fake fetcher")
        allow(mock).to receive_messages(fetch_date_of_tag: current_time)
        @generator.instance_variable_set :@fetcher, mock
      end
      subject do
        of_tag = @generator.get_time_of_tag(tag_with_name("valid_tag"))
        of_tag
      end
      it { is_expected.to be_a_kind_of(Time) }
      it { is_expected.to eq(current_time) }
    end
  end

  describe "#sort_tags_by_date" do
    let(:time1) { Time.at(1) }
    let(:time2) { Time.at(2) }
    let(:time3) { Time.at(3) }

    before(:all) do
      @generator = GitHubChangelogGenerator::Generator.new
    end

    before do
      @generator.instance_variable_set(:@tag_times_hash, "valid_tag1" => time1,
                                                         "valid_tag2" => time2,
                                                         "valid_tag3" => time3)
    end

    subject do
      @generator.sort_tags_by_date(tags)
    end
    context "sort unsorted tags" do
      let(:tags) { tags_from_strings %w[valid_tag1 valid_tag2 valid_tag3] }

      it { is_expected.to be_a_kind_of(Array) }
      it { is_expected.to eq(tags.reverse) }
    end
    context "sort sorted tags" do
      let(:tags) { tags_from_strings %w[valid_tag3 valid_tag2 valid_tag1] }

      it { is_expected.to be_a_kind_of(Array) }
      it { is_expected.to eq(tags) }
    end
  end
end
