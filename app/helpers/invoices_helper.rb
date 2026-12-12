# frozen_string_literal: true

module InvoicesHelper
  def entity_type_collection
    Invoice.used_entity_types.map { |type|
      [ t_invoice_entity_type(type), type ]
    }.sort_by { |a| a.first }
  end

  def new_invoice_entity_type_collection
    types = []
    types << [ activities_human_name, "ActivityParticipation" ] if feature?("activity")
    types << [ t_invoice_entity_type("Share"), "Share" ] if feature?("shares")
    types << [ t_invoice_entity_type("Other"), "Other" ]
    types
  end

  def membership_invoice_cancel_confirm(invoice)
    if invoice.membership_type? && invoice.entity&.current_or_future_year?
      t("active_admin.shared.action_items.cancel_membership_invoice_confirm")
    else
      t("active_admin.shared.action_items.cancel_invoice_confirm")
    end
  end

  def membership_invoice_callout_html(invoice)
    if invoice.entity.current_or_future_year?
      membership_url =
        if authorized?(:update, invoice.entity)
          edit_membership_path(invoice.entity)
        else
          membership_path(invoice.entity)
        end
      t("active_admin.resource.show.membership_invoice_callout_html",
        membership_url: membership_url)
    else
      t("active_admin.resource.show.membership_invoice_past_fy_callout_html",
        other_invoice_url: new_invoice_path(member_id: invoice.member_id, entity_type: "Other"))
    end
  end

  def membership_invoice_callout_handbook_link(invoice)
    if invoice.entity.current_or_future_year?
      handbook_icon_link("billing", anchor: "billing-cookbook")
    else
      handbook_icon_link("billing", anchor: "manual-invoice")
    end
  end

  def display_entity(invoice, link: true)
    if invoice.shop_order_group_type?
      t("shop.title")
    elsif link && invoice.entity
      auto_link invoice.entity
    elsif invoice.entity.is_a?(Membership)
      if invoice.annual_fee?
        t("invoices.entity_type.membership_with_annual_fee", fiscal_year: invoice.entity.fiscal_year)
      else
        t("invoices.entity_type.membership", fiscal_year: invoice.entity.fiscal_year)
      end
    elsif invoice.shop_order_type?
      t("shop.title")
    else
      t_invoice_entity_type(invoice.entity_type)
    end
  end

  def t_invoice_entity_type(type)
    case type
    when "ActivityParticipation" then activity_human_name
    when "Shop::Order", "Shop::OrderGroup" then I18n.t("shop.title_orders", count: 1)
    else
      type.constantize.model_name.human
    end
  rescue NameError
    I18n.t("invoices.entity_type.#{type.underscore}")
  end

  def invoice_payment_matching_note(invoice)
    return if invoice.sepa?

    key = invoice_paid_in_radis?(invoice) ? "payment_matching_radis" : "payment_matching"
    tag.div(class: "panel-copy") do
      safe_join([
        tag.pre(class: "panel-reference") { tag.code(invoice.reference.formatted) },
        tag.p(t("active_admin.resource.show.#{key}"), class: "hint text-sm")
      ])
    end
  end

  def invoice_paid_in_radis?(invoice)
    Current.org.feature?("local_currency") &&
      invoice.currency_code == LocalCurrency::Radis::CODE
  end

  def link_to_invoice_pdf(invoice, title: "PDF", **options)
    return unless invoice
    return if invoice.processing?
    return unless invoice.pdf_current?

    link_to pdf_invoice_path(invoice), **options, title: title, target: "_blank", rel: "noopener noreferrer", class: "invoice-pdf-link" do
      icon("file-down", class: "icon-5")
    end
  end
end
