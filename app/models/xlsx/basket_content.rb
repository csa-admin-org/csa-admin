# frozen_string_literal: true

module XLSX
  class BasketContent < Base
    include ApplicationHelper
    include BasketContentsHelper
    include Week

    def initialize(delivery)
      @delivery = delivery
      @basket_sizes = delivery.basket_sizes.paid.ordered.to_a
      @basket_contents =
        @delivery
          .basket_contents
          .joins(:product)
          .includes(:depots, :basketcontents_depots, product: :producer)
          .merge(::BasketContent::Product.order_by_name)
          .to_a
      @baskets_counts_by_depot = preload_baskets_counts_by_depot

      build_summary_worksheet
      build_week_worksheet
      delivery.depots.each do |depot|
        depot_counts = @baskets_counts_by_depot[depot.id]
        if depot_counts.values.sum > 0
          build_depot_worksheet(depot, depot_counts)
        end
      end
      build_producers_worksheet
    end

    def filename
      [
        ::BasketContent.model_name.human(count: 2),
        @delivery.display_number,
        @delivery.date.strftime("%Y%m%d")
      ].join("-") + ".xlsx"
    end

    private

    def add_worksheet(name, date_label: I18n.l(@delivery.date))
      super(name)
      add_print_header(print_header_text(date_label))
      @worksheet
    end

    def default_border
      "thin"
    end

    def print_header_text(date_label)
      title = ::BasketContent.model_name.human(count: 2)
      "&L&B#{date_label} · #{@delivery.display_cweek}&B&R#{title} #{@delivery.display_number} – &A"
    end

    def build_summary_worksheet
      add_worksheet I18n.t("delivery.summary")

      # Preload basket counts once for all basket contents
      preload_baskets_counts(@basket_contents)

      add_product_columns(@basket_contents)
      add_unit_columns(@basket_contents)
      add_unit_price_columns(@basket_contents)
      add_quantity_column(@basket_contents) { |bc| bc.quantity }
      @basket_sizes.each do |basket_size|
        add_size_columns(basket_size, @basket_contents)
      end
      add_column(
        Depot.model_name.human(count: 2),
        @basket_contents.map { |bc| display_depots(bc.depots) })
    end

    def build_depot_worksheet(depot, depot_counts)
      add_worksheet(depot.name)

      basket_contents = @basket_contents.select { |bc| bc.depot_ids.include?(depot.id) }

      basket_contents.each do |bc|
        bc.baskets_counts_hash = depot_counts.slice(*bc.basket_size_ids)
      end

      add_product_columns(basket_contents)
      add_unit_columns(basket_contents)
      add_unit_price_columns(basket_contents)
      add_quantity_column(basket_contents) { |bc| depot_quantity(bc, depot_counts) }
      @basket_sizes.each do |basket_size|
        add_size_columns(basket_size, basket_contents, depot_counts[basket_size.id])
      end
    end

    def build_producers_worksheet
      rows = @delivery.basket_content_producer_prices
      return if rows.empty?

      add_worksheet(Producer.model_name.human(count: 2))
      add_column(
        Producer.model_name.human,
        rows.map { |row| row.producer.name } + [ I18n.t("attributes.total") ])
      add_column(
        I18n.t("basket_content.producers.amount"),
        rows.map { |row| money(row.price) } + [ money(rows.sum(&:price)) ],
        align: "right",
        min_width: 12,
        format: money_format)
      add_column(
        I18n.t("attributes.amount_percentage"),
        rows.map { |row| row.percentage / 100.0 } + [ 1 ],
        align: "right",
        format: percentage_format)
      @worksheet.change_row_bold(rows.size + 1, true)
    end

    def preload_baskets_counts_by_depot
      counts = Hash.new { |h, k| h[k] = Hash.new(0) }
      @delivery.baskets.active
        .group(:depot_id, :basket_size_id)
        .sum(:quantity)
        .each do |(depot_id, basket_size_id), quantity|
          counts[depot_id][basket_size_id] = quantity
        end
      counts
    end

    def preload_baskets_counts(basket_contents)
      paid_basket_size_ids = @basket_sizes.map(&:id)
      basket_contents.each do |bc|
        bc_basket_size_ids = bc.basket_size_ids & paid_basket_size_ids
        merged = Hash.new(0)
        bc.depot_ids.uniq.each do |depot_id|
          @baskets_counts_by_depot[depot_id].each do |bs_id, count|
            merged[bs_id] += count if bc_basket_size_ids.include?(bs_id)
          end
        end
        bc.baskets_counts_hash = merged
      end
    end

    def add_product_columns(basket_contents)
      add_column(
        ::BasketContent::Product.model_name.human(count: 2),
        basket_contents.map { |bc| bc.product.name })
      add_column(
        ::Producer.model_name.human,
        basket_contents.map { |bc| bc.product.producer&.name })
    end

    def add_unit_columns(basket_contents)
      add_column(
        ::BasketContent.human_attribute_name(:unit),
        basket_contents.map { |bc| I18n.t("units.#{bc.unit}.flex") })
    end

    def add_unit_price_columns(basket_contents)
      add_column(
        ::BasketContent.human_attribute_name(:unit_price),
        basket_contents.map { |bc| money(bc.unit_price) },
        align: "right",
        min_width: 12,
        format: money_format)
    end

    def add_quantity_column(basket_contents)
      add_column(
        ::BasketContent.human_attribute_name(:quantity),
        basket_contents.map { |bc| quantity(yield(bc)) },
        align: "right",
        format: quantity_format)
    end

    def add_size_columns(basket_size, basket_contents, depot_count = nil)
      add_column(
        "#{basket_size.name} - #{Basket.model_name.human(count: 2)}",
        basket_contents.map { |bc| count(size_count(bc, basket_size, depot_count)) },
        align: "right",
        format: count_format)
      add_column(
        "#{basket_size.name} - #{::BasketContent.human_attribute_name(:basket_quantity)}",
        basket_contents.map { |bc| quantity(bc.basket_quantity(basket_size)) },
        align: "right",
        format: quantity_format)
      add_column(
        "#{basket_size.name} - #{::BasketContent.human_attribute_name(:basket_total_quantity)}",
        basket_contents.map { |bc| quantity(size_total(bc, basket_size, depot_count)) },
        align: "right",
        format: quantity_format)
      add_column(
        "#{basket_size.name} - #{::BasketContent.human_attribute_name(:price)}",
        basket_contents.map { |bc| money_price(bc.unit_price, bc.basket_quantity(basket_size)) },
        align: "right",
        min_width: 12,
        format: money_format)
    end

    def size_count(basket_content, basket_size, depot_count)
      return basket_content.baskets_count(basket_size) if depot_count.nil?

      basket_content.baskets_count(basket_size).positive? ? depot_count : 0
    end

    def size_total(basket_content, basket_size, depot_count)
      BigDecimal(size_count(basket_content, basket_size, depot_count).to_s) *
        BigDecimal(basket_content.basket_quantity(basket_size).to_s)
    end

    def depot_quantity(basket_content, depot_counts)
      basket_content.basket_size_ids.sum do |basket_size_id|
        baskets_count = depot_counts[basket_size_id]
        BigDecimal(baskets_count.to_s) * BigDecimal(basket_content.basket_quantity(basket_size_id).to_s)
      end
    end
  end
end
