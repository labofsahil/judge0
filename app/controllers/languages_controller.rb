class LanguagesController < ApplicationController
  CACHE_TTL = Integer(ENV.fetch("LANGUAGES_CACHE_TTL", 60))
  L1_TTL = Integer(ENV.fetch("LANGUAGES_L1_CACHE_TTL", 5))

  def index
    json = JsonCache.fetch("judge0/languages/index", expires_in: CACHE_TTL, l1_ttl: L1_TTL) do
      # Preserve documented alphabetical-by-name ordering from Language.default_scope.
      rows = Language.pluck(:id, :name)
      Oj.dump(rows.map { |id, name| { id: id, name: name } })
    end
    render body: json, content_type: "application/json"
  end

  def all
    json = JsonCache.fetch("judge0/languages/all", expires_in: CACHE_TTL, l1_ttl: L1_TTL) do
      rows = Language.unscoped.order(:name).pluck(:id, :name, :is_archived)
      Oj.dump(rows.map { |id, name, archived| { id: id, name: name, is_archived: archived } })
    end
    render body: json, content_type: "application/json"
  end

  def show
    lang_id = Integer(params[:id])
    json = JsonCache.fetch("judge0/languages/#{lang_id}", expires_in: CACHE_TTL, l1_ttl: L1_TTL) do
      LanguageBlueprint.render(Language.unscoped.find(lang_id))
    end
    render body: json, content_type: "application/json"
  rescue ArgumentError, TypeError
    raise ActiveRecord::RecordNotFound, "Couldn't find Language with 'id'=#{params[:id]}"
  end
end
