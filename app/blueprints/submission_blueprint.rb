class SubmissionBlueprint < Blueprinter::Base
  DEFAULT_FIELDS = [
    :token,
    :time,
    :memory,
    :stdout,
    :stderr,
    :compile_output,
    :message,
    :status
  ].freeze

  BASE64_COLUMNS = Submission::BASE64_COLUMNS.map(&:to_sym).freeze
  BASE64_COLUMN_SET = BASE64_COLUMNS.to_set.freeze

  def self.default_fields
    DEFAULT_FIELDS
  end

  def self.available_fields
    @available_fields ||= ((Submission.column_names + ["status", "language"] - ["id"]).map(&:to_sym)).freeze
  end

  def self.available_field_set
    @available_field_set ||= available_fields.to_set.freeze
  end

  def self.field_to_db_columns
    @field_to_db_columns ||= available_fields.each_with_object({}) do |field, map|
      map[field] = case field
                   when :status then [:status_id]
                   when :language then [:language_id]
                   else [field]
                   end
    end.freeze
  end

  def self.db_columns_for(fields)
    mapping = field_to_db_columns
    cols = []
    fields.each do |field|
      mapped = mapping[field]
      cols.concat(mapped) if mapped
    end
    cols.uniq!
    cols
  end

  # Serializes either an ActiveRecord Submission or a raw attribute Hash (keyed by String or Symbol)
  # to a plain Ruby Hash with exact Judge0 field semantics and Base64 wire format.
  def self.as_hash(record, fields: DEFAULT_FIELDS, base64_encoded: true)
    hash_mode = record.is_a?(Hash)
    out = {}

    fields.each do |field|
      case field
      when :status
        sid = hash_mode ? (record["status_id"] || record[:status_id]) : record.status_id
        st = Status.find_by(id: sid)
        out["status"] = st ? { "id" => st.id, "description" => st.name } : nil
      when :language
        lid = hash_mode ? (record["language_id"] || record[:language_id]) : record.language_id
        lang = Language.cached_find(lid)
        out["language"] = lang ? { "id" => lang.id, "name" => lang.name } : nil
      when :message
        raw = hash_mode ? (record.key?("message") ? record["message"] : record[:message]) : record.message
        out["message"] = (base64_encoded && raw) ? Base64Service.encode(raw) : raw
      when :additional_files
        raw = hash_mode ? (record.key?("additional_files") ? record["additional_files"] : record[:additional_files]) : record.additional_files
        out["additional_files"] = Base64Service.encode(raw)
      when :source_code, :stdin, :expected_output, :stdout, :stderr, :compile_output
        key = field.to_s
        raw = hash_mode ? (record.key?(key) ? record[key] : record[field]) : record[key]
        out[key] = base64_encoded ? raw : Base64Service.decode(raw)
      else
        key = field.to_s
        out[key] = hash_mode ? (record.key?(key) ? record[key] : record[field]) : record.public_send(field)
      end
    end

    out
  end

  def self.render(record, fields: DEFAULT_FIELDS, base64_encoded: true)
    Oj.dump(as_hash(record, fields: fields, base64_encoded: base64_encoded))
  end

  def self.render_collection(records, fields: DEFAULT_FIELDS, base64_encoded: true)
    records.map { |record| as_hash(record, fields: fields, base64_encoded: base64_encoded) }
  end

  def self.render_collection_json(records, fields: DEFAULT_FIELDS, base64_encoded: true)
    Oj.dump(render_collection(records, fields: fields, base64_encoded: base64_encoded))
  end

  def self.raw_attributes_for_cache(record)
    attrs = record.attributes
    attrs.delete("id")
    attrs
  end
end
