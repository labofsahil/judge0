desc "Clear cache."

namespace :judge0 do
  task :clear_cache => :environment do
    Rails.cache.clear
    JsonCache.clear_l1! if defined?(JsonCache)
    Language.clear_cache! if defined?(Language)
  end
end
