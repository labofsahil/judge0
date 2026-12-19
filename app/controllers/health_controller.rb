class HealthController < ApplicationController
  def workers
    process_set = Sidekiq::ProcessSet.new.to_a
    queues = Sidekiq::Queue.all

    json = queues.map do |queue|
      subscribed = process_set.select { |p| p.queues.include?(queue.name) }
      # Sidekiq's p["busy"] is an integer count of busy threads, not a boolean.
      # Sidekiq's stopping? checks quiet == "true" (covers both quiet/TSTP and TERM shutdown);
      # Sidekiq has no separate pause state, so quiet processes are excluded from available/idle
      # and their unallocated threads are reported under `stopping` (in thread units).
      active, stopping = subscribed.partition { |p| !p.stopping? }

      busy_threads = subscribed.sum { |p| p["busy"].to_i }
      idle_threads = active.sum { |p| [p["concurrency"].to_i - p["busy"].to_i, 0].max }
      stopping_threads = stopping.sum { |p| [p["concurrency"].to_i - p["busy"].to_i, 0].max }

      {
        queue: queue.name,
        size: queue.size,
        available: idle_threads,
        idle: idle_threads,
        working: busy_threads,
        paused: 0,
        stopping: stopping_threads
      }
    end

    render json: json
  end
end
