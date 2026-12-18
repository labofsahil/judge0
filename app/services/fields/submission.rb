module Fields
  class Submission
    UNIVERSAL_FIELD = :*

    attr_reader :requested_fields, :invalid_fields

    def initialize(fields)
      @invalid_fields = []

      if fields.nil? || fields.empty?
        @requested_fields = default_fields
        return
      end

      if fields == "*"
        @requested_fields = available_fields
        return
      end

      parsed = fields.to_s.split(",").map!(&:to_sym)
      has_wildcard = false
      valid = []

      parsed.each do |field|
        if field == UNIVERSAL_FIELD
          has_wildcard = true
        elsif available_field_set.include?(field)
          valid << field
        else
          @invalid_fields << field
        end
      end

      @requested_fields = if has_wildcard
                            available_fields
                          elsif valid.empty?
                            default_fields
                          else
                            valid
                          end
    end

    def has_invalid_fields?
      !@invalid_fields.empty?
    end

    def available_fields
      SubmissionBlueprint.available_fields
    end

    def available_field_set
      SubmissionBlueprint.available_field_set
    end

    def default_fields
      SubmissionBlueprint.default_fields
    end
  end
end
