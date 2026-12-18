module IsolateRunner
  MAX_WAIT_TIME_S = 600.0
  BACKOFF_SCHEDULE_S = [0.05, 0.05, 0.1, 0.1, 0.2, 0.2, 0.4, 0.5, 0.75, 1.0].freeze
  WAITING_STATUSES = [Status.queue.id, Status.process.id, nil].freeze

  def self.perform_now(submission, enqueue: true)
    perform_later(submission) if enqueue

    submission_id = submission.id
    total_wait_time = 0.0
    i = 0

    while total_wait_time < MAX_WAIT_TIME_S
      wait_time = BACKOFF_SCHEDULE_S[i] || BACKOFF_SCHEDULE_S.last
      sleep(wait_time)
      total_wait_time += wait_time
      i += 1

      status_id = Submission.uncached do
        Submission.unscoped.where(id: submission_id).pick(:status_id)
      end
      break unless WAITING_STATUSES.include?(status_id)
    end
  end

  def self.perform_later(submission)
    now = Time.current
    hostname = ENV["HOSTNAME"]
    submission.update_columns(status_id: Status.queue.id, queued_at: now, queue_host: hostname)
    submission.status_id = Status.queue.id
    submission.queued_at = now
    submission.queue_host = hostname
    IsolateJob.perform_later(submission.id)
  end
end
