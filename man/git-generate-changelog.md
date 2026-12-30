git-generate-changelog(1) - Generate Markdown release notes from GitHub
======================================================================

## SYNOPSIS

`git generate-changelog` [options]

`github_changelog_generator` [options]

`git-generate-changelog` [options]

## DESCRIPTION

Read Git tags, closed issues and merged pull requests from GitHub.
Both executables share one interface. Git also finds the hyphenated executable
as a subcommand. A release here means a Git tag. No GitHub Release object is
required. Nothing is published or tagged.

With no selection, print every tagged release, newest first, to standard
output. Use `-o FILE` to replace a file after generation succeeds.
The project file can supply a different selection. Use `--no-config`
to ignore it. Progress and warnings go to standard error.

## EXAMPLES

Show one release, the latest release, or the latest three.

    git generate-changelog --tag v2
    git generate-changelog --latest
    git generate-changelog --latest 3

Include v1 through v3, or exclude both endpoints.

    git generate-changelog --from v1 --through v3
    git generate-changelog --after v1 --before v3

Preview pending changes, draft a named release, or write a full changelog.

    git generate-changelog --pending
    git generate-changelog --next v4 -o draft.md
    git generate-changelog --all --pending -o CHANGELOG.md

Select tags, filter GitHub labels, or keep existing handwritten entries.

    git generate-changelog --match-tags '^v' --ignore-tags 'rc|beta'
    git generate-changelog --latest --include-labels bug --unlabeled none
    git generate-changelog --after v1 --history HISTORY.md -o preview.md

## RELEASE SELECTION

Choose one tagged selection. Use `--all`, `--latest [N]`, `--tag TAG` or
a range. A range has at most one lower bound (`--from` inclusive or
`--after` exclusive) and one upper bound (`--through` inclusive or
`--before` exclusive). Omit either bound for an open end.
Use exact, case-sensitive tag names. No semantic version parsing takes place.
Tags sort by the tagged commit's committer timestamp, then by descending
tag name for ties. Range endpoints refer to this order before filtering.

Add either `--pending` or `--next TAG` to prepend new changes. Used alone,
either selects only new changes. Pending issues start after the newest tag
in the repository, even when showing an older range. In an untagged repository
use one of these two commands alone. An empty Unreleased entry is omitted.
A named draft includes a date even when empty and must use a new name.
Both link to HEAD or the supplied branch, so the target exists before tagging.

Tag filters use Ruby regular expressions without slash delimiters.
Quote them in the shell. Match first, then exclude. Anchor for exact names,
for example `--ignore-tags '^v1[.]2[.]0$'`. Limits apply to matching tags
before empty entries are hidden. A skipped entry never brings in an older tag.
Filters and `--skip-empty` require a tagged selection.

## BOUNDARIES

Each issue belongs after the previous tag time and at or before the current
tag time. The closing commit's author date is used when available.
Display offsets leave these instants unchanged. A merged PR belongs to
the oldest tag known to contain its merge SHA. A direct match with a tag's
commit counts even if that tag is outside the loaded branch history.
Unresolved merges use GitHub events, the release branch and rebase comments.
Untagged merges confirmed on the selected branch go into pending changes.
PRs without a confirmed match can be omitted with a warning.
A closed milestone matching a tag can override normal assignment. An issue
assigned this way needs no closing event lookup. Its displayed date is
still the close time. When two tags point to the same commit, the earlier
one in release order owns the shared issue window.

All tags participate, including hidden, empty and out-of-range ones.
Only the selected branch's history is loaded. Use `--branch` to follow a
maintenance series and a tag filter to choose which headings to show.
Tagged comparisons use the newest known earlier tagged ancestor. The
first release compares from the oldest loaded commit if it belongs to the
release. Comparisons with no known base are omitted. Pending comparisons
use the newest tag on the loaded branch or its oldest loaded commit.
Comparison links have no effect on issue windows.

## COMMANDS

* `-h, --help [TOPIC]`:
  Show examples, or request releases, files, items, format, fetch or all.

* `-v, --version`:
  Print the installed version and exit.

