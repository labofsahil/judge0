module SystemInfo
  def self.sys_info
    @sys_info ||= cpu_info.merge(mem_info).freeze
  end

  def self.cpu_info
    @cpu_info ||= `lscpu 2>/dev/null`.lines(chomp: true).each_with_object({}) do |line, hash|
      key, value = line.split(":", 2)
      hash[key.strip] = value.strip if key && value
    end.freeze
  end

  def self.mem_info
    @mem_info ||= `free -h 2>/dev/null`.lines(chomp: true).drop(1).each_with_object({}) do |line, hash|
      key, value = line.split(":", 2)
      hash[key.strip] = value.split.first.strip if key && value
    end.without("-/+ buffers/cache").freeze
  end
end
