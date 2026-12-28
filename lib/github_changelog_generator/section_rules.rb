# frozen_string_literal: true

module GitHubChangelogGenerator
  # Ordered by matching priority. A project can patch an entry, append new
  # rules or start from an empty set without introducing a second option.
  module SectionRules
    DEFAULTS = {
      "summary" => { "prefix" => "", "labels" => ["Release summary", "release-summary", "Summary", "summary"], "body_only" => true },
      "breaking" => { "prefix" => "**Breaking changes:**", "labels" => ["backwards-incompatible", "Backwards incompatible", "breaking"] },
      "enhancements" => { "prefix" => "**Implemented enhancements:**", "labels" => ["enhancement", "Enhancement", "Type: Enhancement"] },
      "bugs" => { "prefix" => "**Fixed bugs:**", "labels" => ["bug", "Bug", "Type: Bug"] },
      "deprecated" => { "prefix" => "**Deprecated:**", "labels" => ["deprecated", "Deprecated", "Type: Deprecated"] },
      "removed" => { "prefix" => "**Removed:**", "labels" => ["removed", "Removed", "Type: Removed"] },
      "security" => { "prefix" => "**Security fixes:**", "labels" => ["security", "Security", "Type: Security"] }
    }.freeze
    FALLBACKS = { "issues" => "**Closed issues:**", "merged" => "**Merged pull requests:**" }.freeze

    def self.definitions(rules)
      defaults = rules.fetch("defaults", true) ? DEFAULTS : {}
      additions = rules.except("defaults", *FALLBACKS.keys)
      defaults.merge(additions) { |_name, original, changes| original.merge(changes) }
    end
  end
end