## OPTIONS

### Releases

* `--all`:
  All tagged releases (the default without a selection).

* `--latest [N]`:
  Newest N matching tags, default 1. Count before skipping empty entries.

* `--tag TAG`:
  One exact Git tag, including names like 0 or 1.

* `--from TAG`:
  Start at this tag, inclusive.

* `--after TAG`:
  Start after this tag, exclusive.

* `--through TAG`:
  End at this tag, inclusive.

* `--before TAG`:
  End before this tag, exclusive.

* `--pending`:
  Pending issues and untagged branch merges, headed Unreleased. Add --all for history.

* `--next TAG`:
  Pending changes under a new tag name, even if empty. Creates no tag.

* `--match-tags REGEX`:
  Show only matching tag names. Hidden tags still bound releases.

* `--ignore-tags REGEX`:
  Hide matching tag names, even if they match --match-tags.

* `--[no-]skip-empty`:
  Hide tagged entries with no rendered body (default off).

### Files

* `-r, --repo OWNER/REPO`:
  GitHub repository (default from Git remote).

* `-o, --output FILE`:
  Replace FILE on success. Default - for stdout. CLI or Rake only.

* `--history FILE`:
  Append notes without inferring a tag. Requires CLI, Rake or explicit --config.

* `--config FILE`:
  Read a trusted FILE instead of .github_changelog_generator. CLI or Rake only.

* `--no-config`:
  Ignore the project file. CLI or Rake only.

### Items

* `--items MODE`:
  Include all (default), issues, prs or summaries. Keep release summaries in every mode.

* `--include-labels LIST`:
  Require at least one of these GitHub labels on labeled items.

* `--exclude-labels LIST`:
  Replace excluded labels. Use an empty list to clear defaults.

* `--unlabeled MODE`:
  Keep unlabeled items of type all (default), issues, prs or none.

* `--exclude-pr-authors LIST`:
  Omit PRs by GitHub login, ignoring case.

* `--[no-]exclude-converted-issues`:
  Check for conversions to discussions (extra requests, default off).

* `--milestones MODE`:
  Match closed milestones to tags (match, default), also drop open items (closed), or ignore milestones (ignore).

### Format

