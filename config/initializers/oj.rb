require "oj"
require "blueprinter"

Oj.default_options = { mode: :rails, time_format: :ruby }

# Plug Oj into ActiveSupport JSON encoding (render json:, serializers, cache).
Oj.optimize_rails

# Use Oj directly inside Blueprinter for minimal-allocation JSON dumping.
Blueprinter.configure do |config|
  config.generator = Oj
  config.method = :dump
end
