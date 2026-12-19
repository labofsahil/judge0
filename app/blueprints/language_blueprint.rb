class LanguageBlueprint < Blueprinter::Base
  identifier :id
  fields :name, :is_archived, :source_file, :compile_cmd, :run_cmd
end
