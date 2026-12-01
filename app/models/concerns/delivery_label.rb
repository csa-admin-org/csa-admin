# frozen_string_literal: true

module DeliveryLabel
  extend ActiveSupport::Concern
  include ActionView::Helpers::TagHelper

  class_methods do
    def display_cweek(cweek)
      I18n.t("delivery.cweek", cweek: cweek)
    end
  end

  def display_name(format: :medium, capitalize: false)
    content_tag(:span, class: "delivery-name") {
      content_tag(:span, display_date(format:, capitalize:), class: "delivery-name-date tabular-nums") +
        " " + content_tag(:span, display_cweek, class: "delivery-meta") +
        " " + content_tag(:span, display_number, class: "delivery-meta")
    }.html_safe
  end

  def to_label(format: :medium, capitalize: false)
    [ display_date(format:, capitalize:), display_cweek, display_number ].join(" · ")
  end

  def name; display_name; end

  def display_cweek
    self.class.display_cweek(date.cweek)
  end

  private

  def display_date(format:, capitalize:)
    txt = I18n.l(date, format: format)
    capitalize ? txt.upcase_first : txt
  end
end
