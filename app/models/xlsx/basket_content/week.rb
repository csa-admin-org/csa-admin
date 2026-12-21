# frozen_string_literal: true

module XLSX
  class BasketContent
    module Week
      extend ActiveSupport::Concern

      Row = Data.define(:product_name, :unit, :quantities, :total)

      private

      def build_week_worksheet
        week = ::Delivery.cweek_range(@delivery.date)
        deliveries = ::Delivery.between(week).reorder(:date).to_a
        return unless deliveries.size > 1

        rows = week_rows(deliveries)
        add_worksheet(@delivery.display_cweek, date_label: date_range_label(week.begin, week.end))

        add_column(
          ::BasketContent::Product.model_name.human(count: 2),
          rows.map(&:product_name))
        add_column(
          ::BasketContent.human_attribute_name(:unit),
          rows.map { |row| I18n.t("units.#{row.unit}.flex") })

        first_day_column = @column
        deliveries.each do |delivery|
          add_column(
            I18n.l(delivery.date, format: :medium),
            rows.map { |row| quantity(row.quantities[delivery.id]) },
            align: "right",
            format: quantity_format)
        end
        last_day_column = @column - 1

        total_column = @column
        add_column(
          I18n.t("attributes.total"),
          rows.map { |row| quantity(row.total) },
          align: "right",
          min_width: 10,
          format: quantity_format)

        total_style_index = cell_style_index(
          bold: true,
          border: default_border,
          align: "right",
          format: quantity_format)
        rows.each_index do |i|
          row_index = i + 1
          cell = @worksheet.sheet_data[row_index][total_column]
          first_ref = RubyXL::Reference.ind2ref(row_index, first_day_column)
          last_ref = RubyXL::Reference.ind2ref(row_index, last_day_column)
          cell.formula = RubyXL::Formula.new(expression: "SUM(#{first_ref}:#{last_ref})")
          cell.style_index = total_style_index
        end
      end

      def week_rows(deliveries)
        contents =
          ::BasketContent
            .where(delivery_id: deliveries)
            .joins(:product)
            .includes(:depots, :product)
            .merge(::BasketContent::Product.order_by_name)
            .order(:unit)
            .to_a
        ::BasketContent.assign_baskets_counts!(contents)

        contents
          .group_by { |bc| [ bc.product_id, bc.unit ] }
          .map do |(_product_id, unit), group|
            by_delivery = group.group_by(&:delivery_id)
            quantities = deliveries.to_h do |delivery|
              total_for_day = (by_delivery[delivery.id] || []).sum(BigDecimal("0")) { |bc|
                BigDecimal(bc.quantity.to_s)
              }
              [ delivery.id, total_for_day ]
            end
            Row.new(
              product_name: group.first.product.name,
              unit: unit,
              quantities: quantities,
              total: quantities.values.sum(BigDecimal("0")))
          end
      end
    end
  end
end
