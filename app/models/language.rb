class Language < ApplicationRecord
  CACHE_TTL_SECONDS = Integer(ENV.fetch("LANGUAGES_CACHE_TTL", 60))

  CachedLanguage = Struct.new(:id, :name, :is_archived, :source_file, :compile_cmd, :run_cmd, :is_project, keyword_init: true) do
    def summary
      { id: id, name: name }.freeze
    end

    def ==(other)
      return id == other.id if other.is_a?(Language)

      super
    end
  end

  validates :name, presence: true
  validates :source_file, :run_cmd, presence: true, unless: -> { is_project }
  default_scope { where(is_archived: false).order(name: :asc) }

  after_commit :clear_language_cache

  @cache_mutex = Mutex.new
  @cache_expires_at = 0.0
  @cached_by_id = nil

  def is_project
    name == "Multi-file program"
  end

  def to_cached_language
    CachedLanguage.new(
      id: id,
      name: name,
      is_archived: is_archived,
      source_file: source_file,
      compile_cmd: compile_cmd,
      run_cmd: run_cmd,
      is_project: is_project
    ).freeze
  end

  def self.cached_map
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    cached = @cached_by_id
    return cached if cached && now < @cache_expires_at

    @cache_mutex.synchronize do
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      return @cached_by_id if @cached_by_id && now < @cache_expires_at

      map = {}
      unscoped.pluck(:id, :name, :is_archived, :source_file, :compile_cmd, :run_cmd).each do |id, name, is_archived, source_file, compile_cmd, run_cmd|
        map[id] = CachedLanguage.new(
          id: id,
          name: name,
          is_archived: is_archived,
          source_file: source_file,
          compile_cmd: compile_cmd,
          run_cmd: run_cmd,
          is_project: name == "Multi-file program"
        ).freeze
      end
      @cached_by_id = map.freeze
      @cache_expires_at = now + CACHE_TTL_SECONDS
      @cached_by_id
    end
  end

  def self.cached_find(id)
    return nil if id.nil?

    int_id = id.to_i
    found = cached_map[int_id]
    return found if found

    # Handle newly inserted languages outside the current worker's cache.
    record = unscoped.find_by(id: int_id)
    return nil unless record

    clear_cache!
    record.to_cached_language
  end

  def self.clear_cache!
    @cache_mutex.synchronize do
      @cached_by_id = nil
      @cache_expires_at = 0.0
    end
  end

  private

  def clear_language_cache
    self.class.clear_cache!
  end
end
