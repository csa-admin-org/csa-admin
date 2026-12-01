# frozen_string_literal: true

module PDF
  module DeliveryMeta
    private

    def delivery_meta_assigns
      {
        logo_data_uri: org_logo_data_uri(size: 110),
        delivery_date: I18n.l(delivery.date),
        delivery_week: delivery.display_cweek,
        delivery_number: delivery.display_number,
        generated_at_label: "– #{I18n.l(current_time, format: :short)} –"
      }
    end
  end
end
