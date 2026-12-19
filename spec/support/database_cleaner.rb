require 'database_cleaner/active_record'

RSpec.configure do |config|
  config.use_transactional_fixtures = false

  config.before(:suite) do
    DatabaseCleaner.clean_with(:truncation)
  end

  config.before(:each) do
    DatabaseCleaner.strategy = :transaction
  end

  config.before(:each) do
    DatabaseCleaner.start
    Rails.cache.clear if Rails.cache.respond_to?(:clear)
    JsonCache.clear_l1! if defined?(JsonCache)
    Language.clear_cache! if defined?(Language)
  end

  config.after(:each) do
    DatabaseCleaner.clean
    JsonCache.clear_l1! if defined?(JsonCache)
    Language.clear_cache! if defined?(Language)
  end
end
