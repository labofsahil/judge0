class StatusesController < ApplicationController
  # Status is an immutable in-memory enum, so pre-serialize its JSON payload once.
  STATUSES_JSON = StatusBlueprint.render(Status.all).freeze

  def index
    render body: STATUSES_JSON, content_type: "application/json"
  end
end
