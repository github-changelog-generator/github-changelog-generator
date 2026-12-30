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

[Quick start](#quick-start) · [Selecting releases](#selecting-releases) · [Configuration](#configuration) · [Manual](man/git-generate-changelog.md) · [Migrating from 1.25.0](MIGRATING.md)

## Quick start

**Release candidate 2.0.0.rc2.** For the stable 1.25.0 interface see the
[previous README](https://github.com/github-changelog-generator/github-changelog-generator/blob/v1.25.0/README.md).

Use Ruby 3.0 or later in an isolated Ruby environment. Download the gem from
the [GitHub prerelease](https://github.com/github-changelog-generator/github-changelog-generator/releases/tag/v2.0.0.rc2)
and verify its checksum, or build it from this checkout with
`gem build github_changelog_generator.gemspec`. Run the following in the
directory containing the gem.

```sh
gem install ./github_changelog_generator-2.0.0.rc2.gem --no-document
github_changelog_generator --version
```

In the repository you want to document, run the following. If you already
use the GitHub CLI, you can reuse its token for the same GitHub host.

```sh
export CHANGELOG_GITHUB_TOKEN="$(gh auth token)"
github_changelog_generator --latest
github_changelog_generator --all --pending -o CHANGELOG.preview.md
```

Both `github_changelog_generator` and `git-generate-changelog` work.
Git users can also run `git generate-changelog`. The generator reads your
GitHub remote, or you can set `--repo OWNER/REPO`. Review project settings
before using a token. Use `--no-config` to ignore the project file.

**Markdown goes to stdout by default.** Warnings and progress go to stderr.
Use `-o FILE` to replace a file only when generation succeeds. Avoid shell
redirection to an existing changelog, as the shell truncates it before launch.
You can use `-o -` to request stdout explicitly. Choose a regular file
separate from the history, configuration and CA bundle. Output symlinks
are rejected.

If the output changes during generation, review the file and retry. To replace
an existing file, the generator locks that file, checks for changes and
renames the completed temporary file into place. The operating system releases
the lock even if the process is killed. Creating a new file requires hard
link support so that a concurrent writer cannot overwrite the first result.
Avoid editing the file during generation. Other programs may ignore the lock
and write between the final check and the rename.

## Selecting releases

A release is a Git tag on GitHub. The generator does not publish anything.
With no project settings, choose one of these commands.

| Goal | Command |
| --- | --- |
| All tagged releases | `git generate-changelog` |
| All releases plus pending changes | `git generate-changelog --all --pending` |
| Latest release | `git generate-changelog --latest` |
| Latest three releases | `git generate-changelog --latest 3` |
| Exactly one tag | `git generate-changelog --tag v2` |
| Include both endpoints | `git generate-changelog --from v1 --through v3` |
| Exclude both endpoints | `git generate-changelog --after v1 --before v3` |
| After v1 up to and including v3 | `git generate-changelog --after v1 --through v3` |
| Unreleased changes only | `git generate-changelog --pending` |
| Draft notes before tagging v4 | `git generate-changelog --next v4 -o notes.md` |
| Full history with a named draft | `git generate-changelog --all --next v4 -o CHANGELOG.md` |

Choose `--all`, `--latest [N]`, `--tag TAG` or a range. Omit either end
of a range to leave it open. Add `--pending` or `--next TAG` to any tagged
selection. Used alone, either one shows only pending changes.
This also works before the first tag. Empty pending
entries are omitted. A named draft is dated even if empty and links to HEAD
or the requested branch. Once the tag exists, switch to `--tag`.

Use `github_changelog_generator --help` for one screen of examples. Run
the executable directly for topic help. Git can intercept `--help` after
a subcommand and try to open a system manual instead.

```sh
github_changelog_generator --help releases
github_changelog_generator --help items
github_changelog_generator --help all
man "$(gem contents github_changelog_generator | grep '/git-generate-changelog[.]1$')"
```

### What belongs to a tag?

Tags sort by the tagged commit's committer timestamp, newest first.
Ties use descending tag names. Names are exact strings, including `0` and `1`.
For issues the time window is **after the previous tag, through this tag**.
Pending issues start after the newest repository tag, even when it is hidden.
PRs use the oldest tag known to contain their merge commit. A direct match
with a tag's commit counts even outside the loaded branch. A merge found
only on the selected branch goes into pending changes.
Closed milestones with matching names can override assignment.

`--branch` loads one branch's history (the repository default if omitted).
All tags remain eligible. For a maintenance series, select that branch and
filter the displayed tag names. The generator cannot infer every merge on
other branches or identify cherry-picks by their commit messages.
Tagged comparisons use the newest known earlier tagged ancestor, or an
eligible starting commit for the first tag. A comparison without a known
base is omitted. Pending comparisons start at the newest tag on the loaded
branch, falling back to its oldest loaded commit. These links do not change
issue windows.

```sh
git generate-changelog --latest 3 --match-tags '^v' --ignore-tags 'rc|beta'
git generate-changelog --tag v2 --include-labels bug --unlabeled none
git generate-changelog --branch stable --after v1
```

- `--match-tags` and `--ignore-tags` are Ruby regular expressions applied
  to tag names. Exclusion wins. Hidden tags still bound comparisons, date
  windows, milestones and PRs. Hiding an RC does not roll its items into the
  next release.
- `--latest N` counts matching tags. `--skip-empty` then removes empty
  entries without adding older releases. A missing tag, empty range or
  completely empty result fails and leaves the output file intact.
- `--include-labels` and `--exclude-labels` operate on GitHub issues and PRs.
  Choose `--items prs` to keep merged PRs and release summaries.
- If a required GitHub request fails, generation stops. A missing closing
  event or a 404 for its referenced commit falls back to the issue's close
  time. A PR with no confirmed tag, branch or rebase match can be omitted
  with a warning. Review warnings before publishing your notes.

### Keeping older notes

The generator reads `HISTORY.md` only when asked. No heading sets a boundary.
For notes that already cover v1, specify that boundary separately.

```sh
git generate-changelog --after v1 --history HISTORY.md -o preview.md
```

Use a separate UTF-8 history file. A matching generated header, preamble and
credit are stripped from the old wrapper. Other content is preserved, including
duplicate release headings if you select tags already present in your notes.

## Configuration

`.github_changelog_generator` in the working directory supplies defaults.
Use `--config FILE` for another file or `--no-config` to bypass it.
Use long names without `--`. Write one setting per line, without shell quotes.

```ini
repo=owner/project
latest=3
exclude-labels=duplicate,question,invalid,wontfix
issue-links=true
sections={"bugs":{"prefix":"**Repairs:**"},"docs":{"prefix":"**Docs:**","labels":["docs"]}}
```

CLI or Rake settings override the file. The file overrides built-in defaults.
A new tagged or pending selection replaces the **entire** selection from the
file. For example, `--pending` above means pending only. Use `--all --pending`
to include all matching tags. Repeat both range bounds when overriding a range.
Filters, history and formatting are independent. When a file supplies tag
filters, use `--no-config` for a pending-only command. Lists and JSON objects
replace whole values. Duplicate keys or competing modes are errors.

Set `github-api`, `github-site`, `ssl-ca-file`, `commit-cache` and `history`
directly on the command line, in Rake or in a file you reviewed and selected
with `--config FILE`. The automatically discovered file rejects these keys.
Only the CLI and Rake can choose the output or configuration file.

The `sections` object can edit built-in groups or add new ones. Set
`"defaults":false` to replace the built-in rules. The first matching rule
wins. Issues and merged PRs matching the `summary` rule remain eligible in
every `--items` mode. Label and author filters still apply. See
[the manual](man/git-generate-changelog.md) for label defaults, milestones,
formatting and all option types.

### Rake task

```ruby
require "github_changelog_generator/task"

GitHubChangelogGenerator::RakeTask.new :changelog do |task|
  task.repo = "owner/project"
  task.latest = 3
  task.pending = true
  task.exclude_pr_authors = ["dependabot[bot]"]
  task.output = "preview.md"
end
```

Set `task.config = "release.conf"` or `task.no_config = true` to choose
how to read the project file. Rake uses the same checks and output defaults.

### Ruby API

Use a fresh generator for each run. To get a Markdown string in memory,
pass the parsed options to `Generator`.

```ruby
require "github_changelog_generator"

args = %w[--no-config --repo owner/project --latest]
options = GitHubChangelogGenerator::Parser.parse_options(args)
markdown = GitHubChangelogGenerator::Generator.new(options).compound_changelog
```

For CLI-style output, call `GitHubChangelogGenerator::ChangelogGenerator.new(args).run`.
Rescue `GitHubChangelogGenerator::ParserError` and
`GitHubChangelogGenerator::ChangelogGeneratorError` for input and generation
failures. Help and version are executable commands. Internal option hashes,
fetchers and renderer objects may change.

## GitHub Actions

To test this branch after checkout and Ruby setup, use the bundled executable.

```yaml
- name: Preview changes
  env:
    CHANGELOG_GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
  run: bundle exec github_changelog_generator --all --pending -o CHANGELOG.preview.md
```

### GitHub Enterprise Server

Use a token for the target host and specify both HTTPS URLs. Omit credentials,
query strings and fragments from the URLs. For a private CA, pass
`--ssl-ca-file PATH` or set `SSL_CA_FILE`.

```sh
github_changelog_generator --repo OWNER/REPO \
  --github-site https://github.example.com \
  --github-api https://github.example.com/api/v3/
```

## Large repositories

The generator reads the selected branch in batches and indexes its commits
once. `--latest` limits the output. Older tags and commits are still needed
to assign changes to the right release. A closed milestone with a matching
tag already determines an issue's release, so the generator skips that
issue's event lookup. The displayed date still comes from the issue's
close time.

### Incremental generation

To generate only the entries after a release with fewer GitHub API requests, run

```sh
github_changelog_generator --after v1.19.1 --incremental --output changes.md
```

To keep older entries, pass `--history HISTORY.md` separately.

`--incremental` skips event lookups for issues last updated before the tag.
For pull requests, it also checks that the tag contains the merge commit.
Items assigned to a milestone that matches a tag are retained when milestone
filtering is enabled. The generator still loads tags, commits and closed item lists.

The optimization assumes that closing commits are dated no later than the
issue's last update. Use the default `--no-incremental` for repositories with
future-dated closing commits.

### Commit cache

Pass `--commit-cache "$HOME/.cache/changelog-commits"` to reuse individual full-SHA commit
lookups between runs. The cache keeps responses for up to 24 hours and scopes
them to the API endpoint, repository and credentials. Use a private directory
for cache data from private repositories. Commit lists are refreshed because
branch history can change. Disk caching is off by default.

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
