git-generate-changelog(1) - Generate changelog from GitHub
================================

## SYNOPSIS

`git generate-changelog` [-h|--help] [-u|--user] [-p|--project]

## DESCRIPTION

Automatically generate changelog from your tags, issues, labels and pull requests on GitHub.

## OPTIONS

  -u, --user USER

  Owner or organization. Defaults to the owner from the Git remote.

  -p, --project PROJECT

  Repository name. Defaults to the repository from the Git remote.

  -t, --token TOKEN

  GitHub token. Prefer the `CHANGELOG_GITHUB_TOKEN` environment variable.

  --config-file FILE

  Read project settings from FILE instead of `.github_changelog_generator` in the current directory. Command-line settings take precedence.

  -f, --date-format FORMAT

  Date format. Default is %Y-%m-%d.

  -o, --output NAME

  Output file. To print to STDOUT instead, use blank as path. Default is CHANGELOG.md.

  -b, --base NAME

  Append older entries from HISTORY.md by default. Its first release can set the starting tag. Pass `--base ""` to skip it.

  --summary-label LABEL

  Set up custom label for the release summary section. Default is "".

  --breaking-label LABEL

  Set up custom label for breaking changes section. Default is "**Breaking changes:**".

  --enhancement-label LABEL

  Set up custom label for enhancements section. Default is "**Implemented enhancements:**".

  --bugs-label LABEL

  Set up custom label for bug-fixes section. Default is "**Fixed bugs:**".

  --deprecated-label LABEL

  Set up custom label for deprecated section. Default is "**Deprecated:**".

  --removed-label LABEL

  Set up custom label for removed section. Default is "**Removed:**".

  --security-label LABEL

  Set up custom label for security section. Default is "**Security fixes:**".

  --issues-label LABEL

  Set up custom label for closed-issues section. Default is "**Closed issues:**".

  --header-label LABEL

  Set up custom header label. Default is "# Changelog".

  --configure-sections JSON

  Define your own set of sections which overrides all default sections.

  --add-sections JSON

  Add new sections but keep the default sections.

  --front-matter JSON

  Add YAML front matter. Formatted as JSON because it's easier to add on the command line.

  --pr-label LABEL

  Set up custom label for pull requests section. Default is "**Merged pull requests:**".

  --[no-]issues

  Include closed issues outside the release summary. Default is true.

  --[no-]issues-wo-labels

  Include closed issues without labels in changelog. Default is true.

  --[no-]pr-wo-labels

  Include pull requests without labels in changelog. Default is true.

  --[no-]pull-requests

  Include pull-requests in changelog. Default is true.

  --[no-]filter-by-milestone

  Use milestone to detect when issue was resolved. Default is true.

  --[no-]issues-of-open-milestones

  Include issues of open milestones. Default is true.

  --[no-]author

  Add author of pull request at the end. Default is true.

  --contributors-on-own-line

  Show each pull request author on a separate line in italics. Default is false.

  --usernames-as-github-logins

  Show pull request authors as @logins instead of Markdown links.

  --last-tags N

  Show the latest N tagged releases in the selected range. Unreleased and base entries do not count.

  --latest

  Show the latest selected tag without Unreleased or base history. Overrides unreleased-only. Later flags take precedence.

  --no-base

  Skip the base file and its inferred starting tag. Equivalent to `--base ""`.

  --[no-]skip-empty-releases

  Hide empty tagged releases before counting them. Keep their original comparison and date boundaries.

  --date-offset OFFSET

  Display dates with a fixed UTC offset such as -08:00 or +05:30. Release boundaries stay unchanged.

  --[no-]issue-line-date

  Show the issue closing date or pull request merge date using the configured date format.

  --[no-]issue-links

  Link issue and pull request numbers. Default is true.

  --exclude-pr-authors x,y,z

  Exclude pull requests by these GitHub logins, ignoring case.

  --[no-]sort-prs-by-merge-date

  Show the most recently merged pull requests first within each section.

  --unreleased-only

  Generate only the pending section. Any base entries are still appended.

  --[no-]unreleased

  Include unreleased issues and merged pull requests. Default is true.

  --unreleased-label LABEL

  Set up custom label for unreleased closed issues section. Default is "Unreleased".

  --[no-]compare-link

  Include compare link (Full Changelog) between older version and newer version. Default is true.

  --include-labels x,y,z

  Filter labeled issues and pull requests. Entries without labels are included by default.

  --[no-]exclude-converted-issues

  Skip likely issue-to-discussion conversions. Requires read access to Discussions and extra requests. Default is false.

  --exclude-labels x,y,z

  Replace the excluded labels for issues and pull requests. Defaults are `duplicate,question,invalid,wontfix,Duplicate,Question,Invalid,Wontfix,Meta: Exclude From Changelog`.

  --summary-labels x,y,z

  Issues with these labels will be added to a new section, called "Release Summary". The section display only body of issues. Default is 'Release summary,release-summary,Summary,summary'.

  --breaking-labels x,y,z

  Issues with these labels will be added to a new section, called "Breaking changes". Default is 'backwards-incompatible,Backwards incompatible,breaking'.

  --enhancement-labels x,y,z

  Issues with the specified labels will be added to "Implemented enhancements" section. Default is 'enhancement,Enhancement,Type: Enhancement'.

  --bug-labels x,y,z

  Issues with the specified labels will be added to "Fixed bugs" section. Default is 'bug,Bug,Type: Bug'.

  --deprecated-labels x,y,z

  Issues with the specified labels will be added to a section called "Deprecated". Default is 'deprecated,Deprecated,Type: Deprecated'.

  --removed-labels x,y,z

  Issues with the specified labels will be added to a section called "Removed". Default is 'removed,Removed,Type: Removed'.

  --security-labels x,y,z

  Issues with the specified labels will be added to a section called "Security fixes". Default is 'security,Security,Type: Security'.

  --issue-line-labels x,y,z

  The specified labels will be shown in brackets next to each matching issue. Use "ALL" to show all labels. Default is [].

  --[no-]issue-line-body

  Include the first line of each issue or pull request description. Default is false.

  --include-tags-regex REGEX

  Select tags matching the regular expression before applying exclusions.

  --exclude-tags x,y,z

  Changelog will exclude specified tags.

  --exclude-tags-regex REGEX

  Exclude tags matching the regular expression. An explicit list of excluded tags takes precedence.

  --since-tag x

  Changelog will start after specified tag.

  --[no-]incremental

  Skip older event requests using the starting tag or base history. Default is false.

  --due-tag x

  Changelog will end before specified tag.

  --since-commit x
  
  Fetch only commits after this time. eg. "2017-01-01 10:00:00"

  --max-issues NUMBER

  Stop fetching after the page reaching this count of issues and pull requests. Default is unlimited.

  --release-url URL

  The URL to point to for release links, in printf format (with the tag as variable).

  --github-site URL

  The Enterprise GitHub site where your project is hosted.

  --github-api URL

  The enterprise endpoint to use for your GitHub API.

  --simple-list

  Create a simple list from issues and pull requests. Default is false.

  --future-release RELEASE-VERSION

  Name the upcoming release and show it even when empty. The `--no-unreleased` flag hides it unless `--unreleased-only` is also set.

  --release-branch RELEASE-BRANCH

  Use this branch for commit history and pull request matching. Tags from other branches may still appear.

  --[no-]http-cache

  Use HTTP Cache to cache GitHub API requests (useful for large repos). Default is true.

  --cache-file DIR

  Directory for the HTTP cache. Default is github-changelog-http-cache in a temporary directory.

  --commit-cache DIR

  Cache individual commit lookups by full SHA for up to 24 hours, independently of HTTP caching.

  --cache-log CACHE-LOG

  Filename to use for cache log. Default is github-changelog-logger.log in a temporary directory.

  --ssl-ca-file PATH

  Path to cacert.pem file. Default is a bundled lib/github_changelog_generator/ssl_certs/cacert.pem. Respects `SSL_CA_FILE`.

  --require file1.rb,file2.rb

  Explicitly load trusted Ruby files before generation. Project configuration files cannot enable this option.

  --[no-]verbose

  Run verbosely. Default is true.

  -v, --version

  Print version number.

  -h, --help

  Show common options and examples.

  --help-all

  List all options grouped by topic.

## REBASED COMMITS

GitHub pull requests that have been merged whose merge commit SHA has been modified through rebasing, cherry picking, or some other method may be tracked via a special comment on GitHub. Git commit SHAs found in comments on pull requests matching the regular expression `/rebased commit: ([0-9a-f]{40})/i` will be used in place of the original merge SHA when being added to the changelog.

## EXAMPLES

    git generate-changelog --output preview.md
    git generate-changelog --last-tags 1 --no-unreleased --base "" -o latest.md

## AUTHOR

Written by Petr Korolev sky4winder@gmail.com

## REPORTING BUGS

&lt;<https://github.com/github-changelog-generator/github-changelog-generator/issues>&gt;

## SEE ALSO

&lt;<https://github.com/github-changelog-generator/github-changelog-generator/>&gt;
