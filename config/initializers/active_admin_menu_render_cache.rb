# frozen_string_literal: true

# ActiveAdmin walks the menu more than once per page (visibility, sort, desktop
# links, mobile links) and re-runs each item's label and url procs every time.
module ActiveAdmin::MenuRenderCache
  private

  def menu_render_cache(context, key)
    store = menu_render_store(context)
    return yield unless store

    cache_key = [ object_id, key ]
    return store[cache_key] if store.key?(cache_key)

    store[cache_key] = yield
  end

  def menu_render_store(context)
    return if context.nil? || equal?(context)
    return unless context.respond_to?(:instance_variable_set)

    context.instance_variable_get(:@_menu_render_cache) ||
      context.instance_variable_set(:@_menu_render_cache, {})
  end
end

module ActiveAdmin::MenuItemRenderCache
  include ActiveAdmin::MenuRenderCache

  def label(context = nil)
    menu_render_cache(context, :label) { super }
  end

  def url(context = nil)
    menu_render_cache(context, :url) { super }
  end
end

module ActiveAdmin::MenuItemsRenderCache
  include ActiveAdmin::MenuRenderCache

  def items(context = nil)
    menu_render_cache(context, :items) { super }
  end
end

ActiveAdmin::MenuItem.prepend(ActiveAdmin::MenuItemRenderCache)
ActiveAdmin::Menu::MenuNode.prepend(ActiveAdmin::MenuItemsRenderCache)
