# frozen_string_literal: true

require "json"
require "uri"
require_relative "settings"
require_relative "section_rules"
require_relative "migration"

module GitHubChangelogGenerator
  # Convert each occurrence before merging sources. Diagnostics only name
  # known options, never their values or raw lines.
  class Values
    def initialize(file: false, explicit: true)
      @explicit = explicit
      @file = file
      @values = {}
    end

    attr_reader :values

    def add(key, value)
      definition = Settings::DEFINITIONS.fetch(key) { Migration.unknown!(key.to_s.tr("_", "-")) }
      name = "--#{definition.name}"
      raise ParserError, "#{name} must be set on the command line or in Rake." if @file && Settings::CALLER_ONLY.include?(key)
      raise ParserError, "#{name} requires an explicit caller. Review the file and pass --config FILE or --no-config." if !@explicit && Settings::EXPLICIT_ONLY.include?(key)
      raise ParserError, "Duplicate #{name}. Specify it only once." if values.key?(key)

      values[key] = convert(definition.type, value)
    rescue ArgumentError => e
      raise ParserError, "#{name} requires #{e.message}.", cause: nil
    end

    private

    def convert(type, value)
      case type
      when :boolean then boolean(value)
      when :flag then checked([true, "true"].include?(value), true, "true or omission")
      when :count then checked(/\A[1-9]\d*\z/.match?(value.to_s), value.to_s.to_i, "a positive integer")
      when :pattern then pattern(value)
      when :json then object(value)
      when :sections then sections(object(value))
      when :list then list(value)
      when Array then checked(type.include?(value), value, "one of #{type.join(', ')}")
      else string(type, value)
      end
    end

    def checked(valid, value, expected)
      raise ArgumentError, expected unless valid

      value
    end

    def boolean(value)
      return true if [true, "true"].include?(value)
      return false if [false, "false"].include?(value)

      raise ArgumentError, "true or false"
    end

    def string(type, value)
      checked(value.is_a?(String) && !value.include?("\0"), value, "text")
      return value if type == :text

      checked(!value.strip.empty?, value, "a nonempty value")
      case type
      when :tag
        checked(!value.match?(/[[:space:]~^:?*\\\[]|\.\.|@\{|\A\.|\.\z|\.lock(?:\/|\z)|\/\.|\/\/|\A\/|\/\z/), value, "a Git tag such as v1")
      when :repo
        checked(%r{\A[\w.-]+/[\w.-]+\z}.match?(value) && (value.split("/") & %w[. ..]).empty?, value, "OWNER/REPO")
      when :offset
        checked(/\A[+-](?:[01]\d|2[0-3]):[0-5]\d\z/.match?(value), value, "a signed UTC offset such as -08:00")
      when :url
        url(value)
      when :template
        checked(value.count("%") == 1 && value.include?("%s"), value, "a URL with exactly one %s")
      else value
      end
    end

    def url(value)
      uri = URI.parse(value)
      checked(uri.is_a?(URI::HTTPS) && uri.host && !uri.userinfo && !uri.query && !uri.fragment, value, "an HTTPS URL without credentials")
    rescue URI::InvalidURIError
      raise ArgumentError, "an HTTPS URL without credentials"
    end

    def pattern(value)
      # Ruby warnings can echo raw patterns even when compilation fails.
      verbose = $VERBOSE
      $VERBOSE = nil
      Regexp.new(string(:string, value))
    rescue RegexpError
      raise ArgumentError, "a valid Ruby regex such as ^v"
    ensure
      $VERBOSE = verbose
    end

    def list(value)
      items = value.is_a?(String) ? value.split(",", -1) : value
      checked(items.is_a?(Array) && items.all? { |item| item.is_a?(String) && !item.strip.empty? }, items, "a comma-separated list without blank items")
      items.map(&:strip)
    end

    def object(value)
      data = JSON.parse(value.is_a?(Hash) ? JSON.generate(value) : string(:string, value))
      checked(data.is_a?(Hash), data, "a JSON object")
    rescue JSON::JSONError
      raise ArgumentError, "a valid JSON object"
    end

    def sections(data)
      data.each do |name, rule|
        if name == "defaults"
          checked([true, false].include?(rule), rule, "a boolean for defaults")
          next
        end

        checked(!name.empty? && rule.is_a?(Hash), rule, "named section objects")
        fields = SectionRules::FALLBACKS.key?(name) ? %w[prefix] : %w[prefix labels body_only]
        checked((rule.keys - fields).empty?, rule, "section keys from #{fields.join(', ')}")
        string(:text, rule["prefix"]) if rule.key?("prefix")
        checked([true, false].include?(rule["body_only"]), rule, "boolean body_only") if rule.key?("body_only")
        checked(rule["labels"].is_a?(Array) && list(rule["labels"]) == rule["labels"], rule, "an array of label names") if rule.key?("labels")
      end
      SectionRules.definitions(data).each_value do |rule|
        checked(rule.key?("labels"), rule, "labels for each new section")
      end
      data
    end
  end
end
