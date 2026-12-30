# frozen_string_literal: true

lib = File.expand_path("lib", __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
require "github_changelog_generator/version"

Gem::Specification.new do |spec|
  spec.name               = "github_changelog_generator"
  spec.version            = GitHubChangelogGenerator::VERSION

  spec.required_ruby_version = ">= 3.0"
  spec.authors = ["Petr Korolev", "Olle Jonsson", "Marco Ferrari"]
  spec.email = "sky4winder+github_changelog_generator@gmail.com"

  spec.summary = "Generate a Markdown changelog from GitHub tags, issues and merged pull requests."
  spec.description = "Select releases, group changes by label and preserve existing notes from the command line, Ruby or Rake."
  spec.homepage = "https://github.com/github-changelog-generator/github-changelog-generator"
  spec.license = "MIT"

  spec.executables = %w[git-generate-changelog github_changelog_generator]
  spec.files = Dir["lib/**/*.rb"] + %w[
    LICENSE README.md MIGRATING.md CONTRIBUTING.md SECURITY.md images/logo.svg
    lib/github_changelog_generator/ssl_certs/cacert.pem
    man/git-generate-changelog.1 man/git-generate-changelog.1.html
    man/git-generate-changelog.html man/git-generate-changelog.md
  ]
  spec.require_paths = ["lib"]

  spec.add_runtime_dependency("activesupport")
  spec.add_runtime_dependency("async", ">= 1.25.0")
  spec.add_runtime_dependency("async-http-faraday")
  spec.add_runtime_dependency("benchmark")
  spec.add_runtime_dependency("octokit", [">= 4.25.1", "< 11"])
  spec.add_runtime_dependency "rainbow", ">= 2.2.1"
  spec.add_runtime_dependency "rake", ">= 10.0"
end
