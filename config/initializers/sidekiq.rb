require "sidekiq"
require "sidekiq/api"

redis_host = ENV.fetch("REDIS_HOST", "localhost")
redis_port = ENV.fetch("REDIS_PORT", 6379)
redis_password = ENV["REDIS_PASSWORD"].presence
redis_db = ENV.fetch("REDIS_SIDEKIQ_DB", 0)

redis_config = {
  url: "redis://#{redis_host}:#{redis_port}/#{redis_db}",
  network_timeout: Integer(ENV.fetch("REDIS_NETWORK_TIMEOUT", 5)),
  pool_timeout: Integer(ENV.fetch("REDIS_POOL_TIMEOUT", 5))
}
redis_config[:password] = redis_password if redis_password

Sidekiq.configure_server do |config|
  config.redis = redis_config
end

Sidekiq.configure_client do |config|
  config.redis = redis_config.merge(
    size: Integer(ENV.fetch("RAILS_MAX_THREADS", 8)) + 2
  )
end
