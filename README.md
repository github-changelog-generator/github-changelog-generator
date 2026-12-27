<p align="center">
  <img src="images/logo.svg" width="104" height="104" alt="Git branch forming a changelog">
</p>

<h1 align="center">GitHub Changelog Generator</h1>

<p align="center">
  Generate a Markdown changelog from Git tags, merged pull requests and closed issues.
</p>

<p align="center">
  <a href="https://rubygems.org/gems/github_changelog_generator"><img alt="RubyGems version" src="https://img.shields.io/gem/v/github_changelog_generator"></a>
  <a href="https://github.com/github-changelog-generator/github-changelog-generator/actions/workflows/test.yml"><img alt="Ruby CI" src="https://github.com/github-changelog-generator/github-changelog-generator/actions/workflows/test.yml/badge.svg"></a>
</p>

[Quick start](#quick-start) · [Release notes](#release-notes) · [GitHub Actions](#github-actions) · [Configuration](#configuration) · [Large repositories](#large-repositories) · [Troubleshooting](#troubleshooting)

Each release links to its tag and comparison view. Labels group changes into sections,
milestones assign issues to releases, and pull requests credit their authors.
See [this project's changelog](CHANGELOG.md) for a complete example.

## Quick start

Install [Ruby](https://www.ruby-lang.org/en/documentation/installation/) 3.0 or later
and the [GitHub CLI](https://cli.github.com/). Run these commands in a clone of
your repository with a GitHub remote. Skip `gh auth login` if already signed in.

```sh
gem install github_changelog_generator
gh auth login
export CHANGELOG_GITHUB_TOKEN="$(gh auth token)"
github_changelog_generator --output CHANGELOG.preview.md
```

Review the preview before running `github_changelog_generator` without `--output`.
The default command writes **CHANGELOG.md** and replaces any existing content.
To preserve handwritten entries, see [Migrating from a manual changelog](#migrating-from-a-manual-changelog).

You can also specify the owner and repository explicitly.

```sh
github_changelog_generator -u OWNER -p REPO --output changes.md
```

### GitHub token

Without the GitHub CLI, supply a [personal access token](https://github.com/settings/tokens)
through the `CHANGELOG_GITHUB_TOKEN` environment variable. Give it read access to
the repository's contents, issues and pull requests. Keep tokens out of commands,
configuration files and version control.

GitHub.com [limits unauthenticated REST requests](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api)
to 60 per hour per IP address. Even a public repository can require multiple pages of results.

## Release notes

Suppose the latest tag is `v1.0.0` and you're preparing `v1.1.0`. Before creating
the new tag, use `--future-release` to name the unreleased section.

```sh
github_changelog_generator --since-tag v1.0.0 --future-release v1.1.0 --output notes.md
```

Review `notes.md`. Once you've pushed the new tag, publish the reviewed notes
with [GitHub CLI](https://cli.github.com/manual/gh_release_create).

```sh
gh release create v1.1.0 --verify-tag --title v1.1.0 --notes-file notes.md
```

For a changelog of all published releases, use `--no-unreleased`.
Use `--unreleased-only` for a preview of changes since the latest tag.

For the latest tagged release in the selected range, use `--latest` (planned for
v1.25.0). This skips Unreleased and the base file, even if the project
configuration selects `unreleased-only`. Later flags can override the shortcut.

```sh
github_changelog_generator --latest --output latest.md
```

The longer form remains available and works with v1.24.x defaults.

```sh
github_changelog_generator --last-tags 1 --no-unreleased --base "" --output latest.md
```

Use `--last-tags 3 --skip-empty-releases` to show the three most recent
nonempty tagged releases in the selected range. Hidden tags still determine
comparison links and issue boundaries. Unreleased changes, an explicit
`--future-release` and entries appended from `--base` do not count toward
the limit. These options limit output and do not reduce API requests.

## GitHub Actions

Add these permissions to a job that checks out your repository and sets up Ruby.
The generation step only needs read access.

```yaml
permissions:
  contents: read
  issues: read
  pull-requests: read
```

Append this step to the job's `steps` list. It writes a preview in the runner's
workspace for a later step to review or upload as an artifact.

```yaml
- name: Generate changelog
  env:
    CHANGELOG_GITHUB_TOKEN: ${{ github.token }}
  run: |
    gem install github_changelog_generator --version 1.24.0 --no-document
    github_changelog_generator --output CHANGELOG.preview.md
```

## Configuration

For v1.25.0, use `github_changelog_generator --help` for examples and common
options. Use `github_changelog_generator --help-all` for the full list grouped
by topic. On earlier versions, `--help` lists all options.

Put project defaults in `.github_changelog_generator` in the working directory.
Command-line options take precedence.

```ini
unreleased=false
issue-line-body=true
exclude-labels=duplicate,question,invalid,wontfix,internal
```

This example lists published releases only, includes the first line of each
description and sets the list of labels to exclude.

In v1.25.0, the configuration file also accepts `summary-label`,
`deprecated-label`, `removed-label` and `security-label`. Existing `-prefix`
names still work. Set `front-matter-json={"layout":"post"}` to convert JSON to
YAML just like the CLI option `--front-matter`. The existing configuration keys
`front-matter` and `frontmatter` keep their previous behavior, including literal JSON.

To load trusted Ruby extensions, pass `--require file1.rb,file2.rb` explicitly
or set `config.require = ["file1.rb", "file2.rb"]` in the Rake task.
A project configuration file cannot enable Ruby extensions.

To use a Markdown file as a multiline header, pass its contents as one
quoted argument in a POSIX shell. Include the title in the file.

```sh
github_changelog_generator --header-label "$(cat HEADER.md)" --output preview.md
```

### Conflicting options

The generator warns on standard error when one setting overrides another.
These combinations keep their existing behavior in scripts and configuration files.

| Setting | Ignored when this setting is active |
| --- | --- |
| `--exclude-tags` | `--exclude-tags-regex` |
| `--configure-sections` | `--add-sections` |
| `--unreleased-only` | `--no-unreleased`, `--last-tags` |
| `--no-unreleased` without `--unreleased-only` | `--future-release` |

### Dates and pull requests

- `--issue-line-date` prefixes each issue with its closing date and each PR with
  its merge date. Both use `--date-format`. Summary bodies stay as written.
- `--date-offset=-08:00` shifts displayed dates, including release headings,
  without changing release boundaries. This is a fixed offset with no daylight
  saving adjustment. Dates default to UTC.
- `--sort-prs-by-merge-date` lists PRs newest first within each section.
  Ties use the higher PR number first. Issue order stays the same.
- `--exclude-pr-authors 'octocat,dependabot[bot]'` skips PRs by those logins
  (case-insensitive). Quote the list in your shell if it contains brackets.
- `--no-issue-links` keeps the issue and PR numbers as plain text. Author,
  label and release links are separate.

### Labels and milestones

- Use `bug` and `enhancement` to group fixes and improvements.
- Assign an issue to a milestone named exactly like a tag to place it in that release.
- To include a release summary, create an issue with the summary in its body,
  label it `release-summary`, assign the matching milestone and close it.

Add a maintenance section with this line in `.github_changelog_generator`.

```ini
add-sections={"maintenance":{"prefix":"**Project maintenance**","labels":["maintenance"]}}
```

Use `configure-sections` to replace the section definitions. See the
[advanced examples](https://github.com/github-changelog-generator/github-changelog-generator/wiki/Advanced-change-log-generation-examples)
for more ways to customize the output.

### GitHub Enterprise Server

Use a token for the same host and set both the web and API URLs.

```sh
github_changelog_generator -u OWNER -p REPO \
  --github-site https://github.example.com \
  --github-api https://github.example.com/api/v3/
```

### Docker

To run the gem in a temporary Ruby container, export `CHANGELOG_GITHUB_TOKEN`
first and replace `OWNER` and `REPO`. Only the generated Markdown is redirected
to the host.

```sh
docker run --rm -e CHANGELOG_GITHUB_TOKEN ruby:3.3 \
  sh -ec '
    gem install github_changelog_generator --no-document >&2
    github_changelog_generator -u OWNER -p REPO --output /tmp/changes.md >&2
    cat /tmp/changes.md
  ' \
  > CHANGELOG.preview.md
```

### Rake task

Configure the task in your `Rakefile`:

```ruby
require 'github_changelog_generator/task'

GitHubChangelogGenerator::RakeTask.new :changelog do |config|
  config.user = 'username'
  config.project = 'project-name'
  config.since_tag = '0.1.14'
  config.future_release = '0.2.0'
end
```

The task reads `.github_changelog_generator` from the working directory.
Settings in the Rakefile take precedence, including explicit `false` values.
Set `config.config_file = "release.conf"` to select another file or
`config.config_file = false` to skip file loading.

## Migrating from a manual changelog

Save the existing entries as a UTF-8 file named `HISTORY.md`. The generator
automatically appends that file after the new entries. For files that are
not valid UTF-8, it tries Ruby's default external encoding and converts the
notes to UTF-8. Use `--base` to select another file.
Use `--no-base` (planned for v1.25.0) or `--base ""` to skip it.
For example, if the last handwritten release was `v1.0.0`, run

```sh
github_changelog_generator --since-tag v1.0.0 --base HISTORY.md --output CHANGELOG.preview.md
```

## Large repositories

### Incremental generation

To generate only the entries after a release and reduce GitHub API requests, run

```sh
github_changelog_generator --since-tag v1.19.1 --incremental --output changes.md
```

To keep older entries, use `--base HISTORY.md` with the latest published release
at the top. The generator can infer the starting tag from that heading.
Without a starting tag, it fetches the usual event history.

`--incremental` skips event lookups for issues last updated before the tag.
For pull requests, it also checks that the tag contains the merge commit.
Items assigned to a milestone in the selected range are retained when milestone
filtering is enabled. The generator still loads tags, commits and closed item lists.

The optimization assumes that closing commits are dated no later than the
issue's last update. Use the default `--no-incremental` for repositories with
future-dated closing commits.

### Commit cache

Pass `--commit-cache .changelog-commits` to reuse individual full-SHA commit
lookups between runs. The cache keeps responses for up to 24 hours and scopes
them to the API endpoint, repository and credentials. Use a private directory
for cache data from private repositories. Commit lists are refreshed because
branch history can change. The commit cache can be used with or without HTTP caching.

## Troubleshooting

### Why does listing tags return HTTP 404?

If you see `Cannot list tags for owner/project (HTTP 404)`, check the repository
name and owner. For a private repository, verify that the token's account can
open the repository and that the token grants access to its contents.

### Issues converted to discussions

**Available since v1.23.0.**

Use `--exclude-converted-issues` to check closed issues against the repository's
Discussions. Some older conversions appear as completed issues in the GitHub API.
The filter is off by default. When enabled, it skips an issue only if it is
the sole match for a discussion by author ID, creation timestamp and either
an identical title or an identical nonempty body. This is a heuristic. Editing
both fields can prevent a match. The option requires read access to Discussions
and adds one request per page of discussions.

## Contributing

See the [contribution guide](CONTRIBUTING.md) to run tests or submit a change.
[Report a bug or request a feature](https://github.com/github-changelog-generator/github-changelog-generator/issues/new/choose)
with the gem version, a redacted command and the expected output.
For vulnerabilities, follow the [security policy](SECURITY.md).

## License

[MIT](LICENSE)
