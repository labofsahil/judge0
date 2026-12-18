require_relative 'boot'

require "rails"
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "action_controller/railtie"
require "action_view/railtie"

Bundler.require(*Rails.groups)

module Judge0API
  class Application < Rails::Application
    config.load_defaults 8.1
    config.api_only = true

    config.generators do |g|
      g.factory_bot test_framework: :rspec
    end

    config.active_job.queue_adapter = :sidekiq

    config.middleware.insert_before 0, Rack::Cors do
      origins_list = []

      disallowed_origins = (ENV['DISALLOW_ORIGIN'].to_s.split - ENV['ALLOW_ORIGIN'].to_s.split)
                             .map { |s| Regexp.escape(s) }
                             .join("|")
      if disallowed_origins.present?
        origins_list << Regexp.new("^(?:(?!#{disallowed_origins}).)*$")
      end

      # ALLOW_ORIGIN and DISALLOW_ORIGIN are mutually exclusive in Judge0 config.
      origins_list.concat((ENV['ALLOW_ORIGIN'].presence || (origins_list.present? ? '' : '*')).split)

      allow do
        origins(*origins_list)
        resource '*', headers: :any, methods: :any
      end
    end
  end
end
