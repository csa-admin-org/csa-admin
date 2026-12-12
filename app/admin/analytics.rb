# frozen_string_literal: true

ActiveAdmin.register_page "Analytics" do
  menu false

  breadcrumb do
    [ t("active_admin.site_header.analytics") ]
  end

  content title: proc {
    page = params[:id]
    if page.present? && Analytics.pages.map(&:to_s).include?(page)
      Analytics::PAGES.fetch(page.to_sym).title
    else
      t("active_admin.site_header.analytics")
    end
  } do
    page = controller.analytics_page
    charts = controller.analytics_charts
    sections = controller.analytics_sections

    div class: "mobile-drawer mobile-drawer-pages", data: {
      controller: "mobile-drawer",
      action: "keydown.esc@window->mobile-drawer#close keydown.tab@window->mobile-drawer#trapFocus keydown.shift+tab@window->mobile-drawer#trapFocus turbo:before-cache@document->mobile-drawer#prepareCache"
    } do
      button \
        type: "button",
        class: "mobile-drawer-pages-btn",
        data: { "mobile-drawer-target": "trigger", action: "mobile-drawer#open" },
        aria: {
          expanded: "false",
          controls: "mobile-drawer-analytics-panel",
          label: t("active_admin.shared.sidebar_section.pages")
        } do
        icon "square-menu", class: "icon-5", aria_hidden: true
      end

      div \
        class: "mobile-drawer-overlay is-hidden",
        data: {
          "mobile-drawer-target": "overlay",
          action: "click->mobile-drawer#closeOnOutside"
        } do
        div \
          id: "mobile-drawer-analytics-panel",
          class: "mobile-drawer-panel",
          role: "dialog",
          tabindex: "-1",
          aria: { modal: "true", labelledby: "mobile-drawer-analytics-title" },
          data: { "mobile-drawer-target": "panel" } do
          div class: "admin-drawer-header" do
            h3 t("active_admin.shared.sidebar_section.pages"),
              id: "mobile-drawer-analytics-title",
              class: "admin-drawer-title"
            button \
              type: "button",
              data: { "mobile-drawer-target": "close", action: "mobile-drawer#close" },
              class: "admin-drawer-close",
              aria: { label: t("accessibility.active_admin.close") } do
              icon "x", class: "admin-drawer-close-icon", aria_hidden: true
            end
          end

          div class: "admin-drawer-menu" do
            analytics_menu self,
              current_page: page,
              sections: sections,
              link_data: { data: { action: "click->mobile-drawer#navigate" } }
          end
        end
      end
    end

    analytics = controller.analytics
    if analytics.empty?
      panel analytics_page_title(page), icon: analytics_page_icon(page) do
        div class: "missing-data" do
          text_node t("analytics.empty.#{page}")
        end
      end
    else
      div data: analytics_headlines_data do
        div class: "panel analytics-headlines-panel" do
          div class: "panel-body" do
            text_node analytics_year_label
            ul class: "counts analytics-counts" do
              analytics_headline_items.each do |item|
                li { text_node item }
              end
            end
          end
        end

        div class: "analytics-charts" do
          charts.each do |chart|
            panel chart.title, id: chart.id, class: "settings-anchor", icon: chart.icon do
              text_node analytics_chart_html(chart)
            end
          end
        end
      end
    end
  end

  sidebar :pages, only: :index do
    side_panel t(".pages") do
      analytics_menu self,
        current_page: controller.analytics_page,
        sections: controller.analytics_sections
    end
  end

  controller do
    helper_method :analytics_page, :analytics, :analytics_charts, :analytics_sections

    before_action do
      pages = Analytics.pages
      page = params[:id].presence
      next if page && pages.map(&:to_s).include?(page)

      redirect_to analytics_page_path(pages.first)
    end

    def analytics_page
      params[:id].to_sym
    end

    def analytics
      @analytics ||= Analytics.for(analytics_page)
    end

    def analytics_charts
      return [] unless analytics
      return [] if analytics.empty?

      @analytics_charts ||= analytics.charts
    end

    def analytics_sections
      helpers.analytics_section_links(analytics_charts)
    end
  end
end
