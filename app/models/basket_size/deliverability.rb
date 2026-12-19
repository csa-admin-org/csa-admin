# frozen_string_literal: true

module BasketSize::Deliverability
  extend ActiveSupport::Concern

  included do
    validates :first_cweek, :last_cweek,
      numericality: {
        greater_than_or_equal_to: 1,
        less_than_or_equal_to: 53,
        only_integer: true,
        allow_nil: true
      }
  end

  def delivered_on?(delivery)
    return true if always_deliverable?

    delivery.fiscal_year.covers_cweek?(
      delivery.date,
      first_cweek: first_cweek,
      last_cweek: last_cweek)
  end

  def filter_deliveries(deliveries)
    if always_deliverable?
      deliveries
    else
      deliveries.select { |d| delivered_on?(d) }
    end
  end

  def always_deliverable?
    first_cweek.nil? && last_cweek.nil?
  end
end
