threads_count = Integer(ENV.fetch('RAILS_MAX_THREADS', 8))
process_count = Integer(ENV.fetch('RAILS_SERVER_PROCESSES', 1))
port_num = Integer(ENV.fetch('PORT', 2358))
backlog = Integer(ENV.fetch('PUMA_BACKLOG', 2048))

threads threads_count, threads_count

# Explicit IPv4 bind avoids Puma 8 defaulting to IPv6-only `::` in some environments.
bind "tcp://0.0.0.0:#{port_num}?backlog=#{backlog}&low_latency=true"
environment ENV.fetch('RAILS_ENV', 'production')

if process_count > 1
  workers process_count
  # Preload the app once and fork workers from it: lower memory (CoW) and faster worker boot.
  preload_app!

  before_fork do
    ActiveRecord::Base.connection_pool.disconnect! if defined?(ActiveRecord::Base)
  end
end

plugin :tmp_restart
