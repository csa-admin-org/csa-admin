# frozen_string_literal: true

ActiveAdmin.register_page "Updates" do
  menu false

  breadcrumb do
    if year
      [ link_to(t("active_admin.site_footer.updates"), updates_path, data: { turbo_prefetch: false }) ]
    end
  end

  content title: proc {
    if year
      t("active_admin.page.index.updates_year_title", year: year)
    else
      t("active_admin.site_footer.updates")
    end
  } do
    if year
      para t("active_admin.page.index.updates_year_explanation_html", year: year), class: "description is-loose"
    else
      para t("active_admin.page.index.updates_explanation_html"), class: "description is-loose"
    end

    div id: "updates", class: "content-page" do
      updates.each do |update|
        render "active_admin/updates/update", update: update, unread: unread_names.include?(update.name)
      end
    end

    if year
      div class: "updates-footer" do
        text_node link_to(updates_path, class: "btn btn-sm", data: { turbo_prefetch: false }) {
          icon("arrow-left", class: "icon-3-5", aria_hidden: true) +
            content_tag(:span, t("active_admin.page.index.updates_all"))
        }
      end
    elsif next_offset
      render "active_admin/updates/show_more", next_offset: next_offset
    end
  end

  controller do
    before_action :load_updates
    before_action :set_unread_names
    helper_method :year, :updates, :next_offset, :unread_names

    def index
      respond_to do |format|
        format.html do
          mark_as_read
          super()
        end
        format.turbo_stream { render "active_admin/updates/index" } if year.nil?
      end
    end

    private

    attr_reader :year, :updates, :next_offset, :unread_names

    def load_updates
      if (year_param = request.path_parameters[:year]).present?
        @year = Integer(year_param, 10)
        @updates = Update.for_year(@year)
        raise ActiveRecord::RecordNotFound if @updates.empty?
      else
        all_updates = Update.all
        @offset = [ params[:offset].to_s.to_i, 0 ].max
        @updates = all_updates[@offset, Update::PER_PAGE] || []
        @next_offset = @offset + Update::PER_PAGE if @offset + Update::PER_PAGE < all_updates.size
      end
    rescue ArgumentError, TypeError
      raise ActiveRecord::RecordNotFound
    end

    def set_unread_names
      @unread_names = Update.unread_names(current_admin)
    end

    def mark_as_read
      return unless viewing_latest_updates?

      Update.mark_as_read!(current_admin)
    end

    def viewing_latest_updates?
      (year.nil? && @offset.zero?) || year == Update.years.first
    end
  end
end
