# frozen_string_literal: true

module GitHubChangelogGenerator
  describe Generator do
    let(:default_options) { GitHubChangelogGenerator::Parser.default_options.merge(verbose: false) }
    let(:options) { {} }
    let(:generator) { described_class.new(default_options.merge(options)) }
    let(:bad_label) { { "name" => "BAD" } }
    let(:good_label) { { "name" => "GOOD" } }

    describe "#filter_merged_pull_requests" do
      it "skips the closed PR request when no candidates remain" do
        expect_any_instance_of(OctoFetcher).not_to receive(:fetch_closed_pull_requests)
        expect(generator.filter_merged_pull_requests([])).to eq([])
      end

      it "keeps merged PRs in issue order and preserves dates missing from the response" do
        closed = [{ "number" => 1, "merged_at" => "first" }, { "number" => 2, "merged_at" => nil },
                  { "number" => 3, "merged_at" => "third" }]
        allow_any_instance_of(OctoFetcher).to receive(:fetch_closed_pull_requests).and_return(closed)
        candidates = [3, 2, 1, 4, 5].map { |number| { "number" => number } }
        candidates.last["merged_at"] = "known"

        result = generator.filter_merged_pull_requests(candidates)

        expect(result.map { |pr| pr["merged_at"] }).to eq(%w[third first known])
      end
    end

    describe "pull requests" do
      let(:bad_pull_request) { { "pull_request" => {}, "labels" => [bad_label] } }
      let(:good_pull_request) { { "pull_request" => {}, "labels" => [good_label] } }
      let(:unlabeled_pull_request) { { "pull_request" => {}, "labels" => [] } }
      let(:pull_requests) { [bad_pull_request, good_pull_request, unlabeled_pull_request] }

      describe "#filter_wo_labels" do
        subject do
          generator.filter_wo_labels(pull_requests)
        end

        let(:expected_pull_requests) { pull_requests }

        it { is_expected.to eq(expected_pull_requests) }

        context "when 'add_pr_wo_labels' is false" do
          let(:options) { { add_pr_wo_labels: false } }
          let(:expected_pull_requests) { [bad_pull_request, good_pull_request] }

          it { is_expected.to eq(expected_pull_requests) }
        end

        context "when 'add_pr_wo_labels' is true" do
          let(:options) { { add_pr_wo_labels: true } }

          it { is_expected.to eq(expected_pull_requests) }
        end
      end
    end

    describe "issues" do
      let(:bad_issue) { { "labels" => [bad_label] } }
      let(:good_issue) { { "labels" => [good_label] } }
      let(:unlabeled_issue) { { "labels" => [] } }
      let(:issues) { [bad_issue, good_issue, unlabeled_issue] }

      describe "#filter_wo_labels" do
        subject do
          generator.filter_wo_labels(issues)
        end

        let(:expected_issues) { issues }

        it { is_expected.to eq(expected_issues) }

        context "when 'add_issues_wo_labels' is false" do
          let(:options) { { add_issues_wo_labels: false } }
          let(:expected_issues) { [bad_issue, good_issue] }

          it { is_expected.to eq(expected_issues) }
        end

        context "when 'add_issues_wo_labels' is true" do
          let(:options) { { add_issues_wo_labels: true } }

          it { is_expected.to eq(expected_issues) }
        end
      end

      describe "#exclude_issues_by_labels" do
        subject do
          generator.exclude_issues_by_labels(issues)
        end

        let(:expected_issues) { issues }

        it { is_expected.to eq(expected_issues) }

        context "when 'exclude_labels' is provided" do
          let(:options) { { exclude_labels: %w[BAD BOO] } }
          let(:expected_issues) { [good_issue, unlabeled_issue] }

          it { is_expected.to eq(expected_issues) }
        end

        context "with no option given" do
          subject(:generator) { described_class.new }
          it "passes everything through when no option given" do
            result = generator.exclude_issues_by_labels(issues)

            expect(result).to eq(issues)
          end
        end
      end

      describe "#get_filtered_issues" do
        subject do
          generator.get_filtered_issues(issues)
        end

        let(:expected_issues) { issues }

        it { is_expected.to eq(expected_issues) }

        context "when 'exclude_labels' is provided" do
          let(:options) { { exclude_labels: %w[BAD BOO] } }
          let(:expected_issues) { [good_issue, unlabeled_issue] }

          it { is_expected.to eq(expected_issues) }
        end

        context "when 'add_issues_wo_labels' is false" do
          let(:options) { { add_issues_wo_labels: false } }
          let(:expected_issues) { [bad_issue, good_issue] }

          it { is_expected.to eq(expected_issues) }

          context "with 'exclude_labels'" do
            let(:options) { { add_issues_wo_labels: false, exclude_labels: %w[GOOD] } }
            let(:expected_issues) { [bad_issue] }

            it { is_expected.to eq(expected_issues) }
          end

          context "with 'include_labels'" do
            let(:options) { { add_issues_wo_labels: false, include_labels: %w[GOOD] } }
            let(:expected_issues) { [good_issue] }

            it { is_expected.to eq(expected_issues) }
          end
        end

        context "when 'include_labels' is specified" do
          let(:options) { { include_labels: %w[GOOD] } }
          let(:expected_issues) { [good_issue, unlabeled_issue] }

          it { is_expected.to eq(expected_issues) }
        end

        context "when an issue is closed as not planned" do
          let(:completed_issue) { { "labels" => [], "state_reason" => "completed" } }
          let(:not_planned_issue) { { "labels" => [], "state_reason" => "not_planned" } }
          let(:labeled_not_planned_issue) { { "labels" => [good_label], "state_reason" => "not_planned" } }
          let(:issues) { [completed_issue, not_planned_issue, labeled_not_planned_issue] }
          let(:expected_issues) { [completed_issue] }

          it { is_expected.to eq(expected_issues) }
        end
      end

      describe "#find_issues_to_add" do
        let(:issues) { [issue] }
        let(:tag_name) { nil }
        let(:filtered_tags) { [] }
        before { generator.instance_variable_set(:@filtered_tags, filtered_tags) }

        subject { generator.find_issues_to_add(issues, tag_name) }

        context "issue without milestone" do
          let(:issue) { { "labels" => [] } }

          it { is_expected.to be_empty }
        end

        context "milestone title not in the filtered tags" do
          let(:issue) { { "milestone" => { "title" => "a title" } } }
          let(:filtered_tags) { [{ "name" => "another name" }] }

          it { is_expected.to be_empty }
        end

        context "milestone title matches the tag name" do
          let(:tag_name) { "tag name" }
          let(:issue) { { "milestone" => { "title" => tag_name } } }
          let(:filtered_tags) { [{ "name" => tag_name }] }

          it { is_expected.to contain_exactly(issue) }
        end
      end

      describe "#remove_issues_in_milestones" do
        let(:issues) { [issue] }

        context "issue without milestone" do
          let(:issue) { { "labels" => [] } }

          it "is not filtered" do
            expect { generator.remove_issues_in_milestones(issues) }.to_not(change { issues })
          end
        end

        context "remove issues of open milestones if option is set" do
          let(:issue) { { "milestone" => { "state" => "open" } } }
          let(:options) { { issues_of_open_milestones: false } }

          it "is filtered" do
            expect { generator.remove_issues_in_milestones(issues) }.to change { issues }.to([])
          end
        end

        context "milestone in the tag list" do
          let(:milestone_name) { "milestone name" }
          let(:issue) { { "milestone" => { "title" => milestone_name } } }

          it "is filtered" do
            generator.instance_variable_set(:@filtered_tags, [{ "name" => milestone_name }])
            expect { generator.remove_issues_in_milestones(issues) }.to change { issues }.to([])
          end
        end
      end
    end
  end
end