* `--header TEXT`:
  Document heading (default # Changelog). Empty hides it.

* `--preamble TEXT`:
  Literal text before the heading, including any line breaks.

* `--front-matter-json JSON`:
  Convert a JSON object to YAML front matter.

* `--sections JSON`:
  Edit headings and label rules by name. Set defaults to false to replace rules.

* `--[no-]simple-list`:
  Hide section headings (default off).

* `--date-format FORMAT`:
  Ruby strftime format (default %Y-%m-%d).

* `--date-offset OFFSET`:
  Display dates at a signed UTC offset such as -08:00 (default UTC).

* `--[no-]compare-link`:
  Link to the comparison (default on).

* `--release-url URL`:
  Override release URLs with a template containing one %s for the ref.

* `--[no-]issue-links`:
  Link issue and PR numbers (default on).

* `--[no-]issue-line-date`:
  Show issue closing or PR merge dates (default off).

* `--[no-]issue-line-body`:
  Show the first line of each description (default off).

* `--issue-line-labels LIST`:
  Show selected labels or ALL (default none).

* `--[no-]sort-prs-by-merge-date`:
  Show newest merges first per section (default off).

* `--authors STYLE`:
  PR credit style: links (default), logins, none, links-below or logins-below.

### Fetch

* `--branch BRANCH`:
  Load BRANCH for PRs and comparisons. All repository tags remain eligible.

* `--[no-]incremental`:
  Skip older event lookups with --after (default off).

* `--max-issues N`:
  Stop after the page reaching N issues and PRs. Results may be incomplete.

* `--commit-cache DIR`:
  Cache full SHA lookups for up to 24 hours in a private directory. Off by default.

* `--github-site URL`:
  GitHub Enterprise HTTPS web address.

* `--github-api URL`:
  GitHub Enterprise HTTPS API endpoint.

* `--ssl-ca-file PATH`:
  CA bundle. Overrides SSL_CA_FILE.

* `--[no-]verbose`:
  Print progress to stderr (default off).

## CONFIGURATION

The optional `.github_changelog_generator` in the current directory holds
one `key=value` per line. Lines starting with # or a semicolon are comments.
Use long names without leading dashes. Underscores may replace hyphens.
Use true or false for switches marked [no-], true for standalone flags, and
a positive integer for latest. In the shell use the positive or negative
form of a switch, e.g. `--no-compare-link`. LIST values are comma-separated.
JSON objects occupy a single line. Do not add shell quoting in the file.

    repo=owner/project
    latest=3
    ignore-tags=rc|beta
    exclude-labels=duplicate,invalid
    issue-links=false

Command line or Rake settings override file values, which override defaults.
A new release selection replaces the entire file selection, including pending
or next. Repeat both ends of a range when overriding it. Filters, history
and formatting are separate settings. Lists and JSON objects replace whole
values. Duplicate settings in one source are errors.

Only CLI and Rake may choose output, config or no-config. Set history,
commit-cache, github-site, github-api and ssl-ca-file via CLI, Rake or a
reviewed file selected with `--config FILE`. The automatic file rejects
those keys. Both GitHub URLs require HTTPS without credentials, query
strings or fragments. Use a private directory for the optional commit cache.

In a Rakefile require `github_changelog_generator/task` and configure
`GitHubChangelogGenerator::RakeTask` with snake_case writers. Arrays and
hashes are accepted for lists and JSON. Rake and CLI are separate callers.

## LABELS AND SECTIONS

Label comparisons are case-sensitive. By default exclude duplicate, question,
invalid, wontfix, their initial-capital forms, and Meta: Exclude From Changelog.
Excluded labels win. Unlabeled items survive include filters unless restricted
with `--unlabeled`. Issues closed as not planned are excluded.

The first matching rule wins in this order: summary, breaking, enhancements,
bugs, deprecated, removed, security. Unmatched items use issues and merged.
The summary rule uses body_only and the labels Release summary,
release-summary, Summary and summary. Issues and merged PRs that match
this rule remain eligible in all item modes, subject to filters.
The body_only setting controls formatting. The built-in rules recognize
Type: Enhancement, Type: Bug, Type: Deprecated, Type: Removed and
Type: Security. The default milestone mode keeps
open items in their normal windows. Closed mode drops open items.

Use `--sections` to edit built-ins and append new rules. A rule accepts
prefix (text), labels (array of strings) and body_only (boolean).
New rules require labels. The issues and merged fallbacks accept only prefix.
Set defaults to false to replace the built-in rules in JSON order.

    git generate-changelog --sections '{"bugs":{"prefix":"Fixes"}}'

Use `--preamble` or `--front-matter-json`, never both. A history file is
appended after removing matching generated wrappers. No heading is used to
infer a bound. Use `--after TAG` explicitly to avoid duplicate entries.

## ENVIRONMENT

* `CHANGELOG_GITHUB_TOKEN`:
  GitHub access token. Use a credential for the chosen API host.

* `SSL_CA_FILE`:
  CA bundle path when no explicit CA file was supplied.

## EXIT STATUS

Zero means success. Nonzero means invalid input, an empty or reversed range,
a missing tag, no matching tags, no entries to write, or a generation error.
An explicit output file is replaced only after successful rendering and writing.
Choose a regular file separate from the history, project file and CA bundle.
Symbolic links are rejected as output. The generator locks an existing file
for the final check and rename. The lock is released on exit, even after a
forced termination. A new file is created with a hard link so a competing
creation cannot be overwritten. If the file changed, review it and retry.
Avoid simultaneous edits by programs that ignore file locks.
Shell redirection can truncate a file before the program starts.

Failed requests for required GitHub data, incomplete pages, inconsistent
pagination and conflicting pull request merge dates stop generation before
the output file is replaced. If a closing event is absent or its referenced
commit returns 404, the issue's close time is used.

## SEE ALSO

git(1), git-tag(1), git-log(1)
