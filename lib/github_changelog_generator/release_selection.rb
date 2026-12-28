# frozen_string_literal: true

require_relative "settings"

module GitHubChangelogGenerator
  ChangelogGeneratorError = Class.new(StandardError)

  # A selection is a view of the entire, date-ordered history. Each entry
  # retains its original predecessor even if that tag is outside the view.
  class ReleaseSelection
    def initialize(options)
      @options = options
    end

    def validate!
      exclusive(%i[from after], "--from v1 or --after v1")
      exclusive(%i[through before], "--through v3 or --before v3")
      exclusive(%i[pending next], "--pending or --next v4")
      selectors = %i[latest tag all].select { |key| @options[key] }
      selectors << :range if range?
      raise ParserError, "Choose one of --all, --latest [N], --tag TAG or a range such as --from v1 --through v3." if selectors.size > 1
      raise ParserError, "Tag filters require a tagged selection. Try --all --pending or remove the filters." if pending_only? && %i[match_tags ignore_tags skip_empty].any? { |key| @options[key] }
      raise ParserError, "--incremental requires --after TAG, e.g. --after v1 --incremental." if @options[:incremental] && !@options[:after]

      validate_bounds!
    end

    def validate_bounds!
      lower = @options[:after] || @options[:from]
      upper = @options[:before] || @options[:through]
      empty_range! if lower && lower == upper && (@options[:after] || @options[:before])
    end

    def pending?
      @options[:pending] || @options[:next]
    end

    # Check names as soon as the tag list arrives, before loading commits.
    def validate_names!(tags)
      names = tags.map { |tag| tag.fetch("name") }
      raise ChangelogGeneratorError, "--next requires a new tag name. Use --tag TAG for an existing release." if names.include?(@options[:next])

      (Settings::RANGE + [:tag]).each do |key|
        next if !@options[key] || names.include?(@options[key])

        raise ChangelogGeneratorError, "Unknown tag for --#{key}. Check the exact Git tag and --repo OWNER/REPO."
      end
    end

    def pairs(tags)
      positions = tags.each_with_index.to_h { |tag, i| [tag.fetch("name"), i] }
      return [] if pending_only?

      indices = bounds(positions, tags.size)
      matches = indices.select { |i| visible?(tags.fetch(i).fetch("name")) }
      raise ChangelogGeneratorError, "No tags match. Check --match-tags and --ignore-tags or use --no-config." if matches.empty?

      matches = matches.first(@options[:latest]) if @options[:latest] && @options[:latest] < matches.size
      matches.map { |i| [tags[i + 1], tags[i]] }
    end

    private

    def exclusive(keys, example)
      raise ParserError, "Conflicting options. Choose #{example}." if keys.count { |key| @options[key] } > 1
    end

    def range?
      Settings::RANGE.any? { |key| @options[key] }
    end

    def pending_only?
      pending? && !range? && !@options[:all] && !@options[:latest] && !@options[:tag]
    end

    def bounds(positions, size)
      lookup = ->(key) { positions.fetch(@options[key]) }
      if @options[:tag]
        index = lookup.call(:tag)
        return index..index
      end

      # Newest first. Validate both endpoints against unfiltered history.
      start = @options[:through] ? lookup.call(:through) : 0
      start = lookup.call(:before) + 1 if @options[:before]
      finish = @options[:from] ? lookup.call(:from) : size - 1
      finish = lookup.call(:after) - 1 if @options[:after]
      raise ChangelogGeneratorError, "No Git tags found. Try --pending or --next v1." if size.zero?

      empty_range! if start > finish
      start..finish
    end

    def empty_range!
      raise ChangelogGeneratorError, "Empty or reversed tag range. Use --from OLDER --through NEWER or --pending for new changes."
    end

    def visible?(name)
      include_pattern = @options[:match_tags]
      exclude_pattern = @options[:ignore_tags]
      (!include_pattern || include_pattern.match?(name)) && !exclude_pattern&.match?(name)
    end
  end
end
