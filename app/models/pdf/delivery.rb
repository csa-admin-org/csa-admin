# frozen_string_literal: true

module PDF
  class Delivery < Base
    include DeliveryMeta
    include ActionView::Helpers::NumberHelper
    include ApplicationHelper
    include NumbersHelper

    PAGE_WIDTH = 595.28
    PAGE_HEIGHT = 841.89
    COS_45 = Math.cos(Math::PI / 4)
    RIGHT_PAGE_MARGIN = 12.0
    ROTATED_HEADER_LINE_HEIGHT = 1.06
    ROTATED_HEADER_MIN_FONT_SIZE = 5.5
    ROTATED_HEADER_FLOOR_FONT_SIZE = 4.5

    RotatedHeader = Data.define(:label, :lines, :left, :top, :width, :color, :font_size, :secondary_font_size, :angle)
    Column = Data.define(:width, :align, :shaded, :total, :bold)
    SummarySection = Data.define(:rows)
    SummaryTable = Data.define(
      :width,
      :depot_name_width,
      :tier,
      :col_tier,
      :header_height,
      :rotated_headers,
      :columns,
      :header_values,
      :main_section,
      :extra_sections
    )
    BasketContentCell = Data.define(:text, :unit, :align)
    BasketContentTable = Data.define(
      :page_border,
      :width,
      :tier,
      :col_tier,
      :variant,
      :header_height,
      :rotated_headers,
      :columns,
      :header_cells,
      :rows
    )
    SummaryPage = Data.define(:summary_table, :basket_content_table, :delivery_note)
    ChangesGroup = Data.define(:depot_name, :entries)
    ChangesEntry = Data.define(:member_name, :dimmed, :changes)
    DepotHeaderCell = Data.define(:text, :align, :shaded)
    DepotCounterCell = Data.define(:text, :shaded, :absent)
    DepotMemberRow = Data.define(
      :name,
      :info,
      :absent,
      :address_lines,
      :address_overlay,
      :counters,
      :extra_text,
      :extra_overlay
    )
    DepotSheetTable = Data.define(
      :width,
      :name_col_width,
      :address_col_width,
      :home_delivery,
      :header_height,
      :rotated_headers,
      :column_widths,
      :header_cells,
      :rows
    )
    DepotPage = Data.define(:depot_name, :announcement, :page, :total_pages, :sheet_table, :basket_content_table)

    attr_reader :delivery, :current_time

    def initialize(delivery, depot = nil)
      @delivery = delivery
      @target_depot = depot
      @current_time = Time.current
      @baskets = delivery.baskets
      @shop_orders = @delivery.shop_orders.all_without_cart
      @depots = Depot.where(id: (@baskets.pluck(:depot_id) + @shop_orders.pluck(:depot_id)).uniq)

      precompute_basket_sums
      precompute_complement_counts
      preload_announcements
      preload_home_delivery_addresses
      preload_basket_sizes_and_complements
      preload_basket_contents
    end

    def filename
      [
        ::Delivery.human_attribute_name(:sheets).parameterize,
        ::Delivery.model_name.human.parameterize,
        delivery.display_number,
        delivery.date.strftime("%Y%m%d")
      ].join("-") + ".pdf"
    end

    private

    def template_path
      "pdfs/deliveries/show"
    end

    def stylesheets
      %w[pdf/delivery pdf/delivery_footer]
    end

    def title
      "#{::Delivery.human_attribute_name(:sheets)} #{delivery.date}"
    end

    def creation_date
      current_time
    end

    def view_assigns
      {
        **delivery_meta_assigns,
        footer_text: Current.org.delivery_pdf_footer.presence,
        summary_pages: @target_depot ? [] : build_summary_pages,
        changes_groups: @target_depot ? [] : build_changes_groups,
        depot_pages: build_depot_pages
      }
    end

    def precompute_basket_sums
      counted = counted_baskets
      @basket_sums_by_depot_and_size =
        counted.group(:depot_id, :basket_size_id).sum(:quantity)
      @basket_sums_by_depot =
        counted.group(:depot_id).sum(:quantity)
      @basket_sums_by_size =
        counted.group(:basket_size_id).sum(:quantity)
      @total_basket_sum = counted.sum(:quantity)
      @content_basket_sums_by_depot_and_size =
        if Current.org.delivery_basket_count_scope == :active
          @basket_sums_by_depot_and_size
        else
          @baskets.active.group(:depot_id, :basket_size_id).sum(:quantity)
        end
    end

    def counted_baskets
      @baskets.send(Current.org.delivery_basket_count_scope)
    end

    def precompute_complement_counts
      @basket_complement_counts_by_depot =
        counted_baskets
          .joins(:baskets_basket_complements)
          .group(:depot_id, "baskets_basket_complements.basket_complement_id")
          .sum("baskets_basket_complements.quantity")
      @shop_complement_counts_by_depot =
        @shop_orders
          .joins(items: :product_variant)
          .where.not(shop_product_variants: { basket_complement_id: nil })
          .group(:depot_id, "shop_product_variants.basket_complement_id")
          .sum("shop_order_items.quantity")
      @total_basket_complement_counts =
        counted_baskets
          .joins(:baskets_basket_complements)
          .group("baskets_basket_complements.basket_complement_id")
          .sum("baskets_basket_complements.quantity")
      @total_shop_complement_counts =
        @shop_orders
          .joins(items: :product_variant)
          .where.not(shop_product_variants: { basket_complement_id: nil })
          .group("shop_product_variants.basket_complement_id")
          .sum("shop_order_items.quantity")
    end

    def cached_basket_sum(depot_id, basket_size_id)
      @basket_sums_by_depot_and_size[[ depot_id, basket_size_id ]] || 0
    end

    def content_basket_sum(depot_id, basket_size_id)
      @content_basket_sums_by_depot_and_size[[ depot_id, basket_size_id ]] || 0
    end

    def cached_depot_basket_sum(depot_id)
      @basket_sums_by_depot[depot_id] || 0
    end

    def cached_complement_count(depot_id, complement_id)
      basket_count = @basket_complement_counts_by_depot[[ depot_id, complement_id ]] || 0
      shop_count = @shop_complement_counts_by_depot[[ depot_id, complement_id ]] || 0
      basket_count + shop_count
    end

    def cached_total_complement_count(complement_id)
      basket_count = @total_basket_complement_counts[complement_id] || 0
      shop_count = @total_shop_complement_counts[complement_id] || 0
      basket_count + shop_count
    end

    def preload_announcements
      @announcements_by_depot = {}
      Announcement.deliveries_eq(@delivery.id).each do |announcement|
        announcement.depot_ids.each do |depot_id|
          @announcements_by_depot[depot_id] = announcement
        end
      end
    end

    def announcement_for(depot)
      @announcements_by_depot[depot.id]
    end

    def preload_home_delivery_addresses
      member_ids = (
        @baskets.filled.joins(:membership).pluck("memberships.member_id") +
        @shop_orders.pluck(:member_id)
      ).uniq
      @home_delivery_addresses_by_member_id =
        HomeDeliveryAddress.by_member_id_for(delivery, member_ids)
    end

    def preload_basket_sizes_and_complements
      basket_size_ids = @baskets.where(quantity: 1..).pluck(:basket_size_id).uniq
      @all_basket_sizes = BasketSize.where(id: basket_size_ids).ordered.to_a

      complement_ids =
        @baskets
          .joins(:baskets_basket_complements)
          .where(baskets_basket_complements: { quantity: 1.. })
          .pluck(:basket_complement_id)
      complement_ids +=
        @shop_orders
          .joins(items: :product_variant)
          .pluck(shop_product_variants: :basket_complement_id)
      @all_basket_complements =
        BasketComplement
          .displayed_in_delivery_sheets
          .where(id: complement_ids.uniq)
          .ordered
          .to_a

      @all_shop_products = @shop_orders.products_displayed_in_delivery_sheets.to_a
    end

    def preload_basket_contents
      @basket_contents =
        if Current.org.feature?(:basket_content) && Current.org.basket_content_delivery_pdf_visible?
          delivery.basket_contents.includes(:product, :depots).to_a
        else
          []
        end
    end

    def basket_sizes_for(baskets)
      basket_size_ids = baskets.where(quantity: 1..).pluck(:basket_size_id).uniq
      @all_basket_sizes.select { |bs| basket_size_ids.include?(bs.id) }
    end

    def basket_complements_for(baskets, shop_orders)
      complement_ids = baskets
        .joins(:baskets_basket_complements)
        .where(baskets_basket_complements: { quantity: 1.. })
        .pluck(:basket_complement_id)
      complement_ids += shop_orders
        .joins(items: :product_variant)
        .pluck(shop_product_variants: :basket_complement_id)
      complement_ids = complement_ids.uniq
      @all_basket_complements.select { |bc| complement_ids.include?(bc.id) }
    end

    def shop_products_for(shop_orders)
      product_ids = shop_orders.joins(:items).pluck(:product_id).uniq
      @all_shop_products.select { |p| product_ids.include?(p.id) }
    end

    def summary_density_tier
      case @depots.size
      when 0..30 then :normal
      when 31..37 then :medium
      else :compact
      end
    end

    def summary_tier_row_height(tier)
      case tier
      when :normal then 18
      when :medium then 16
      else 12
      end
    end

    def build_summary_pages
      summary_table = build_summary_table
      basket_content_table = build_summary_basket_content_table
      note = delivery.note? ? delivery.note.truncate(300) : nil

      return [ SummaryPage.new(summary_table: summary_table, basket_content_table: nil, delivery_note: note) ] unless basket_content_table

      summary_used = summary_table.header_height + estimate_summary_table_height(summary_table)
      bottom_margin = note.present? ? 100 : 50
      available_space = PAGE_HEIGHT - 140.0 - summary_used - bottom_margin
      bc_row_h = basket_content_table.col_tier.in?(%i[compact tight]) ? 24 : 18
      bc_needed = 44 + basket_content_table.header_height + 24 + @depots.size * bc_row_h
      if bc_needed > available_space
        [
          SummaryPage.new(summary_table: summary_table, basket_content_table: nil, delivery_note: nil),
          SummaryPage.new(summary_table: nil, basket_content_table: basket_content_table, delivery_note: note)
        ]
      else
        [
          SummaryPage.new(
            summary_table: summary_table,
            basket_content_table: basket_content_table,
            delivery_note: note
          )
        ]
      end
    end

    def estimate_summary_table_height(summary_table)
      row_h = summary_tier_row_height(summary_table.tier)
      main_h = 22 + summary_table.main_section.rows.size * row_h
      extra_h = summary_table.extra_sections.sum { |sec| (row_h + 4) + sec.rows.size * row_h }
      main_h + extra_h
    end

    def build_summary_table
      basket_sizes = BasketSize.for(@baskets)
      basket_complements = BasketComplement.displayed_in_delivery_sheets.for(@baskets, @shop_orders)
      shop_products = @shop_orders.products_displayed_in_delivery_sheets

      bs_size = basket_sizes.size + 1
      bc_size = basket_complements.size
      sp_size = (@shop_orders.any? ? 1 : 0) + shop_products.size
      number_columns = bs_size + bc_size + sp_size

      page_border, width, number_width, depot_name_width, _extra_width =
        fitted_table_geometry(number_columns)

      col_tier = summary_column_tier(number_width)
      header_height, rotated_headers = build_summary_rotated_headers(
        basket_sizes: basket_sizes,
        basket_complements: basket_complements,
        shop_products: shop_products,
        page_border: page_border,
        table_width: width,
        depot_name_width: depot_name_width,
        number_width: number_width)

      columns = [
        Column.new(width: depot_name_width, align: :right, shaded: false, total: false, bold: false)
      ]
      number_columns.times do |i|
        col_idx = i + 1
        columns << Column.new(
          width: number_width,
          align: :center,
          shaded: col_idx.odd? && col_idx != bs_size,
          total: col_idx == bs_size,
          bold: col_idx == bs_size
        )
      end

      header_values = build_summary_totals_values(basket_sizes, basket_complements, shop_products)

      depot_rows = @depots.map do |depot|
        build_summary_baskets_values(
          depot,
          basket_sizes: basket_sizes,
          basket_complements: basket_complements,
          shop_products: shop_products)
      end
      extra_sections = @delivery.basket_summary_sections(depots: @depots).map do |section|
        rows = section.rows.map do |row|
          build_summary_baskets_values(
            row.depot_ids,
            title: row.title,
            basket_sizes: basket_sizes,
            basket_complements: basket_complements,
            shop_products: shop_products)
        end
        SummarySection.new(rows: rows)
      end

      SummaryTable.new(
        width: width,
        depot_name_width: depot_name_width,
        tier: summary_density_tier,
        col_tier: col_tier,
        header_height: header_height,
        rotated_headers: rotated_headers,
        columns: columns,
        header_values: header_values,
        main_section: SummarySection.new(rows: depot_rows),
        extra_sections: extra_sections
      )
    end

    def build_summary_rotated_headers(basket_sizes:, basket_complements:, shop_products:, page_border:, table_width:, depot_name_width:, number_width:)
      bs_total_label =
        if Current.org.delivery_basket_count_scope == :all
          Current.org.delivery_total_label
        else
          I18n.t("delivery.basket_sizes_total")
        end

      items = []
      basket_sizes.each { |bs| items << [ bs.public_name, 8 ] }
      items << [ bs_total_label, 9 ]
      basket_complements.each { |bc| items << [ bc.public_name, 8 ] }
      items << [ I18n.t("shop.title_orders", count: 1), 8 ] if @shop_orders.any?
      shop_products.each { |product| items << [ product.delivery_sheet_name, 8 ] }

      build_rotated_headers(
        items: items,
        table_width: table_width,
        start_x: depot_name_width,
        number_width: number_width,
        max_height: 106,
        min_height: 44,
        angle: page_border < 50 ? 90 : 45
      )
    end

    def build_summary_totals_values(basket_sizes, basket_complements, shop_products)
      values = [ Depot.model_name.human ]
      basket_sizes.each { |bs| values << (@basket_sums_by_size[bs.id] || 0).to_s }
      values << @total_basket_sum.to_s
      basket_complements.each { |c| values << shop_quantity(cached_total_complement_count(c.id)) }
      values << @shop_orders.count.to_s if @shop_orders.any?
      shop_products.each { |p| values << shop_quantity(@shop_orders.quantity_for(p)) }
      values
    end

    def build_summary_baskets_values(depot, title: nil, basket_sizes:, basket_complements:, shop_products:)
      depot_ids = summary_depot_ids(depot)
      shop_orders = @shop_orders.where(depot_id: depot_ids)

      values = [ title || depot.name ]
      basket_sizes.each do |bs|
        values << display_quantity(depot_ids.sum { |depot_id| cached_basket_sum(depot_id, bs.id) })
      end
      values << display_quantity(depot_ids.sum { |depot_id| cached_depot_basket_sum(depot_id) })
      basket_complements.each do |c|
        values << display_quantity(depot_ids.sum { |depot_id| cached_complement_count(depot_id, c.id) })
      end
      values << display_quantity(shop_orders.count) if @shop_orders.any?
      shop_products.each do |p|
        values << display_quantity(shop_orders.quantity_for(p))
      end
      values
    end

    def summary_depot_ids(depot)
      return depot.ids if depot.respond_to?(:ids)

      Array(depot).map { |value| value.is_a?(Depot) ? value.id : value }
    end

    def fitted_table_geometry(number_columns, extra_width: 0, preferred_page_border: 65, min_page_border: 20, min_name_width: 80, preferred_number_width: 25)
      number_width = preferred_number_width
      page_border = preferred_page_border
      width = PAGE_WIDTH - 2 * page_border

      if min_name_width + extra_width + number_columns * number_width > width
        page_border = [ page_border, min_page_border ].min
        width = PAGE_WIDTH - 2 * page_border
      end

      leftover = width - min_name_width
      if leftover < extra_width + number_columns * number_width
        if leftover > extra_width && number_columns.positive?
          number_width = (leftover - extra_width).to_f / number_columns
        elsif leftover.positive? && number_columns.positive?
          extra_width = leftover * 0.3
          number_width = (leftover - extra_width).to_f / number_columns
        end
      end

      [ page_border, width, number_width, width - extra_width - number_columns * number_width, extra_width ]
    end

    def summary_column_tier(number_width)
      if number_width >= 22
        :normal
      elsif number_width >= 17
        :compact
      else
        :tight
      end
    end

    def basket_content_column_tier(number_width)
      if number_width >= 36
        :normal
      elsif number_width >= 29
        :medium
      elsif number_width >= 20
        :compact
      else
        :tight
      end
    end

    def build_rotated_headers(items:, table_width:, start_x:, number_width:, max_height:, min_height: 36, angle: 45)
      table_left = (PAGE_WIDTH - table_width) / 2.0
      specs = items.each_with_index.map do |(label, base_font_size, custom_color), i|
        col_center = start_x + i * number_width + number_width / 2.0
        color = custom_color || (i.even? ? "#444444" : "#000000")
        fit = fit_rotated_header(
          label: label,
          base_font_size: base_font_size,
          table_left: table_left,
          col_center: col_center,
          number_width: number_width,
          max_height: max_height,
          angle: angle
        )
        fit.merge(label: label, color: color)
      end

      max_rise = specs.map { |s| s[:rise] }.max || 0
      container_height = [ [ (max_rise + 8).ceil, min_height ].max, max_height ].min

      headers = specs.map do |spec|
        RotatedHeader.new(
          label: spec[:label],
          lines: spec[:lines],
          left: spec[:left],
          top: (container_height - spec[:box_height] - 4).round(2),
          width: spec[:width],
          color: spec[:color],
          font_size: spec[:font_size],
          secondary_font_size: spec[:secondary_font_size],
          angle: angle
        )
      end

      [ container_height, headers ]
    end

    def fit_rotated_header(label:, base_font_size:, table_left:, col_center:, number_width:, max_height:, angle:)
      text = label.to_s.strip
      single_line_min = [ base_font_size - 1.0, ROTATED_HEADER_MIN_FONT_SIZE ].max

      font_size_steps(base_font_size, single_line_min).each do |fs|
        candidate = rotated_header_candidate(
          lines: [ text ],
          font_size: fs,
          base_font_size: base_font_size,
          table_left: table_left,
          col_center: col_center,
          max_height: max_height,
          angle: angle
        )
        return candidate if candidate[:width] <= candidate[:max_len]
      end

      perp_spacing = angle == 90 ? number_width : number_width * COS_45
      lane_total_max = (perp_spacing - 2.0) / ROTATED_HEADER_LINE_HEIGHT
      natural_splits = natural_rotated_header_splits(text)

      # Try natural breaks (e.g. " (" or " - "), then word-boundary splits, at readable dual sizes
      if (fit = fit_two_line_rotated_header(
        text: text,
        natural_splits: natural_splits,
        base_font_size: base_font_size,
        min_first_size: ROTATED_HEADER_MIN_FONT_SIZE + 1.0,
        min_second_size: ROTATED_HEADER_MIN_FONT_SIZE,
        lane_total_max: lane_total_max,
        table_left: table_left,
        col_center: col_center,
        max_height: max_height,
        angle: angle
      ))
        return fit
      end

      # Fallback for extreme lengths, narrow lanes, or unbroken words
      if (fit = fit_two_line_rotated_header(
        text: text,
        natural_splits: natural_splits,
        base_font_size: base_font_size,
        min_first_size: ROTATED_HEADER_FLOOR_FONT_SIZE + 0.5,
        min_second_size: ROTATED_HEADER_FLOOR_FONT_SIZE,
        lane_total_max: lane_total_max,
        allow_word_split: true,
        table_left: table_left,
        col_center: col_center,
        max_height: max_height,
        angle: angle
      ))
        return fit
      end

      best = nil
      font_size_steps(single_line_min, ROTATED_HEADER_FLOOR_FONT_SIZE).each do |fs|
        candidate = rotated_header_candidate(
          lines: [ text ],
          font_size: fs,
          base_font_size: base_font_size,
          table_left: table_left,
          col_center: col_center,
          max_height: max_height,
          angle: angle
        )
        best = candidate
        return candidate if candidate[:width] <= candidate[:max_len]
      end

      best
    end

    def fit_two_line_rotated_header(text:, natural_splits:, base_font_size:, min_first_size:, min_second_size:, lane_total_max:, table_left:, col_center:, max_height:, angle:, allow_word_split: false)
      return if lane_total_max < min_first_size + min_second_size

      max_first = [ base_font_size, ((lane_total_max - min_second_size) * 2).floor / 2.0 ].min
      return if max_first < min_first_size

      # Prefer natural breaks first, then the last word boundary that fits the primary line
      split_groups = []
      split_groups << [ :natural, natural_splits ] if natural_splits.any?
      word_splits = word_rotated_header_splits(text)
      split_groups << [ :word, word_splits ] if word_splits.any?
      split_groups << [ :fallback, [ split_word_in_half(text) ] ] if allow_word_split && split_groups.empty? && text.length > 16
      return if split_groups.empty?

      split_groups.each do |kind, splits|
        font_size_steps(max_first, min_first_size).each do |fs1|
          fs2_target = [ ((fs1 * 0.75) * 2).round / 2.0, fs1 - 1.0 ].min
          fs2_lane = ((lane_total_max - fs1) * 2).floor / 2.0
          max_fs2 = [ fs2_target, fs2_lane ].min
          next if max_fs2 < min_second_size

          font_size_steps(max_fs2, min_second_size).each do |fs2|
            fits = splits
              .map do |lines|
                rotated_header_candidate(
                  lines: lines,
                  font_size: fs1,
                  secondary_font_size: fs2,
                  base_font_size: base_font_size,
                  table_left: table_left,
                  col_center: col_center,
                  max_height: max_height,
                  angle: angle
                )
              end
              .select { |c| c[:width] <= c[:max_len] }

            next if fits.empty?

            return kind == :word ? fits.max_by { |c| c[:first_width] } : fits.min_by { |c| c[:width] }
          end
        end
      end

      nil
    end

    def rotated_header_candidate(lines:, font_size:, base_font_size:, table_left:, col_center:, max_height:, angle:, secondary_font_size: nil)
      if lines.size > 1
        second_size = secondary_font_size || font_size
        box_height = (font_size + second_size) * ROTATED_HEADER_LINE_HEIGHT
        w1 = estimate_bold_text_width(lines.first, font_size).ceil + 4
        w2 = estimate_bold_text_width(lines.second, second_size).ceil + 4
        text_width = [ w1, w2 ].max
      else
        box_height = font_size
        w1 = estimate_bold_text_width(lines.first, font_size).ceil + 4
        text_width = w1
      end

      if angle == 90
        left = (col_center + 0.38 * base_font_size + (box_height - base_font_size) / 2.0).round(2)
        max_len = [ (max_height - 8).floor, 24 ].max
        rise = text_width
      else
        left = (col_center + 0.35 * base_font_size + (box_height - base_font_size) / (2.0 * COS_45)).round(2)
        max_len_v = ((max_height - 8) / COS_45 - box_height).floor
        x_abs = table_left + left
        max_len_h = (((PAGE_WIDTH - RIGHT_PAGE_MARGIN) - x_abs) / COS_45).floor
        max_len = [ [ max_len_v, max_len_h ].min, 24 ].max
        rise = (text_width + box_height) * COS_45
      end

      {
        lines: lines,
        font_size: font_size,
        secondary_font_size: lines.size > 1 ? (secondary_font_size || font_size) : nil,
        box_height: box_height,
        left: left,
        width: text_width,
        first_width: w1,
        max_len: max_len,
        rise: rise
      }
    end

    def font_size_steps(from, to)
      steps = []
      current = (from * 2).round / 2.0
      limit = (to * 2).round / 2.0
      while current >= limit
        steps << current
        current = (current - 0.5).round(1)
      end
      steps.empty? ? [ limit ] : steps
    end

    def natural_rotated_header_splits(text)
      splits = []
      if (idx = text.index(" (")) && idx >= 3
        splits << [ text[0...idx].strip, text[(idx + 1)..].strip ]
      end
      text.scan(/\s+[-–]\s+/) do
        match = Regexp.last_match
        next if match.begin(0) < 3

        splits << [ text[0...match.begin(0)].strip, text[match.begin(0)..].strip ]
      end
      splits.uniq
    end

    def word_rotated_header_splits(text)
      words = text.split(/\s+/)
      if words.size > 1
        (1...words.size).map { |i| [ words[0...i].join(" "), words[i..].join(" ") ] }
      else
        split_delimited_candidates(text)
      end
    end

    def split_delimited_candidates(text)
      candidates = []
      text.scan(/[-–\/]/) do
        idx = Regexp.last_match.end(0)
        next if idx <= 1 || idx >= text.length

        candidates << [ text[0...idx], text[idx..] ]
      end
      candidates
    end

    def split_word_in_half(text)
      mid = (text.length / 2.0).ceil
      [ text[0...mid], text[mid..] ]
    end

    def estimate_bold_text_width(text, font_size)
      text.to_s.each_char.sum do |ch|
        factor =
          case ch
          when " ", "i", "l", "I", "j", "t", "f", "r", ".", ",", ":", ";", "'", "|", "!", "(", ")", "[", "]", "-", "–"
            0.34
          when "W", "M", "m", "w", "G", "O", "Q", "D", "H", "N", "U", "Œ", "Æ"
            0.78
          when "A".."Z", "À".."Ö", "Ø".."Þ"
            0.66
          else
            0.56
          end
        factor * font_size
      end
    end

    def build_changes_groups
      changes = ::Delivery::Changes.new(delivery)
      return [] unless changes.any?

      changes.entries_by_depot.map do |depot_name, entries|
        ChangesGroup.new(
          depot_name: depot_name.to_s.upcase,
          entries: entries.map do |entry|
            ChangesEntry.new(
              member_name: entry.member.name,
              dimmed: entry.ended? || entry.absent?,
              changes: entry.changes
            )
          end
        )
      end
    end

    def build_depot_pages
      ordered_baskets = @baskets.joins(:member).merge(Member.order_by_name)
      depots = Array(@target_depot || @depots)

      depots.flat_map { |depot| build_pages_for_depot(depot, ordered_baskets) }
    end

    def build_pages_for_depot(depot, ordered_baskets)
      baskets = ordered_baskets.where(depot: depot)
      shop_orders = @shop_orders.where(depot: depot)
      basket_sizes = basket_sizes_for(baskets)
      member_ids = (baskets.filled.pluck(:member_id) + shop_orders.pluck(:member_id)).uniq
      members_per_page = members_per_page_for(depot)
      members = depot.sort_delivery_sheet_members(Member.where(id: member_ids), baskets)
      slices = members.each_slice(members_per_page).to_a
      return [] if slices.empty?

      preloaded_baskets = baskets.includes(:membership, :baskets_basket_complements).to_a
      preloaded_shop_orders = shop_orders.includes(items: [ :product, { product_variant: :basket_complement } ]).to_a
      basket_complements = basket_complements_for(baskets, shop_orders)
      shop_products = shop_products_for(shop_orders)
      announcement = announcement_for(depot)&.text
      basket_content_table = build_depot_basket_content_table(depot, basket_sizes)

      raw_pages = []
      slices.each_with_index do |slice, slice_idx|
        sheet_table = build_depot_sheet_table(
          depot: depot,
          members: slice,
          baskets: preloaded_baskets,
          basket_sizes: basket_sizes,
          basket_complements: basket_complements,
          shop_orders: shop_orders,
          preloaded_shop_orders: preloaded_shop_orders,
          shop_products: shop_products)

        if basket_content_table && slice_idx == slices.size - 1
          if depot_basket_content_overflows?(depot, slice.size, basket_content_table.rows.size)
            raw_pages << [ sheet_table, nil ]
            raw_pages << [ nil, basket_content_table ]
          else
            raw_pages << [ sheet_table, basket_content_table ]
          end
        else
          raw_pages << [ sheet_table, nil ]
        end
      end

      total_pages = raw_pages.size
      raw_pages.each_with_index.map do |(sheet_table, bc_table), idx|
        DepotPage.new(
          depot_name: depot.public_name,
          announcement: announcement,
          page: idx + 1,
          total_pages: total_pages,
          sheet_table: sheet_table,
          basket_content_table: bc_table
        )
      end
    end

    def members_per_page_for(depot)
      if Current.org.delivery_pdf_member_info == "phones" || depot.delivery_sheets_mode == "home_delivery"
        16
      elsif Current.org.delivery_pdf_member_info == "food_note"
        19
      else
        22
      end
    end

    def depot_basket_content_overflows?(depot, member_count, product_count)
      row_h =
        if Current.org.delivery_pdf_member_info == "phones" || depot.delivery_sheets_mode == "home_delivery"
          36
        elsif Current.org.delivery_pdf_member_info == "food_note"
          30
        else
          26
        end
      cursor = PAGE_HEIGHT - 210.36 - 28 - member_count * row_h
      available_space = cursor - 100
      80 + product_count * 20 > available_space
    end

    def build_depot_sheet_table(depot:, members:, baskets:, basket_sizes:, basket_complements:, shop_orders:, preloaded_shop_orders:, shop_products:)
      home_delivery = depot.delivery_sheets_mode == "home_delivery"
      bs_size = basket_sizes.size
      bc_size = basket_complements.size
      has_shop_orders = shop_orders.any?
      sp_size = (has_shop_orders ? 1 : 0) + shop_products.size
      number_columns = bs_size + bc_size + sp_size

      _page_border, width, number_width, member_name_width, extra_width =
        fitted_table_geometry(
          number_columns,
          extra_width: 110,
          preferred_page_border: 20)
      address_width = home_delivery ? (member_name_width / 2.0) : 0
      name_col_width = member_name_width - address_width

      header_height, rotated_headers = build_depot_rotated_headers(
        basket_sizes: basket_sizes,
        basket_complements: basket_complements,
        has_shop_orders: has_shop_orders,
        shop_products: shop_products,
        table_width: width,
        offset_base: member_name_width,
        number_width: number_width)

      column_widths = [ name_col_width ]
      column_widths << address_width if home_delivery
      number_columns.times { column_widths << number_width }
      column_widths << extra_width

      header_cells = build_depot_header_cells(
        depot: depot,
        home_delivery: home_delivery,
        basket_sizes: basket_sizes,
        basket_complements: basket_complements,
        shop_orders: shop_orders,
        has_shop_orders: has_shop_orders,
        shop_products: shop_products)

      rows = members.map do |member|
        basket = baskets.find { |b| b.membership.member_id == member.id }
        shop_order = preloaded_shop_orders.find { |so| so.member_id == member.id }
        absent = basket&.absent? == true
        overlay = absent ? nil : @home_delivery_addresses_by_member_id[member.id]

        name_text = home_delivery ? member.name : Current.org.format_member_name_for_pdf(member.name)
        info_text = member_info_text(member)

        address_lines =
          if home_delivery
            if overlay
              overlay.sheet_address.to_s.split("\n")
            else
              [ member.street, "#{member.zip} #{member.city}" ]
            end
          end

        counters = build_depot_member_counters(
          basket: basket,
          shop_order: shop_order,
          absent: absent,
          basket_sizes: basket_sizes,
          basket_complements: basket_complements,
          has_shop_orders: has_shop_orders,
          shop_products: shop_products)

        extra_text =
          if absent
            Basket.human_attribute_name(:absent).upcase
          elsif home_delivery
            overlay ? overlay.sheet_note : member.delivery_note
          else
            ""
          end

        DepotMemberRow.new(
          name: name_text,
          info: info_text,
          absent: absent,
          address_lines: address_lines,
          address_overlay: home_delivery && overlay.present?,
          counters: counters,
          extra_text: extra_text.to_s,
          extra_overlay: home_delivery && !absent && overlay&.note.present?
        )
      end

      DepotSheetTable.new(
        width: width,
        name_col_width: name_col_width,
        address_col_width: address_width,
        home_delivery: home_delivery,
        header_height: header_height,
        rotated_headers: rotated_headers,
        column_widths: column_widths,
        header_cells: header_cells,
        rows: rows
      )
    end

    def build_depot_rotated_headers(basket_sizes:, basket_complements:, has_shop_orders:, shop_products:, table_width:, offset_base:, number_width:)
      items = []
      basket_sizes.each { |bs| items << [ bs.public_name, 8.5 ] }
      basket_complements.each { |bc| items << [ bc.public_name, 8.5 ] }
      items << [ I18n.t("shop.title_orders", count: 1), 8.5 ] if has_shop_orders
      shop_products.each { |product| items << [ product.delivery_sheet_name, 8.5 ] }

      build_rotated_headers(
        items: items,
        table_width: table_width,
        start_x: offset_base,
        number_width: number_width,
        max_height: 108,
        min_height: 44
      )
    end

    def build_depot_header_cells(depot:, home_delivery:, basket_sizes:, basket_complements:, shop_orders:, has_shop_orders:, shop_products:)
      cells = [
        DepotHeaderCell.new(
          text: Member.model_name.human,
          align: home_delivery ? :left : :right,
          shaded: false
        )
      ]
      if home_delivery
        cells << DepotHeaderCell.new(
          text: ::Delivery.human_attribute_name(:address),
          align: :left,
          shaded: false
        )
      end

      counter_idx = 0
      append_counter = ->(text) {
        cells << DepotHeaderCell.new(
          text: text,
          align: :center,
          shaded: counter_idx.even?
        )
        counter_idx += 1
      }

      basket_sizes.each { |bs| append_counter.call(cached_basket_sum(depot.id, bs.id).to_s) }
      basket_complements.each { |c| append_counter.call(shop_quantity(cached_complement_count(depot.id, c.id))) }
      append_counter.call(shop_orders.count.to_s) if has_shop_orders
      shop_products.each { |p| append_counter.call(shop_quantity(shop_orders.quantity_for(p))) }

      extra_label =
        case depot.delivery_sheets_mode
        when "signature" then ::Delivery.human_attribute_name(:signature)
        when "home_delivery" then ::Member.human_attribute_name(:note)
        end
      cells << DepotHeaderCell.new(
        text: extra_label.to_s,
        align: :right,
        shaded: false
      )
      cells
    end

    def build_depot_member_counters(basket:, shop_order:, absent:, basket_sizes:, basket_complements:, has_shop_orders:, shop_products:)
      values = []
      basket_sizes.each do |bs|
        values << ((basket && basket.basket_size_id == bs.id) ? display_quantity(basket.quantity) : "")
      end
      basket_complements.each do |c|
        quantity = basket&.baskets_basket_complements&.find { |bbc| bbc.basket_complement_id == c.id }&.quantity || 0
        if shop_order
          quantity += shop_order.items
            .select { |item| item.product_variant.basket_complement_id == c.id }
            .sum(&:quantity)
        end
        values << display_quantity(quantity)
      end
      if has_shop_orders
        values << (absent ? "–" : (shop_order ? "X" : ""))
      end
      shop_products.each do |p|
        values << if absent
          "–"
        elsif shop_order
          shop_order_item = shop_order.items.find { |i| i.product_id == p.id }
          display_quantity(shop_order_item&.quantity || 0)
        else
          ""
        end
      end

      values.each_with_index.map do |text, i|
        DepotCounterCell.new(
          text: text,
          shaded: i.even?,
          absent: absent
        )
      end
    end

    def member_info_text(member)
      case Current.org.delivery_pdf_member_info
      when "phones"
        phones = member.phones_array
        phones.map { |p| display_phone(p) }.join(", ") if phones.any?
      when "food_note"
        member.food_note.truncate(90) if member.food_note?
      end
    end

    def build_summary_basket_content_table
      return if @basket_contents.empty?

      products = @basket_contents.sort_by { |bc| bc.product.name }
      min_page_border, min_name_width =
        if products.size >= 24
          [ 14, 60 ]
        elsif products.size >= 16
          [ 16, 72 ]
        else
          [ 20, 80 ]
        end

      page_border, width, number_width, depot_name_width, _extra =
        fitted_table_geometry(
          products.size,
          preferred_page_border: 40,
          min_page_border: min_page_border,
          min_name_width: min_name_width,
          preferred_number_width: 40)

      col_tier = basket_content_column_tier(number_width)
      stack_units = col_tier.in?(%i[compact tight])
      angle = products.size >= 14 ? 90 : 45
      header_font_size =
        case col_tier
        when :tight then 7
        when :compact then 7.5
        else 8
        end

      header_height, rotated_headers = build_rotated_headers(
        items: products.map { |bc| [ bc.product.name, header_font_size ] },
        table_width: width,
        start_x: depot_name_width,
        number_width: number_width,
        max_height: angle == 90 ? 118 : 88,
        min_height: 44,
        angle: angle
      )

      columns = [
        Column.new(width: depot_name_width, align: :right, shaded: false, total: false, bold: false)
      ]
      products.size.times do |i|
        col_idx = i + 1
        columns << Column.new(
          width: number_width,
          align: stack_units ? :center : :right,
          shaded: col_idx.odd?,
          total: false,
          bold: false
        )
      end

      header_cells = [ BasketContentCell.new(text: Depot.model_name.human, unit: nil, align: :right) ]
      products.each do |bc|
        total_qty = @depots.sum { |depot| basket_content_depot_total(bc, [ depot.id ]) }
        header_cells << format_basket_content_cell(total_qty, bc.unit, stacked: stack_units)
      end

      rows = @depots.map do |depot|
        cells = [ BasketContentCell.new(text: depot.name, unit: nil, align: :right) ]
        products.each do |bc|
          qty = basket_content_depot_total(bc, [ depot.id ])
          cells << format_basket_content_cell(qty, bc.unit, stacked: stack_units)
        end
        cells
      end

      BasketContentTable.new(
        page_border: page_border,
        width: width,
        tier: summary_density_tier,
        col_tier: col_tier,
        variant: :summary,
        header_height: header_height,
        rotated_headers: rotated_headers,
        columns: columns,
        header_cells: header_cells,
        rows: rows
      )
    end

    def build_depot_basket_content_table(depot, basket_sizes)
      return if @basket_contents.empty?

      depot_contents = basket_content_for_depot(depot)
      return if depot_contents.empty?

      products = depot_contents.sort_by { |bc| bc.product.name }
      total_columns = basket_sizes.size + 1
      page_border, width, number_width, product_name_width, _extra =
        fitted_table_geometry(
          total_columns,
          preferred_page_border: 40,
          min_name_width: 80,
          preferred_number_width: 50)

      items = basket_sizes.map { |bs| [ bs.public_name, 9 ] }
      items << [ I18n.t("delivery.total"), 10, "#000000" ]
      header_height, rotated_headers = build_rotated_headers(
        items: items,
        table_width: width,
        start_x: product_name_width,
        number_width: number_width,
        max_height: 80,
        min_height: 40
      )

      columns = [
        Column.new(width: product_name_width, align: :right, shaded: false, total: false, bold: false)
      ]
      total_columns.times do |i|
        col_idx = i + 1
        columns << Column.new(
          width: number_width,
          align: :right,
          shaded: col_idx.odd?,
          total: false,
          bold: col_idx == total_columns
        )
      end

      rows = products.map do |bc|
        cells = [ BasketContentCell.new(text: bc.product.name, unit: nil, align: :right) ]
        basket_sizes.each do |bs|
          qty = bc.basket_quantity(bs)
          cells << format_basket_content_cell(qty, bc.unit, stacked: false)
        end
        total_qty = basket_content_depot_total(bc, [ depot.id ])
        cells << format_basket_content_cell(total_qty, bc.unit, stacked: false)
        cells
      end

      BasketContentTable.new(
        page_border: page_border,
        width: width,
        tier: :normal,
        col_tier: :normal,
        variant: :depot,
        header_height: header_height,
        rotated_headers: rotated_headers,
        columns: columns,
        header_cells: nil,
        rows: rows
      )
    end

    def display_quantity(quantity)
      quantity.to_d.zero? ? "" : shop_quantity(quantity)
    end

    def basket_content_for_depot(depot)
      depot_id = depot.is_a?(Depot) ? depot.id : depot
      @basket_contents.select { |bc| bc.depot_ids.include?(depot_id) }
    end

    def basket_content_depot_total(basket_content, depot_ids)
      return 0 if (basket_content.depot_ids & depot_ids).empty?

      basket_content.basket_sizes.sum do |bs|
        quantity_per_basket = basket_content.basket_quantity(bs)
        baskets_count = depot_ids.sum { |did| content_basket_sum(did, bs.id) }
        quantity_per_basket * baskets_count
      end
    end

    def format_basket_content_cell(quantity, unit, stacked:)
      return BasketContentCell.new(text: "\u2013", unit: nil, align: :center) if quantity.zero?

      value, unit_label = format_basket_content_parts(quantity, unit)
      if stacked
        BasketContentCell.new(text: value, unit: unit_label, align: :center)
      else
        BasketContentCell.new(text: "#{value}\u202F#{unit_label}", unit: nil, align: :right)
      end
    end

    def format_basket_content_parts(quantity, unit)
      case unit
      when "kg"
        if quantity < 1
          [ (quantity * 1000).to_i.to_s, "g" ]
        elsif quantity < 10
          [ number_with_precision(quantity, precision: 2), "kg" ]
        elsif quantity < 100
          [ number_with_precision(quantity, precision: 1), "kg" ]
        else
          [ quantity.to_i.to_s, "kg" ]
        end
      when "pc"
        [ quantity.to_i.to_s, "pc" ]
      end
    end
  end
end
