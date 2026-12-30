# Migrating from 1.25.0 to 2.0.0

Start with `github_changelog_generator --no-config --latest` in a GitHub
checkout. Migrate the project file, Rakefile and CI together. Compare output
in separate files before replacing an existing changelog. Use Ruby 3.0 or
later and Octokit >= 4.25.1 and < 11. Update older dependency locks before
testing the 2.0.0.rc2 prerelease.

## Commands

| 1.25.0 | 2.0.0 |
| --- | --- |
| No arguments (pending, tags, automatic base, write to disk) | `--all --pending -o CHANGELOG.md`. If HISTORY.md covers v1, use `--after v1 --pending --history HISTORY.md -o CHANGELOG.md` instead. |
| `--latest` | `--latest` prints the newest matching release. Add `-o latest.md` to write it. |
| `--last-tags 3 --no-unreleased --no-base` | `--latest 3` |
| `--last-tags 3` | `--latest 3 --pending` |
| A regex workaround to isolate v2 | `--tag v2` |
| `--since-tag v1 --due-tag v4 --no-unreleased` | `--after v1 --before v4` |
| `--unreleased-only --no-base` | `--pending` |
| `--future-release v4 --unreleased-only` | `--next v4` |
| `--future-release v4` | `--all --next v4` |

A selection contains at most one of `--all`, `--latest [N]`, `--tag TAG`
and a range. Add `--pending` or `--next TAG` if desired. Either one on its
own selects no tagged releases. No selection means all tags. Argument order
cannot resolve a conflict. Duplicates, conflicting switches, missing or
unexpected arguments, and abbreviated long names fail.

If v1 is already the newest tag, use `--pending --history HISTORY.md -o CHANGELOG.md`
to append the old notes after pending changes. An empty range is an error.

## Repository, files and execution

| 1.25.0 | 2.0.0 |
| --- | --- |
| `-u`, `--user` and `-p`, `--project` | `-r OWNER/REPO` or `--repo OWNER/REPO`. Omit for Git remote detection. Partial overrides are gone. |
| `-t`, `--token`, file or Rake `token` | Set `CHANGELOG_GITHUB_TOKEN` in the environment. Never pass the value on the command line. |
| `-o`, `--output FILE`, file `output` | Same CLI spelling, or `task.output`. File settings cannot choose a write target. Default is stdout. |
| `--output ""` | `-o -` or omit output. An empty path is an error. |
| `-b`, `--base FILE` | `--history FILE` only appends notes. Specify any lower bound separately. Input must exist and differ from output. |
| `--no-base` or `--base ""` | Omit history. Remove the file setting or use `--no-config` if necessary. |
| `--config-file FILE`, `config_file` | `--config FILE`, `task.config`. Missing explicit files fail. |
| `config_file = false` or a deliberately missing path | `--no-config`, `task.no_config = true` |
| `--require`, Rake `require=` | Use Ruby `require` directly in a trusted Rakefile. Project files cannot load code. |
| `--[no-]verbose` | Same spellings. Off by default, progress only on stderr, no settings dump. |
| `-h`, `--help`, `--help-all` | `--help`, `--help releases`, `--help files`, `--help items`, `--help format`, `--help fetch` or `--help all`. Run help and version separately. |
| `-v`, `--version` | Unchanged. |

