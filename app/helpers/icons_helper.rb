# frozen_string_literal: true

module IconsHelper
  # Inline SVG parses the file with Nokogiri on every call. Icon markup depends
  # only on the file and the options, so reuse the HTML for the life of the process.
  SVG_CACHE = Concurrent::Map.new

  def icon(name, options = {})
    cached_inline_svg("icons/#{name}.svg", options)
  end

  def simpleicons(name, options = {})
    cached_inline_svg("simpleicons/#{name}.svg", options)
  end

  private

  def cached_inline_svg(filename, options)
    SVG_CACHE.fetch_or_store(inline_svg_cache_key(filename, options)) do
      inline_svg_tag(filename, options)
    end
  end

  def inline_svg_cache_key(filename, options)
    key = [ filename, options.deep_dup ]
    key << inline_svg_mtime(filename) if Rails.env.local?
    key
  end

  def inline_svg_mtime(filename)
    path = Rails.application.assets.load_path.find(filename)&.path
    path.mtime if path&.exist?
  end
end
