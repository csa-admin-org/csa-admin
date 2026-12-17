# frozen_string_literal: true

module Shop
  class OrderItem < ApplicationRecord
    include NumbersHelper

    self.table_name = "shop_order_items"

    belongs_to :order, class_name: "Shop::Order", optional: false, inverse_of: :items
    belongs_to :product, class_name: "Shop::Product", optional: false
    belongs_to :product_variant, class_name: "Shop::ProductVariant", optional: false
    belongs_to :product_displayed_in_delivery_sheet,
      -> { displayed_in_delivery_sheets },
      class_name: "Shop::Product",
      foreign_key: :product_id,
      optional: true
    has_one :delivery, through: :order

    validates :item_price, presence: true, numericality: true
    validates :quantity, presence: true, numericality: { greater_than: 0 }
    validates :order_id, uniqueness: { scope: %i[product_id product_variant_id] }
    validate :quantity_scale
    validate :ensure_available_product_variant_stock
    validate :ensure_product_available_for_delivery

    before_save :update_product_variant_stock_of_pending_order!
    after_destroy :release_product_variant_stock!
    after_save :set_order_amount

    def amount
      return 0 unless item_price && quantity

      (item_price * quantity).round_to_one_cent
    end

    def amount_after_percentage
      return amount unless order&.amount_percentage

      (amount * (1 + order.amount_percentage / 100.0)).round_to_one_cent
    end

    def weight_in_kg
      return 0 unless product_variant && quantity
      return quantity if product_variant.kg?
      return 0 unless product_variant.weight_in_kg

      product_variant.weight_in_kg * quantity
    end

    def item_price=(price)
      super if price.present?
    end

    def product_variant_id=(product_variant_id)
      super
      return unless product_variant

      self.product = product_variant.product
      self.item_price = product_variant.price
    end

    def description
      [
        product.name,
        product_variant.name,
        priced_quantity
      ].join(", ")
    end

    def priced_quantity
      price = cur(item_price, format: "%n")
      if product_variant.kg?
        "#{I18n.t("units.kg_quantity", quantity: shop_quantity(quantity))} x #{price}/#{I18n.t("units.kg.flex")}"
      else
        "#{shop_quantity(quantity)}x #{price}"
      end
    end

    def delivery_quantity_label
      if product_variant.kg?
        I18n.t("units.kg_quantity", quantity: shop_quantity(quantity))
      else
        "#{shop_quantity(quantity)}x"
      end
    end

    def displayed_quantity
      shop_quantity(quantity)
    end

    def quantity_was
      new_record? ? 0 : super
    end

    private

    def ensure_available_product_variant_stock
      return if quantity.blank? || product_variant.blank?

      if order.cart? || order_just_confirmed?
        unless product_variant.available_stock?(quantity)
          self.errors.add(:quantity, :less_than_or_equal_to,
            count: shop_quantity_with_unit(product_variant.stock, product_variant))
        end
      elsif quantity_changed?
        change = quantity - quantity_was
        unless product_variant.available_stock?(change)
          self.errors.add(:quantity, :less_than_or_equal_to,
            count: shop_quantity_with_unit(quantity_was + product_variant.stock, product_variant))
        end
      end
    end

    def quantity_scale
      return if quantity.blank? || product_variant.blank?

      if product_variant.pc? && !whole_number?(quantity)
        errors.add(:quantity, :not_an_integer)
      elsif product_variant.kg? && !at_most_two_decimals?(quantity)
        errors.add(:quantity, :invalid)
      end
    end

    def whole_number?(value)
      value.to_d == value.to_d.round(0)
    end

    def at_most_two_decimals?(value)
      value.to_d == value.to_d.round(2)
    end

    def ensure_product_available_for_delivery
      return unless order&.delivery
      return unless order&.depot
      return unless product && product_variant

      @available_products ||= order.delivery.available_shop_products(order.depot)
      unless @available_products.include?(product) && product_variant.available_for_delivery?(order.delivery)
        self.errors.add(:product, :not_available_for_delivery)
      end
    end

    def update_product_variant_stock_of_pending_order!
      return if order.state_changed? # handled by order#(un)confirm!
      return unless order.pending?

      change = quantity - quantity_was
      if change.nonzero?
        product_variant.decrement_stock! change
      end
    end

    def set_order_amount
      order.send(:set_amount)
      order.save
    end

    def release_product_variant_stock!
      return if order.cart?

      product_variant.increment_stock! quantity_was
    end

    def order_just_confirmed?
      order.state_previously_changed?
        && order.state_previously_was == Order::CART_STATE
        && order.state == Order::PENDING_STATE
    end
  end
end
