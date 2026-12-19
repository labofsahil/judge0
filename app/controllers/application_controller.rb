class ApplicationController < SessionsController
  private

  def pagination_dict(collection)
    {
      current_page: collection.current_page.to_i,
      next_page: collection.next_page&.to_i,
      prev_page: collection.previous_page&.to_i,
      total_pages: collection.total_pages.to_i,
      total_count: collection.total_entries.to_i
    }
  end
end
