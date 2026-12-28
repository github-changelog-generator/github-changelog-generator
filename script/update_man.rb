# frozen_string_literal: true

require "open3"
require "date"
require_relative "../lib/github_changelog_generator/settings"

# Ronn emits a month-only date and joins paragraphs into very long lines.
# Give mandoc a complete date and wrap only fill-mode prose.
def normalize_roff(output, date)
  literal = false
  output.lines.map do |line|
    literal = true if line.start_with?(".nf")
    literal = false if line.start_with?(".fi")
    if line.start_with?(".TH ")
      line.sub(/^(\.TH "[^"]+" "1") "[^"]+"/) { %(#{Regexp.last_match(1)} "#{date}") }
    elsif literal || line.start_with?(".")
      line
    else
      line.gsub(/(.{1,78})(?: +|\n)/) { "#{Regexp.last_match(1)}\n" }
    end
  end.join
end

date = Date.iso8601(ARGV.fetch(0) { Time.now.utc.strftime("%F") })
base = File.expand_path("../man/git-generate-changelog", __dir__)
reference = GitHubChangelogGenerator::Settings::TOPICS.map do |name, definitions|
  entries = definitions.map { |option| "* `#{option.syntax}`:\n  #{option.description}" }
  ["### #{name.capitalize}", *entries].join("\n\n")
end.join("\n\n")

source = File.read("#{base}.md")
source.sub!(/^## OPTIONS\n.*?(?=^## CONFIGURATION\n)/m) { "## OPTIONS\n\n#{reference}\n\n" } || abort("Missing manual section markers")
File.write("#{base}.md", source)
{ "roff" => %w[1], "html" => %w[1.html html] }.each do |format, extensions|
  output, status = Open3.capture2("ronn", "--date=#{date}", "--pipe", "--#{format}", "#{base}.md")
  abort("ronn failed to render #{format}") unless status.success?

  output = normalize_roff(output, date) if format == "roff"
  extensions.each { |extension| File.write("#{base}.#{extension}", output) }
end
