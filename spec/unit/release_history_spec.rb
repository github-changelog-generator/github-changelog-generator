# frozen_string_literal: true

require "github_changelog_generator/release_history"

RSpec.describe GitHubChangelogGenerator::ReleaseHistory do
  def tag(name, sha)
    { "name" => name, "commit" => { "sha" => sha } }
  end

  def commit(*parents)
    { parents: parents.map { |sha| { sha: sha } } }
  end

  it "keeps exact tag membership distinct from the first release of a shared commit" do
    graph = { "root" => commit, "left" => commit("root"), "right" => commit("root"), "merge" => commit("left", "right") }
    tags = [tag("v3", "merge"), tag("v2", "right"), tag("v1", "left")]
    history = described_class.new(tags, graph)

    expect(history.first_tag("root")).to eq("v1")
    expect(history.first_tag("right")).to eq("v2")
    expect(history.commits_in(tags[1])).to contain_exactly("right", "root")
    expect(history.comparison_tag(tags[0])).to eq("v2")
    expect(history.comparison_tag(tags[1])).to be_nil
  end

  it "looks through a newer parent and chooses the latest eligible ancestor across paths" do
    graph = { "a" => commit, "b" => commit("a"), "c" => commit("b"), "d" => commit("a"), "e" => commit("d", "c") }
    tags = [tag("future", "c"), tag("now", "e"), tag("unrelated", "x"), tag("last", "b"), tag("early", "d"), tag("first", "a")]
    history = described_class.new(tags, graph)

    expect(history.comparison_tag(tags[1])).to eq("last")
    expect(history.first_tag("c")).to eq("now")
    expect(history.first_tag("b")).to eq("last")
  end

  it "orders aliases consistently without attributing off-branch parents to a release" do
    tags = [tag("external", "other"), tag("v1", "same"), tag("1", "same")]
    history = described_class.new(tags, "same" => commit("root"), "root" => commit)

    expect(history.comparison_tag(tags.first, parents: ["same"])).to eq("v1")
    expect(history.comparison_tag(tags.first, parents: ["gap"])).to be_nil
    expect(history.comparison_tag(tags[1])).to eq("1")
    expect(history.first_tag("root")).to eq("1")
    expect(history.first_tag("other")).to eq("external")
    expect(history.first_tag("gap")).to be_nil
    expect(history.commits_in(tags.first)).to be_empty
  end

  it "handles a long history without recursion or changing the tag records" do
    graph = { "0" => commit }
    1.upto(10_000) { |i| graph[i.to_s] = commit((i - 1).to_s) }
    tags = [tag("last", "10000").freeze, tag("first", "1").freeze].freeze
    history = described_class.new(tags, graph)

    expect(history.first_tag("2")).to eq("last")
    expect(history.first_tag("0")).to eq("first")
    expect(history.comparison_tag(tags.first)).to eq("first")
    expect(history.commits_in(tags.first).size).to eq(10_001)
  end

  it "matches explicit ancestor sets on branched histories with arbitrary tag order" do
    random = Random.new(20_261_230)
    12.times do
      graph = {}
      ancestors = {}
      40.times do |id|
        parents = graph.keys.sample(random.rand(1..3), random: random)
        graph[id] = commit(*parents)
        ancestors[id] = parents.reduce(Set[id]) { |set, parent| set | ancestors.fetch(parent) }
      end
      tags = Array.new(24) { |i| tag("tag-#{i}", random.rand(graph.size)) }
      history = described_class.new(tags, graph)
      tags.each_with_index do |release, i|
        reachable = ancestors.fetch(release.dig("commit", "sha"))
        expected = tags.drop(i + 1).find { |candidate| reachable.include?(candidate.dig("commit", "sha")) }
        expect(history.comparison_tag(release)).to eq(expected&.fetch("name"))
        expect(history.commits_in(release)).to eq(reachable)
      end
      graph.each_key do |id|
        first = tags.reverse_each.find { |release| ancestors.fetch(release.dig("commit", "sha")).include?(id) }
        expect(history.first_tag(id)).to eq(first&.fetch("name"))
      end
    end
  end
end
