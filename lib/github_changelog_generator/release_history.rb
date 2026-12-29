# frozen_string_literal: true

require "set"

module GitHubChangelogGenerator
  # Tags are ordered newest first, including hidden releases. Keep one
  # assignment per commit rather than a copy of its history for every tag.
  class ReleaseHistory
    def initialize(tags, graph)
      @tags = tags
      @graph = graph
      @positions = {}
      @tips = {}
      tags.each_with_index do |tag, index|
        @positions[tag.fetch("name")] = index
        (@tips[tip(tag)] ||= []) << index
      end
    end

    def first_tag(sha)
      @first ||= index_first_tags
      @first[sha]
    end

    # Only the incremental boundary and the first release need a full
    # reachability query. Never retain a set for each rendered release.
    def commits_in(tag)
      seen = Set.new
      walk(tip(tag)) { |sha| seen.add?(sha) }
      seen
    end

    # Outside the loaded branch we only know the immediate parents from
    # a single commit response. Do not infer any further ancestry there.
    def comparison_tag(tag, parents: nil)
      position = @positions.fetch(tag.fetch("name"))
      index = if parents
                parents.filter_map { |sha| older_alias(sha, position) }.min
              else
                older_ancestor(tip(tag), position)
              end
      @tags[index]["name"] if index
    end

    private

    def tip(tag)
      tag.fetch("commit").fetch("sha")
    end

    # The oldest tag to reach a commit has already claimed all its parents.
    # A tip outside the branch proves only a direct SHA match.
    def index_first_tags
      owners = {}
      @tags.reverse_each do |tag|
        head = tip(tag)
        name = tag.fetch("name")
        walk(head) do |sha|
          next false if owners.key?(sha)

          owners[sha] = name
        end
        owners[head] ||= name
      end
      owners
    end

    def walk(head)
      stack = [head]
      until stack.empty?
        sha = stack.pop
        record = @graph[sha]
        next unless record && yield(sha)

        record[:parents].each { |parent| stack << parent[:sha] }
      end
    end

    def older_alias(sha, position)
      @tips[sha]&.bsearch { |index| index > position }
    end

    # The newest reachable tag is usually already older than the release.
    # Clock skew can put a parent after its child in date order. In that
    # case walk past it to find the newest eligible tag on every path.
    def older_ancestor(head, position)
      @newest ||= index_newest_ancestors
      seen = Set.new
      best = nil
      walk(head) do |sha|
        next false unless seen.add?(sha) && (newest = @newest[sha])

        candidate = newest > position ? newest : older_alias(sha, position)
        best = candidate if candidate && (!best || candidate < best)
        return best if best == position + 1

        newest <= position
      end
      best
    end

    # Walk from tags towards their descendants, newest first. Each branch
    # commit is indexed once, even with interleaved maintenance releases.
    def index_newest_ancestors
      children = {}
      @graph.each do |sha, record|
        record[:parents].each { |parent| (children[parent[:sha]] ||= []) << sha }
      end
      newest = {}
      @tips.each do |head, positions|
        stack = [head]
        until stack.empty?
          sha = stack.pop
          next if newest.key?(sha)

          newest[sha] = positions.first
          stack.concat(children[sha]) if children.key?(sha)
        end
      end
      newest
    end
  end
end
