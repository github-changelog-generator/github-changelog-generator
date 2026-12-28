# frozen_string_literal: true

require_relative "settings"

module GitHubChangelogGenerator
  module Help
    USAGE = "Usage: github_changelog_generator [options]"
    SHORT = <<~HELP
      #{USAGE}
      Reads the Git remote and .github_changelog_generator. Prints Markdown.
      Set CHANGELOG_GITHUB_TOKEN for authentication.

      Examples
        github_changelog_generator                       # all tagged releases
        github_changelog_generator --latest              # newest tag
        github_changelog_generator --latest 3            # newest three
        github_changelog_generator --tag v2              # one exact tag
        github_changelog_generator --from v1 --through v3
        github_changelog_generator --after v1 --before v4
        github_changelog_generator --latest 3 --ignore-tags 'rc|beta'
        github_changelog_generator --pending             # Unreleased only
        github_changelog_generator --next v4             # draft the next release
        github_changelog_generator --all --pending -o CHANGELOG.md

      -r, --repo OWNER/REPO    Override the Git remote
      -o, --output FILE        Replace FILE on success (default: stdout)
      -h, --help [TOPIC]       releases, files, items, format, fetch or all
      -v, --version            Print version
    HELP

    RELEASES = <<~HELP
      Choose --all, --latest [N], --tag TAG or a range. Combine at most
      one lower bound (--from/--after) and one upper (--through/--before).
      --pending or --next alone selects no tags. Add either to a tagged
      selection to prepend pending changes. Pending issues start after the
      newest repository tag. Untagged merges use the selected branch.
      Filters affect display only. Issue windows are (previous tag, tag].
    HELP

    def self.render(topic = nil)
      return SHORT unless topic
      raise ParserError, "Unknown help topic. Try --help releases or --help all." unless topic == "all" || Settings::TOPICS.key?(topic)

      lines = [USAGE, "Use --help for examples. LIST values are comma-separated."]
      lines << "Set endpoints, CA, commit cache and history via CLI, Rake or --config." if %w[all files fetch].include?(topic)
      topics = topic == "all" ? Settings::TOPICS : Settings::TOPICS.slice(topic)
      topics.each do |name, options|
        lines << "" << name.capitalize
        lines << RELEASES if name == "releases"
        lines.concat(options.map { |option| format_option(option) })
      end
      lines << "" << "Commands" << "  -h, --help [TOPIC]                 Examples or help by topic" << "  -v, --version                      Print version" if topic == "all"
      lines.push("").join("\n")
    end

    def self.format_option(option)
      description = option.description.scan(/.{1,42}(?:\s+|$)/).map(&:rstrip)
      indent = "\n#{' ' * 36}"
      "  #{option.syntax.ljust(33)} #{description.join(indent)}"
    end
  end
end
