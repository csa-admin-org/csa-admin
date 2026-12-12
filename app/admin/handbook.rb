# frozen_string_literal: true

ActiveAdmin.register_page "Handbook" do
  menu false

  breadcrumb do
    [ t("active_admin.site_header.handbook") ]
  end

  content title: proc {
    if params[:id].present?
      Handbook.new(params[:id], binding).title
    else
      t("active_admin.site_header.handbook")
    end
  } do
    handbook = Handbook.new(params[:id], binding)
    feature = params[:id].to_sym
    if Current.org.inactive_feature?(feature)
      info_pane do
        if authorized?(:update, Organization)
          text_node t("active_admin.page.index.handbook_feature_inactive_link_html",
            feature: t("features.#{feature}"),
            url: edit_organization_path(feature, activate: true))
        else
          text_node t("active_admin.page.index.handbook_feature_inactive_html",
            feature: t("features.#{feature}"))
        end
      end
    end

    # Mobile floating menu button + modal (visible only below lg breakpoint)
    div class: "mobile-drawer", data: {
      controller: "mobile-drawer",
      action: "keydown.esc@window->mobile-drawer#close keydown.tab@window->mobile-drawer#trapFocus keydown.shift+tab@window->mobile-drawer#trapFocus turbo:before-cache@document->mobile-drawer#closeImmediately"
    } do
      # Floating trigger button
      button \
        type: "button",
        class: "mobile-drawer-btn",
        data: { "mobile-drawer-target": "trigger", action: "mobile-drawer#open" },
        aria: {
          expanded: "false",
          controls: "mobile-drawer-handbook-panel",
          label: t("active_admin.shared.sidebar_section.pages")
        } do
        icon "square-menu", class: "mobile-drawer-btn-icon", aria_hidden: true
      end

      # Modal overlay
      div \
        class: "mobile-drawer-overlay is-hidden",
        data: {
          "mobile-drawer-target": "overlay",
          action: "click->mobile-drawer#closeOnOutside"
        } do
        div \
          id: "mobile-drawer-handbook-panel",
          class: "mobile-drawer-panel",
          role: "dialog",
          tabindex: "-1",
          aria: { modal: "true", labelledby: "mobile-drawer-handbook-title" },
          data: { "mobile-drawer-target": "panel" } do
          div class: "admin-drawer-header" do
            h3 t("active_admin.shared.sidebar_section.pages"),
              id: "mobile-drawer-handbook-title",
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
            handbook_menu self,
              current_page: params[:id],
              turbo_frame_id: "handbook-mobile-results",
              link_data: { data: { action: "click->mobile-drawer#navigate" } }
          end
        end
      end
    end

    div \
      class: "markdown content-page",
      data: {
        turbo: false,
        controller: "handbook-highlight", "handbook-highlight-target": "content"
      } do
      handbook.body
    end
  end

  sidebar :pages, only: :index do
    side_panel t(".pages") do
      handbook_menu self,
        current_page: params[:id],
        turbo_frame_id: "handbook-sidebar-results"
    end
  end

  sidebar :help, if: -> { params[:id] } do
    side_panel t(".help") do
      para t("active_admin.page.index.handbook_questions_html")
    end
  end

  controller do
    before_action do
      default_page = Tenant.demo? ? :setup : :getting_started
      redirect_to handbook_page_path(default_page) unless params[:id]
    end
  end
end