Choose a regular output file separate from the history, active configuration
and CA bundle. Symbolic links as output and hard links to inputs are rejected.
Generation writes a temporary file in the destination directory and replaces
the target only on success. If another process edits the file during
generation, review the changes and retry. The generator locks an existing
output file for the final check and replacement. The operating system releases
the lock when a writer exits. Creating a new output requires hard link support
in the destination directory. See [output handling](README.md#quick-start).
Use `-o` to protect existing files from shell redirection.

Required GitHub request failures and incomplete pages stop generation. A missing
closing event or a 404 on its referenced commit still allows the issue's
close time as a fallback.

## Selection and filtering

| 1.25.0 | 2.0.0 |
| --- | --- |
| `--since-tag A` | `--after A` excludes A. Use `--from A` to include it. |
| `--due-tag B` | `--before B` excludes B. Use `--through B` to include it. |
| Internal `between_tags` | Use explicit endpoints such as `after=A` and `through=B`. The internal key is rejected. |
| `--last-tags N`, `--l`, `--la` | `--latest N` requires a positive count. With no number `--latest` means one. |
| `--[no-]skip-empty-releases` | `--[no-]skip-empty`. Limit to N matching tags **before** hiding empty entries. No backfill. |
| `--unreleased`, `--no-unreleased` | Add `--pending` to an explicit selection, or omit it. For all tagged releases alone use `--all`. |
| `--unreleased-only` | `--pending` alone. An empty result fails instead of writing a wrapper. |
| `--future-release TAG` | `--next TAG`. Add a tagged selection to include older releases. The name must be new. Links use HEAD or the requested branch. |
| `--unreleased-label TEXT` | Unreleased has a fixed title. Use `--next TAG` for a dated draft. Free-form pending titles were removed. |
| `--include-tags-regex REGEX` | `--match-tags REGEX` |
| `--exclude-tags-regex REGEX` | `--ignore-tags REGEX` |
| `--exclude-tags v1,v2` | `--ignore-tags '^(v1\|v2)$'`. Escape regex characters in literal names, e.g. `'^v1[.]0$'`. Combine exclusions in one expression. |
| `--release-branch BRANCH` | `--branch BRANCH` loads commit history for matching PRs and sets the pending comparison target. All tags remain eligible. |
| `--since-commit DATETIME` | Removed. Truncating the commit graph could change PR attribution. For fewer event requests use `--after TAG --incremental`. |
| `--[no-]incremental` | Enabling it now requires `--after TAG`. History files never imply a cutoff. |

Range endpoints use the commit's committer timestamp, with descending tag
names on ties. For example, if `v1.13.2` and `1.13.2` point to the same
commit, `v1.13.2` is displayed first. The earlier release in that order,
`1.13.2`, owns the shared issue window and any PRs that first shipped
there. This can move entries between aliases compared with 1.25.0.

Missing endpoints, reversed or empty ranges and filters matching nothing fail.
Use `--pending` alone when the last published tag is already the newest.
The regexes change which headings are shown. They never change release
boundaries. If a hidden prerelease shipped a PR, that PR stays with the
prerelease. Pending issues start after the newest repository tag.
These rules also apply when just one tag survives a filter.

PRs use the oldest confirmed tag, including a direct match between a merge
SHA and a tag outside the selected branch. The generator loads a single
branch's commit graph. Choose `--branch` explicitly for maintenance releases.
An untagged merge on that branch can appear in pending changes. A PR with
no confirmed match can be omitted with a warning.

Tagged comparisons skip unrelated releases and can be omitted if the loaded
history gives no evidence for a base. Pending comparisons use the newest
reachable tag or the oldest loaded commit. Issue windows remain chronological.
Refs and label names are URL-escaped in generated links.

## Issues, pull requests and authors

| 1.25.0 | 2.0.0 |
| --- | --- |
| `--[no-]issues`, `--[no-]pull-requests`, `pulls` | `--items all` (default), `issues`, `prs` or `summaries`. `--no-issues` maps to `--items prs`. Turning both off maps to `--items summaries`. Release summaries remain eligible. |
| `--[no-]issues-wo-labels`, `--[no-]pr-wo-labels`, `add_issues_wo_labels`, `add_pr_wo_labels` | `--unlabeled all`, `issues`, `prs` or `none` indicates which unlabeled items to keep. |
| `--[no-]filter-by-milestone`, `filter_issues_by_milestone`, `--[no-]issues-of-open-milestones` | `--milestones match` for closed-title matching, `closed` to also drop open items, `ignore` to disable matching. Open milestones no longer duplicate entries. |
| `--author`, `--no-author` | `--authors links` (default) or `--authors none` |
| `--usernames-as-github-logins` | `--authors logins` |
| `--contributors-on-own-line` | `--authors links-below` or `--authors logins-below` |
| `--include-labels`, `--exclude-labels`, `--exclude-pr-authors`, `--[no-]exclude-converted-issues` | Same names. LIST items are trimmed. Use an empty list to clear label exclusions. |

## Sections and Markdown

Use one `--sections` JSON object. Put heading text under `prefix` and
GitHub label names under `labels`. Existing names are edited in place,
new names append in object order, and the first matching rule wins.

The winning `summary` rule keeps both issues and merged PRs in every item
mode, subject to filters. `body_only` controls formatting independently.
The built-in rules still recognize `Type: Enhancement`, `Type: Bug`,
`Type: Deprecated`, `Type: Removed` and `Type: Security`.

| 1.25.0 | 2.0.0 section name or option |
| --- | --- |
| `--add-sections JSON` | `--sections JSON` |
| `--configure-sections JSON` | `--sections` with `"defaults":false` in the object. Specify `"body_only":true` on a replacement summary. |
| `--summary-label`, `--summary-labels` | `summary` |
| `--breaking-label`, `--breaking-labels` | `breaking` |
| `--enhancement-label`, `--enhancement-labels` | `enhancements` |
| `--bugs-label`, `--bug-labels` | `bugs` |
| `--deprecated-label`, `--deprecated-labels` | `deprecated` |
| `--removed-label`, `--removed-labels` | `removed` |
| `--security-label`, `--security-labels` | `security` |
| `--issues-label`, `--pr-label` | `issues` and `merged` accept `prefix` only. |
| `--header-label TEXT` | `--header TEXT`, including an empty string to hide it |
| CLI `--front-matter JSON`, file `front-matter-json` | `--front-matter-json JSON` for a JSON object converted to YAML |
| Literal file `front-matter`, `front_matter`, `frontmatter` | `--preamble TEXT` or `preamble=TEXT`. Cannot be combined with JSON front matter. |
| `-f`, `--date-format`, `--date-offset` | Use the long names. Display offsets never shift issue windows. |
| `--simple-list`, `--[no-]compare-link`, `--release-url` | Same names. Simple list now has a negative form. URL requires one `%s` placeholder. |
| `--[no-]issue-links`, `--[no-]issue-line-date`, `--[no-]issue-line-body`, `--issue-line-labels`, `--[no-]sort-prs-by-merge-date` | Same names. |

Old file and Rake keys `summary_prefix`, `breaking_prefix`, `enhancement_prefix`,
`bug_prefix`, `deprecated_prefix`, `removed_prefix`, `security_prefix`,
`issue_prefix` and `merge_prefix` map to the same section names in the table.

```sh
git generate-changelog --sections '{"bugs":{"prefix":"Fixes","labels":["bug","fix"]}}'
git generate-changelog --sections '{"defaults":false,"docs":{"prefix":"Docs","labels":["docs"]}}'
```

## Fetching and caching

| 1.25.0 | 2.0.0 |
| --- | --- |
| `--cache-log FILE` | Removed. Use `--verbose` to see progress on stderr. |
| `--max-issues N` | Same page-based cap. N must be positive. It can produce an incomplete changelog. |
| `--[no-]http-cache`, `--cache-file DIR` | Removed. Delete these settings. |
| `--commit-cache DIR` | Optional full-SHA lookups for up to 24 hours. Choose a private directory. Disk caching is off by default. |
| `--github-site`, `--github-api`, `--ssl-ca-file` | Both URLs require HTTPS without credentials, queries or fragments. Use `github_api` instead of `github_endpoint` in Rake. An explicit CA file overrides `SSL_CA_FILE`. |

Move `github-api`, `github-site`, `ssl-ca-file`, `commit-cache` and `history` out
of the automatic project file. Supply them on the command line, in Rake or
in a reviewed file chosen with `--config FILE` or `task.config`. Even explicit
files cannot set `output`, `config` or `no-config`.

Ruby integrations can use [the Ruby API](README.md#ruby-api). Create a
generator per run. Handle `ParserError` and `ChangelogGeneratorError` in the
`GitHubChangelogGenerator` namespace. Only the CLI exits on expected errors.
The client manages its own pagination and uses `CHANGELOG_GITHUB_TOKEN` for
authentication independently of global Octokit settings.

## File and Rake syntax

For every row, use the new long name without `--` in the file and snake_case
in Rake. Use `true` or `false` for booleans. Standalone selectors such as
`pending` accept `true` or omission. Use `latest=1` for one release.
String fields preserve `0`, `1`, `true` and `false` as text. Delete disabled
JSON options such as `add-sections=false`. Lists replace previous lists.
Rake also accepts arrays and hashes.

CLI and Rake each override the project file. They never parse each other's
arguments. A selection replaces the entire lower-priority selection, so
repeat both bounds. Other options remain independent. To ignore the file
altogether pass `--no-config`. Untouched historical abbreviations, bundled
short options and positional arguments are unsupported.

```ini
repo=owner/project
after=v1
through=v4
pending=true
sections={"bugs":{"prefix":"Fixes"}}
```

```ruby
require "github_changelog_generator/task"

GitHubChangelogGenerator::RakeTask.new do |task|
  task.repo = "owner/project"
  task.after = "v1"
  task.through = "v4"
  task.pending = true
  task.sections = { bugs: { prefix: "Fixes" } }
  task.output = "preview.md"
end
```
