module JsonCache
  @mutex = Mutex.new
  @l1_store = {}

  def self.fetch(key, expires_in:, l1_ttl: 0, race_condition_ttl: 5)
    if l1_ttl > 0
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      entry = @l1_store[key]
      return entry[0] if entry && now < entry[1]
    end

    json = if expires_in && expires_in > 0
             Rails.cache.fetch(key, expires_in: expires_in, race_condition_ttl: race_condition_ttl) do
               yield
             end
           else
             yield
           end

    if l1_ttl > 0
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @mutex.synchronize do
        @l1_store[key] = [json.freeze, now + l1_ttl]
      end
    end

    json
  end

  def self.delete(key)
    @mutex.synchronize { @l1_store.delete(key) }
    Rails.cache.delete(key)
  end

  def self.clear_l1!
    @mutex.synchronize { @l1_store.clear }
  end
end
