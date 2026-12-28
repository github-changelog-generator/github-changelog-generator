# frozen_string_literal: true

require "rake"
require "rake/tasklib"
require "github_changelog_generator"

module GitHubChangelogGenerator
  class RakeTask < ::Rake::TaskLib
    include ::Rake::DSL if defined?(::Rake::DSL)

    Settings::DEFINITIONS.each_key do |key|
      define_method(:"#{key}=") { |value| @settings.add(key, value) }
      define_method(key) { @settings.values[key] }
    end

    def initialize(name = :changelog, *args, &block)
      super()
      @settings = Values.new
      yield(*[self, args].slice(0, block.arity)) if block

      Rake::Task[name].clear if Rake::Task.task_defined?(name)
      desc "Generate a changelog from GitHub"
      task name do
        ChangelogGenerator.new(options: Parser.resolve(@settings.values)).run
      end
    end

    def method_missing(name, *args, &block)
      return super unless name.end_with?("=")

      Migration.unknown!(name.to_s.delete_suffix("=").tr("_", "-"))
    end

    def respond_to_missing?(name, include_private = false)
      super
    end
  end
end
