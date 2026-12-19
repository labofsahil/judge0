class HealthController < ApplicationController
  def workers
    process_set = Sidekiq::ProcessSet.new.to_a
    queues = Sidekiq::Queue.all

    json = queues.map do |queue|
      subscribed = process_set.select { |p| p.queues.include?(queue.name) }
      # Sidekiq's p["busy"] is an integer count of busy threads, not a boolean.
      busy_threads = subscribed.sum { |p| p["busy"].to_i }
      total_threads = subscribed.sum { |p| p["concurrency"].to_i }
      idle_threads = [total_threads - busy_threads, 0].max

      {
        queue: queue.name,
        size: queue.size,
        available: idle_threads,
        idle: idle_threads,
        working: busy_threads,
        paused: subscribed.count(&:stopping?)
      }
    end

    render json: json
  end
end
