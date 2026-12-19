require "etc"

# Keep defaults aligned with config/database.yml, scripts/load-config, and judge0.conf.
default_threads = Etc.nprocessors
threads_count = Integer(ENV["RAILS_MAX_THREADS"].to_s.strip.empty? ? default_threads : ENV["RAILS_MAX_THREADS"])
process_count = Integer(ENV["RAILS_SERVER_PROCESSES"].to_s.strip.empty? ? 2 : ENV["RAILS_SERVER_PROCESSES"])
port_num = Integer(ENV["PORT"].to_s.strip.empty? ? 2358 : ENV["PORT"])
backlog = Integer(ENV["PUMA_BACKLOG"].to_s.strip.empty? ? 2048 : ENV["PUMA_BACKLOG"])

threads threads_count, threads_count

# Explicit IPv4 bind avoids Puma 8 defaulting to IPv6-only `::` in some environments.
bind "tcp://0.0.0.0:#{port_num}?backlog=#{backlog}&low_latency=true"
environment(ENV["RAILS_ENV"].to_s.strip.empty? ? "production" : ENV["RAILS_ENV"])

if process_count > 1
  workers process_count
  # Preload the app once and fork workers from it: lower memory (CoW) and faster worker boot.
  preload_app!

  before_fork do
    ActiveRecord::Base.connection_pool.disconnect! if defined?(ActiveRecord::Base)
  end
end

plugin :tmp_restart
