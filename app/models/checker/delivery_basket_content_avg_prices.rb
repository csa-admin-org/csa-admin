# frozen_string_literal: true

module Checker
  class DeliveryBasketContentAvgPrices
    MIN_DIFF = 0.01

    def self.check_all!
      Delivery.where(date: 1.month.ago..1.month.from_now).find_each do |m|
        new(m).check!
      end
    end

    def initialize(delivery)
      @delivery = delivery
    end

    def check!
      before = @delivery.basket_content_avg_prices.dup
      @delivery.update_basket_content_avg_prices!
      after = @delivery.basket_content_avg_prices

      if diffs(before, after).any? { |d| d >= MIN_DIFF }
        Rails.event.notify(:delivery_basket_content_avg_prices_mismatch,
          delivery_id: @delivery.id,
          before: before,
          after: after)
      end
    end

    def diffs(before, after)
      before = (before || {}).transform_keys(&:to_s)
      after = (after || {}).transform_keys(&:to_s)
      (before.keys | after.keys).map { |id| (before[id].to_d - after[id].to_d).abs }
    end
  end
end
