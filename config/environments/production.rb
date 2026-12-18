require "active_support/core_ext/integer/time"

Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true

  config.consider_all_requests_local = false
  config.action_controller.perform_caching = true

  config.public_file_server.enabled = true

  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "warn")
  config.log_tags = [:request_id]

  # Redis-backed cache store shared across Puma workers and restarts.
  redis_pool_size = Integer(ENV.fetch("RAILS_MAX_THREADS", 8)) + 2
  config.cache_store = :redis_cache_store, {
    url: "redis://#{ENV.fetch('REDIS_HOST', 'localhost')}:#{ENV.fetch('REDIS_PORT', 6379)}/#{ENV.fetch('REDIS_CACHE_DB', 1)}",
    password: ENV["REDIS_PASSWORD"].presence,
    expires_in: 90.minutes,
    connect_timeout: 5,
    read_timeout: 2,
    write_timeout: 2,
    reconnect_attempts: 1,
    pool: { size: redis_pool_size, timeout: 5 }
  }

  config.i18n.fallbacks = true
  config.active_support.report_deprecations = false

  config.log_formatter = ::Logger::Formatter.new

  if ENV["RAILS_LOG_TO_STDOUT"].present?
    config.logger = ActiveSupport::Logger.new($stdout)
                      .tap  { |logger| logger.formatter = config.log_formatter }
                      .then { |logger| ActiveSupport::TaggedLogging.new(logger) }
  end

  config.active_record.dump_schema_after_migration = false
end
