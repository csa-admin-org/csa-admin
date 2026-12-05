# frozen_string_literal: true

ActiveAdmin.before_load do |app|
  module ActiveAdmin
    class DSL
      def sidebar_handbook_link(page, only: :index)
        section = ActiveAdmin::SidebarSection.new(:handbook, only: only) do
          div class: "admin-sidebar-center" do
            a href: "/handbook/#{page}", class: "btn btn-sm btn-light" do
              span do
                icon "book-open", class: "icon-4"
              end
              span do
                t("active_admin.site_footer.handbook")
              end
            end
          end
        end
        config.sidebar_sections << section
      end

      def sidebar_shop_admin_only_warning
        section = ActiveAdmin::SidebarSection.new(
          :shop_admin_only,
          if: -> { Current.org.shop_admin_only },
          only: :index
        ) do
          side_panel t("active_admin.shared.sidebar_section.shop_admin_only"), class: "warning" do
            para do
              t("active_admin.shared.sidebar_section.shop_admin_only_text_html")
            end
            if authorized?(:read, Current.org)
              div class: "admin-sidebar-note" do
                path = authorized?(:update, Organization) ? edit_organization_path(:shop) : organization_path(anchor: :shop)
                a(href: path) { t("active_admin.shared.sidebar_section.edit_settings") }
              end
            end
          end
        end
        config.sidebar_sections << section
      end

      def sidebar_shop_no_open_delivery_warning
        section = ActiveAdmin::SidebarSection.new(
          :shop_no_open_delivery,
          if: -> { Delivery.coming.shop_open.none? },
          only: :index
        ) do
          side_panel t("active_admin.shared.sidebar_section.shop_no_open_delivery"),
            action: handbook_icon_link("shop", anchor: "opening"),
            class: "warning" do
            para do
              t("active_admin.shared.sidebar_section.shop_no_open_delivery_text_html",
                url: deliveries_path)
            end
          end
        end
        config.sidebar_sections << section
      end
    end
  end
end
