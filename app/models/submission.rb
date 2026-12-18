class Submission < ApplicationRecord
  validates :source_code, presence: true, unless: -> { is_project }
  validates :source_code, absence: true, if: -> { is_project }
  validates :additional_files, presence: true, if: -> { is_project }
  validates :language_id, presence: true
  validates :number_of_runs,
            numericality: { greater_than: 0, less_than_or_equal_to: Config::MAX_NUMBER_OF_RUNS }
  validates :cpu_time_limit,
            numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: Config::MAX_CPU_TIME_LIMIT }
  validates :cpu_extra_time,
            numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: Config::MAX_CPU_EXTRA_TIME }
  validates :wall_time_limit,
            numericality: { greater_than_or_equal_to: 1, less_than_or_equal_to: Config::MAX_WALL_TIME_LIMIT }
  validates :memory_limit,
            numericality: { greater_than_or_equal_to: 2048, less_than_or_equal_to: Config::MAX_MEMORY_LIMIT }
  validates :stack_limit,
            numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: Config::MAX_STACK_LIMIT }
  validates :max_processes_and_or_threads,
            numericality: { greater_than: 0, less_than_or_equal_to: Config::MAX_MAX_PROCESSES_AND_OR_THREADS }
  validates :enable_per_process_and_thread_time_limit,
            inclusion: { in: [false], message: "this option cannot be enabled" },
            unless: -> { Config::ALLOW_ENABLE_PER_PROCESS_AND_THREAD_TIME_LIMIT }
  validates :enable_per_process_and_thread_memory_limit,
            inclusion: { in: [false], message: "this option cannot be enabled" },
            unless: -> { Config::ALLOW_ENABLE_PER_PROCESS_AND_THREAD_MEMORY_LIMIT }
  validates :max_file_size,
            numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: Config::MAX_MAX_FILE_SIZE }
  validates :compiler_options, length: { maximum: 512 }
  validates :command_line_arguments, length: { maximum: 512 }
  validate :language_existence, :compiler_options_allowed,
           :command_line_arguments_allowed, :callbacks_allowed,
           :additional_files_allowed, :network_allowed

  before_create :generate_token
  before_validation :set_defaults

  default_scope { order(created_at: :desc) }

  self.per_page = 20

  BASE64_COLUMNS = %w[source_code stdin stdout expected_output stderr compile_output].freeze
  ALLOWED_LANGUAGES_PREFIXES = Config::ALLOWED_LANGUAGES_FOR_COMPILER_OPTIONS.map { |s| "#{s} " }.freeze
  ALLOWED_LANGUAGES_MESSAGE = if ALLOWED_LANGUAGES_PREFIXES.size > 1
    "#{ALLOWED_LANGUAGES_PREFIXES[0..-2].map(&:strip).join(', ')} and #{ALLOWED_LANGUAGES_PREFIXES[-1].strip}"
  else
    ALLOWED_LANGUAGES_PREFIXES.first&.strip
  end.freeze

  BASE64_COLUMNS.each do |col|
    decoded_ivar = :"@decoded_#{col}"
    dirty_ivar = :"@decoded_#{col}_dirty"

    define_method(col) do
      return instance_variable_get(decoded_ivar) if instance_variable_defined?(decoded_ivar) && !instance_variable_get(dirty_ivar)

      instance_variable_set(dirty_ivar, false)
      instance_variable_set(decoded_ivar, Base64Service.decode(self[col]))
    end

    define_method("#{col}=") do |value|
      instance_variable_set(dirty_ivar, true)
      instance_variable_set(decoded_ivar, nil)
      super(value)
      self[col] = Base64Service.encode(self[col])
    end
  end

  def reload(*)
    BASE64_COLUMNS.each do |col|
      remove_instance_variable(:"@decoded_#{col}") if instance_variable_defined?(:"@decoded_#{col}")
      remove_instance_variable(:"@decoded_#{col}_dirty") if instance_variable_defined?(:"@decoded_#{col}_dirty")
    end
    remove_instance_variable(:@cached_language) if instance_variable_defined?(:@cached_language)
    remove_instance_variable(:@cached_language_id) if instance_variable_defined?(:@cached_language_id)
    super
  end

  def language
    return @cached_language if defined?(@cached_language) && @cached_language_id == language_id

    @cached_language_id = language_id
    @cached_language = Language.cached_find(language_id)
  end

  def status
    Status.find_by(id: status_id)
  end

  def status=(status)
    self.status_id = status&.id
  end

  def is_project
    language&.is_project || false
  end

  def mark_queued_attributes!
    self.status_id = Status.queue.id
    self.queued_at = Time.current
    self.queue_host = ENV["HOSTNAME"]
  end

  private

  def language_existence
    if !language
      errors.add(:language_id, "language with id #{language_id} doesn't exist")
    elsif language.is_archived
      errors.add(:language_id, "language with id #{language_id} is archived and cannot be used anymore")
    end
  end

  def compiler_options_allowed
    return if compiler_options.blank?

    unless Config::ENABLE_COMPILER_OPTIONS
      errors.add(:compiler_options, "setting compiler options is not allowed")
      return
    end

    if language && language.compile_cmd.nil?
      errors.add(:compiler_options, "setting compiler options is only allowed for compiled languages")
      return
    end

    if language && ALLOWED_LANGUAGES_PREFIXES.present? && !language.name.start_with?(*ALLOWED_LANGUAGES_PREFIXES)
      errors.add(:compiler_options, "setting compiler options is only allowed for #{ALLOWED_LANGUAGES_MESSAGE}")
    end
  end

  def command_line_arguments_allowed
    return if command_line_arguments.blank?

    unless Config::ENABLE_COMMAND_LINE_ARGUMENTS
      errors.add(:command_line_arguments, "setting command line arguments is not allowed")
    end
  end

  def callbacks_allowed
    return if callback_url.blank?

    unless Config::ENABLE_CALLBACKS
      errors.add(:callback_url, "setting callback is not allowed")
    end
  end

  def additional_files_allowed
    return if additional_files.blank?

    unless Config::ENABLE_ADDITIONAL_FILES
      errors.add(:additional_files, "setting additional files is not allowed")
    end
  end

  def network_allowed
    return if enable_network.blank?

    unless Config::ALLOW_ENABLE_NETWORK
      errors.add(:enable_network, "enabling network is not allowed")
    end
  end

  def generate_token
    self.token ||= SecureRandom.uuid
  end

  def set_defaults
    self.status_id ||= Status.queue.id
    self.number_of_runs ||= Config::NUMBER_OF_RUNS
    self.cpu_time_limit ||= Config::CPU_TIME_LIMIT
    self.cpu_extra_time ||= Config::CPU_EXTRA_TIME
    self.wall_time_limit ||= Config::WALL_TIME_LIMIT
    self.memory_limit ||= Config::MEMORY_LIMIT
    self.stack_limit ||= Config::STACK_LIMIT
    self.max_processes_and_or_threads ||= Config::MAX_PROCESSES_AND_OR_THREADS
    self.enable_per_process_and_thread_time_limit = NilValue.value_or_default(
      self.enable_per_process_and_thread_time_limit,
      Config::ENABLE_PER_PROCESS_AND_THREAD_TIME_LIMIT
    )
    self.enable_per_process_and_thread_memory_limit = NilValue.value_or_default(
      self.enable_per_process_and_thread_memory_limit,
      Config::ENABLE_PER_PROCESS_AND_THREAD_MEMORY_LIMIT
    )
    self.max_file_size ||= Config::MAX_FILE_SIZE
    self.redirect_stderr_to_stdout = NilValue.value_or_default(
      self.redirect_stderr_to_stdout,
      Config::REDIRECT_STDERR_TO_STDOUT
    )
    self.enable_network = NilValue.value_or_default(
      self.enable_network,
      Config::ENABLE_NETWORK
    )
  end
end
