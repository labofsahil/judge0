class SubmissionsController < ApplicationController
  before_action :authorize_request, only: [:index, :destroy]
  before_action :check_maintenance, only: [:create, :destroy]
  before_action :check_wait, only: [:create] # Wait in batch_create is not allowed
  before_action :check_batched_submissions, only: [:batch_create, :batch_show]
  before_action :check_queue_size, only: [:create, :batch_create]
  before_action :check_requested_fields, except: [:batch_create] # Fields are ignored in batch_create
  before_action :set_base64_encoded

  def index
    page = params[:page].nil? ? 1 : params[:page].to_i
    per_page = params[:per_page].nil? ? Submission.per_page : params[:per_page].to_i

    if page <= 0
      render json: { error: "invalid page: #{page}" }, status: :bad_request
      return
    elsif per_page <= 0
      render json: { error: "invalid per_page: #{per_page}" }, status: :bad_request
      return
    elsif per_page > Config::MAX_PER_PAGE
      per_page = Config::MAX_PER_PAGE
    end

    columns = SubmissionBlueprint.db_columns_for(@requested_fields)
    submissions = Submission.select(columns).paginate(page: page, per_page: per_page)
    serialized_submissions = SubmissionBlueprint.render_collection(
      submissions, fields: @requested_fields, base64_encoded: @base64_encoded
    )

    render body: Oj.dump({
      submissions: serialized_submissions,
      meta: pagination_dict(submissions)
    }), content_type: "application/json"
  rescue Encoding::UndefinedConversionError
    render json: {
      error: "some attributes for one or more submissions cannot be converted to UTF-8, use base64_encoded=true query parameter"
    }, status: :bad_request
  end

  def destroy
    unless Config::ENABLE_SUBMISSION_DELETE
      render json: { error: "delete not allowed" }, status: :bad_request
      return
    end

    submission = Submission.find_by!(token: params[:token])
    if submission.status_id == Status.queue.id || submission.status_id == Status.process.id
      status = submission.status
      render json: {
        error: "submission cannot be deleted because its status is #{status.id} (#{status.name})"
      }, status: :bad_request
      return
    end

    submission.delete
    Rails.cache.delete(cache_key_for(submission.token))

    # Forcing base64_encoded=true guarantees caller receives requested data after delete.
    render body: SubmissionBlueprint.render(submission, fields: @requested_fields, base64_encoded: true),
           content_type: "application/json"
  end

  def show
    token = params[:token]
    raw_attrs = if Config::SUBMISSION_CACHE_DURATION > 0
                  Rails.cache.fetch(
                    cache_key_for(token),
                    expires_in: Config::SUBMISSION_CACHE_DURATION,
                    race_condition_ttl: 0.1 * Config::SUBMISSION_CACHE_DURATION
                  ) do
                    SubmissionBlueprint.raw_attributes_for_cache(Submission.find_by!(token: token))
                  end
                else
                  SubmissionBlueprint.raw_attributes_for_cache(Submission.find_by!(token: token))
                end

    render body: SubmissionBlueprint.render(raw_attrs, fields: @requested_fields, base64_encoded: @base64_encoded),
           content_type: "application/json"
  rescue Encoding::UndefinedConversionError
    render_conversion_error(:bad_request)
  end

  def batch_show
    tokens = (request.headers[:tokens] || params[:tokens]).to_s.strip.split(",")

    if tokens.length > Config::MAX_SUBMISSION_BATCH_SIZE
      render json: {
        error: "number of submissions in a batch should be less than or equal to #{Config::MAX_SUBMISSION_BATCH_SIZE}"
      }, status: :bad_request
      return
    elsif tokens.empty?
      render json: {
        error: "there should be at least one submission in a batch"
      }, status: :bad_request
      return
    end

    columns = (SubmissionBlueprint.db_columns_for(@requested_fields) | [:token])
    existing_submissions = Submission.where(token: tokens).select(columns).index_by(&:token)

    submissions = tokens.map do |token|
      record = existing_submissions[token]
      next nil unless record

      SubmissionBlueprint.as_hash(record, fields: @requested_fields, base64_encoded: @base64_encoded)
    end

    render body: Oj.dump({ submissions: submissions }), content_type: "application/json"
  rescue Encoding::UndefinedConversionError
    render json: {
      error: "some attributes for one or more submissions cannot be converted to UTF-8, use base64_encoded=true query parameter"
    }, status: :bad_request
  end

  def create
    submission = Submission.new(submission_params(params))
    submission.mark_queued_attributes!

    if save_with_token_retry(submission)
      IsolateJob.perform_later(submission.id)
      if @wait
        begin
          IsolateRunner.perform_now(submission, enqueue: false)
          submission.reload
          render body: SubmissionBlueprint.render(submission, fields: @requested_fields, base64_encoded: @base64_encoded),
                 status: :created,
                 content_type: "application/json"
        rescue Encoding::UndefinedConversionError
          render_conversion_error(:created, submission.token)
        end
      else
        render body: Oj.dump({ token: submission.token }), status: :created, content_type: "application/json"
      end
    else
      render json: submission.errors, status: :unprocessable_entity
    end
  end

  # Batch Create does not support sync (wait=true) mode.
  def batch_create
    raw_submissions = params[:submissions]
    number_of_submissions = raw_submissions.is_a?(Array) ? raw_submissions.size : 0

    if number_of_submissions > Config::MAX_SUBMISSION_BATCH_SIZE
      render json: {
        error: "number of submissions in a batch should be less than or equal to #{Config::MAX_SUBMISSION_BATCH_SIZE}"
      }, status: :bad_request
      return
    elsif number_of_submissions == 0
      render json: {
        error: "there should be at least one submission in a batch"
      }, status: :bad_request
      return
    end

    response = []
    jobs_to_enqueue = []
    has_valid_submission = false

    begin
      raw_submissions.each do |p|
        unless p.respond_to?(:permit)
          response << { error: "invalid submission item" }
          next
        end

        submission = Submission.new(submission_params(p))
        submission.mark_queued_attributes!
        if save_with_token_retry(submission)
          jobs_to_enqueue << IsolateJob.new(submission.id)
          response << { token: submission.token }
          has_valid_submission = true
        else
          response << submission.errors
        end
      end
    ensure
      ActiveJob.perform_all_later(jobs_to_enqueue) unless jobs_to_enqueue.empty?
    end

    render body: Oj.dump(response),
           status: has_valid_submission ? :created : :unprocessable_entity,
           content_type: "application/json"
  end

  private

  def cache_key_for(token)
    "submission/#{token}"
  end

  def save_with_token_retry(submission)
    retried = false
    begin
      submission.save
    rescue ActiveRecord::RecordNotUnique
      raise if retried

      retried = true
      submission.token = SecureRandom.uuid
      retry
    end
  end

  def submission_params(p)
    permitted = p.permit(
      :source_code,
      :language_id,
      :compiler_options,
      :command_line_arguments,
      :number_of_runs,
      :stdin,
      :expected_output,
      :cpu_time_limit,
      :cpu_extra_time,
      :wall_time_limit,
      :memory_limit,
      :stack_limit,
      :max_processes_and_or_threads,
      :enable_per_process_and_thread_time_limit,
      :enable_per_process_and_thread_memory_limit,
      :max_file_size,
      :redirect_stderr_to_stdout,
      :callback_url,
      :additional_files,
      :enable_network
    )

    permitted[:additional_files] = Base64Service.decode(permitted[:additional_files]) if permitted.key?(:additional_files)

    if @base64_encoded
      permitted[:source_code] = Base64Service.decode(permitted[:source_code]) if permitted.key?(:source_code)
      permitted[:stdin] = Base64Service.decode(permitted[:stdin]) if permitted.key?(:stdin)
      permitted[:expected_output] = Base64Service.decode(permitted[:expected_output]) if permitted.key?(:expected_output)
    end

    permitted
  end

  def check_wait
    @wait = params[:wait] == "true"
    if @wait && !Config::ENABLE_WAIT_RESULT
      render json: { error: "wait not allowed" }, status: :bad_request
    end
  end

  def check_batched_submissions
    unless Config::ENABLE_BATCHED_SUBMISSIONS
      render json: { error: "batched submissions are not allowed" }, status: :bad_request
    end
  end

  def check_queue_size
    batch_size = params[:submissions].is_a?(Array) ? params[:submissions].size : 1
    if Sidekiq::Queue.new(IsolateJob.queue_name).size + batch_size > Config::MAX_QUEUE_SIZE
      render json: { error: "queue is full" }, status: :service_unavailable
    end
  end

  def check_requested_fields
    fields_service = Fields::Submission.new(params[:fields])
    if fields_service.has_invalid_fields?
      render json: { error: "invalid fields: [#{fields_service.invalid_fields.join(", ")}]" }, status: :bad_request
      return
    end
    @requested_fields = fields_service.requested_fields
  end

  def set_base64_encoded
    @base64_encoded = if Config::DISABLE_IMPLICIT_BASE64_ENCODING
                        params[:base64_encoded] == "true"
                      else
                        params[:base64_encoded] != "false"
                      end
  end

  def render_conversion_error(status, token = nil)
    response_json = {
      error: "some attributes for this submission cannot be converted to UTF-8, use base64_encoded=true query parameter"
    }
    response_json[:token] = token if token

    render json: response_json, status: status
  end
end
