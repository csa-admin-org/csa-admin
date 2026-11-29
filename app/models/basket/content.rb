# frozen_string_literal: true

module Basket::Content
  extend ActiveSupport::Concern

  class_methods do
    def contents_by_id(baskets)
      return {} unless Current.org.basket_content_member_visible?

      visible = baskets.select(&:contents_visible?)
      return {} if visible.empty?

      delivery_ids = visible.map(&:delivery_id).uniq
      depot_ids = visible.filter_map(&:depot_id).uniq
      return {} if depot_ids.empty?

      contents = contents_for(delivery_ids, depot_ids)
      depot_ids_by_content_id = depot_ids.many? ? depot_ids_for(contents, depot_ids) : nil
      by_delivery = contents.group_by(&:delivery_id)

      visible.each_with_object({}) { |basket, grouped|
        matched = by_delivery.fetch(basket.delivery_id, []).select { |content|
          content_for?(content, basket, depot_ids_by_content_id)
        }
        grouped[basket.id] = matched if matched.any?
      }
    end

    private

    def contents_for(delivery_ids, depot_ids)
      BasketContent
        .where(delivery_id: delivery_ids)
        .where(depot_membership_sql, depot_ids)
        .joins(:product).merge(BasketContent::Product.ordered)
        .preload(:product)
        .to_a
    end

    def depot_membership_sql
      <<~SQL.squish
        EXISTS (
          SELECT 1 FROM basket_contents_depots
          WHERE basket_contents_depots.basket_content_id = basket_contents.id
            AND basket_contents_depots.depot_id IN (?)
        )
      SQL
    end

    def depot_ids_for(contents, depot_ids)
      grouped = Hash.new { |hash, key| hash[key] = [] }
      return grouped if contents.empty?

      rows = BasketContent.with_connection { |connection|
        connection.select_rows(BasketContent.sanitize_sql_array([ <<~SQL.squish, contents.map(&:id), depot_ids ]))
          SELECT basket_content_id, depot_id
          FROM basket_contents_depots
          WHERE basket_content_id IN (?)
            AND depot_id IN (?)
        SQL
      }
      rows.each { |content_id, depot_id| grouped[content_id.to_i] << depot_id.to_i }
      grouped
    end

    def content_for?(content, basket, depot_ids_by_content_id)
      return false unless content.basket_quantity(basket.basket_size_id).positive?
      return basket.depot_id.present? if depot_ids_by_content_id.nil?

      depot_ids_by_content_id[content.id].include?(basket.depot_id)
    end
  end

  def contents
    delivery.basket_contents
      .for_depot(depot_id)
      .with_positive_quantity_for(basket_size_id)
      .joins(:product).merge(BasketContent::Product.ordered)
      .includes(product: :producer)
  end

  def contents_visible?
    quantity.to_i.positive? &&
      !absent? &&
      !shifted? &&
      Current.org.basket_content_visible_for_delivery?(delivery)
  end
end
