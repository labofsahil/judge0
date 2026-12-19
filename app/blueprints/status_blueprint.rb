class StatusBlueprint < Blueprinter::Base
  field :id
  field :description do |status|
    status.name
  end
end
