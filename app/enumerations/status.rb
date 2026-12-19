class Status
  attr_reader :id, :name

  def initialize(id:, name:)
    @id = id
    @name = name.freeze
    freeze
  end

  def ==(other)
    other.is_a?(Status) && other.id == id
  end

  alias eql? ==

  def hash
    id.hash
  end

  def to_h
    { id: id, description: name }
  end

  VALUES = {
    queue:   new(id: 1,  name: 'In Queue'),
    process: new(id: 2,  name: 'Processing'),
    ac:      new(id: 3,  name: 'Accepted'),
    wa:      new(id: 4,  name: 'Wrong Answer'),
    tle:     new(id: 5,  name: 'Time Limit Exceeded'),
    ce:      new(id: 6,  name: 'Compilation Error'),
    sigsegv: new(id: 7,  name: 'Runtime Error (SIGSEGV)'),
    sigxfsz: new(id: 8,  name: 'Runtime Error (SIGXFSZ)'),
    sigfpe:  new(id: 9,  name: 'Runtime Error (SIGFPE)'),
    sigabrt: new(id: 10, name: 'Runtime Error (SIGABRT)'),
    nzec:    new(id: 11, name: 'Runtime Error (NZEC)'),
    other:   new(id: 12, name: 'Runtime Error (Other)'),
    boxerr:  new(id: 13, name: 'Internal Error'),
    exeerr:  new(id: 14, name: 'Exec Format Error')
  }.freeze

  ALL = VALUES.values.freeze
  BY_ID = ALL.each_with_object({}) { |status, map| map[status.id] = status }.freeze

  VALUES.each do |key, status|
    define_singleton_method(key) { status }
  end

  def self.all
    ALL
  end

  def self.find_by(id:)
    return nil if id.nil?

    BY_ID[id.to_i]
  end

  def self.find_runtime_error_by_status_code(status_code)
    case status_code.to_i
    when 11 then sigsegv
    when 25 then sigxfsz
    when 8  then sigfpe
    when 6  then sigabrt
    else other
    end
  end

  def self.model_name
    @model_name ||= ActiveModel::Name.new(self)
  end
end
