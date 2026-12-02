# frozen_string_literal: true

module XLSX
  class Delivery < Base
    include HasDescription

    def initialize(delivery, depot = nil)
      @delivery = delivery
      @baskets = @delivery.baskets.send(Current.org.delivery_basket_count_scope)
      @shop_orders = @delivery.shop_orders.all_without_cart
      @shop_products = @shop_orders.products_displayed_in_delivery_sheets
      @depots = Depot.where(id: (@baskets.pluck(:depot_id) + @shop_orders.pluck(:depot_id)).uniq)
      @basket_complements = BasketComplement.displayed_in_delivery_sheets.for(@baskets, @shop_orders)
      @basket_sizes = BasketSize.for(@baskets)

      unless depot
        build_summary_worksheet
        build_changes_worksheet
      end


      @baskets = @baskets.joins(:member).merge(Member.order_by_name)

      Array(depot || @depots).each do |d|
        build_depot_worksheet(d)
      end

      if Current.org.feature?("absence")
        build_absences_worksheet if !depot && @delivery.baskets.absent.any?
      end
    end

    def filename
      [
        t("delivery"),
        @delivery.display_number,
        @delivery.date.strftime("%Y%m%d")
      ].join("-") + ".xlsx"
    end

    private

    def build_summary_worksheet
      add_worksheet(t("summary"))

      total_label = Current.org.delivery_total_label
      cols = [ "", total_label ]
      cols += @basket_sizes.map(&:name)
      if @basket_complements.any?
        cols << ""
        cols += @basket_complements.map(&:name)
      end
      if @shop_orders.any?
        cols << ""
        cols << I18n.t("shop.title_orders", count: 2)
      end
      if @shop_products.any?
        cols << ""
        cols += @shop_products.map(&:delivery_sheet_name)
      end

      add_headers(*cols)

      @depots.each do |depot|
        add_baskets_line(depot)
      end
      add_empty_line

      @delivery.basket_summary_sections(depots: @depots).each do |section|
        section.rows.each do |row|
          add_baskets_line(row.depot_ids, title: row.title)
        end
        add_empty_line
      end

      add_baskets_line(nil, bold: true, title: total_label)

      if Current.org.feature?("absence")
        add_empty_line
        add_empty_line

        @worksheet.add_cell(@line, 0, ::Absence.model_name.human(count: 2))
        add_count_cell(@line, 1, @delivery.baskets.absent.sum(:quantity))
      end

      @worksheet.change_column_width(0, 35)
      (1..(2 + @basket_sizes.count + @basket_complements.count)).each do |i|
        @worksheet.change_column_width(i, 15)
        @worksheet.change_column_horizontal_alignment(i, "right")
      end
    end

    def add_baskets_line(depot, bold: false, title: nil)
      depot_ids = summary_depot_ids(depot)
      baskets = depot_ids ? @baskets.where(depot_id: depot_ids) : @baskets
      cols_count = 1
      @worksheet.add_cell(@line, 0, title || summary_depot_title(depot))
      add_count_cell(@line, 1, baskets.sum(:quantity))
      @basket_sizes.each_with_index do |basket_size, i|
        amount = baskets.where(basket_size_id: basket_size.id).sum(:quantity)
        cols_count += 1
        add_count_cell(@line, cols_count, amount)
      end


      shop_orders = depot_ids ? @shop_orders.where(depot_id: depot_ids) : @shop_orders
      if @basket_complements.any?
        cols_count += 1
        @basket_complements.each_with_index do |complement, i|
          amount = baskets.complement_count(complement)
          cols_count += 1
          if Current.org.feature?("shop")
            amount += shop_orders.complement_count(complement)
          end
          add_count_cell(@line, cols_count, amount)
        end
      end

      if shop_orders.any?
        cols_count += 2
        add_count_cell(@line, cols_count, shop_orders.count)
      end

      if @shop_products.any?
        cols_count += 1
        @shop_products.each_with_index do |product, i|
          amount = shop_orders.quantity_for(product)
          cols_count += 1
          add_quantity_cell(@line, cols_count, amount)
        end
      end

      @worksheet.change_row_bold(@line, bold)

      @line += 1
    end

    def summary_depot_ids(depot)
      return unless depot

      depot.respond_to?(:ids) ? depot.ids : Array(depot).map { |value| value.is_a?(Depot) ? value.id : value }
    end

    def summary_depot_title(depot)
      return depot.name if depot.respond_to?(:name)

      Depot.where(id: summary_depot_ids(depot)).map(&:name).to_sentence
    end

    def build_depot_worksheet(depot)
      baskets = @baskets.where(depot: depot).includes(:membership, :basket_size, :complements, baskets_basket_complements: :basket_complement)
      shop_orders = @shop_orders.where(depot: depot).includes(:member, items: { product_variant: :basket_complement })
      member_ids = (baskets.filled.pluck(memberships: :member_id) + shop_orders.pluck(shop_orders: :member_id)).uniq
      members = depot.sort_delivery_sheet_members(Member.where(id: member_ids), baskets)
      members.each do |member|
        member.basket = baskets.find { |b| b.membership.member_id == member.id }
        member.shop_order = shop_orders.find { |so| so.member_id == member.id }
      end

      overlays =
        if depot.delivery_sheets_mode == "home_delivery"
          HomeDeliveryAddress.by_member_id_for(@delivery, members)
        else
          {}
        end
      add_members_worksheet(depot.name, members, mode: depot.delivery_sheets_mode, overlays: overlays)
    end

    def build_absences_worksheet
      absent = @delivery.baskets.absent
      complements = absence_complements(absent)
      baskets = absent.includes(:membership, :member, :basket_size, :depot, :complements, baskets_basket_complements: :basket_complement)

      members = baskets.map(&:member).sort_by(&:name)
      members.each do |member|
        member.basket = baskets.find { |b| b.membership.member_id == member.id }
      end

      add_members_worksheet(
        ::Absence.model_name.human(count: 2),
        members,
        complements: complements,
        depot_column: true)
    end

    def absence_complements(baskets)
      ids = BasketComplement.displayed_in_delivery_sheets.for(baskets).pluck(:id) | @basket_complements.map(&:id)
      BasketComplement.where(id: ids).ordered
    end

    def add_members_worksheet(name, members, mode: "signature", overlays: {}, complements: @basket_complements, depot_column: false)
      border = mode == "home_delivery" ? "thin" : "none"

      name = worksheet_name(name, members.size)
      add_worksheet(name)

      add_column(
        Member.human_attribute_name(:name),
        members.map { |m| m.name },
        border: border)
      if depot_column
        add_column(
          Depot.model_name.human,
          members.map { |m| m.basket&.depot&.name },
          border: border)
      end
      add_column(
        Member.human_attribute_name(:phones),
        members.map { |m| m.phones_array.map { |p| display_phone(p) }.join(", ") },
        border: border)
      unless mode == "home_delivery"
        add_column(
          Member.human_attribute_name(:emails),
          members.map { |m| m.emails_array.join(", ") },
          border: border)
      end
      street_column = @column
      add_column(
        Member.human_attribute_name(:street),
        members.map { |m|
          overlay = overlay_for(m, overlays)
          overlay ? "#{overlay.name}\n#{overlay.street}" : m.street
        },
        border: border)
      zip_column = @column
      add_column(
        Member.human_attribute_name(:zip),
        members.map { |m|
          overlay = overlay_for(m, overlays)
          overlay ? overlay.zip : m.zip
        },
        border: border)
      city_column = @column
      add_column(
        Member.human_attribute_name(:city),
        members.map { |m|
          overlay = overlay_for(m, overlays)
          overlay ? overlay.city : m.city
        },
        border: border)
      add_column(
        Basket.model_name.human,
        members.map { |m| m.basket&.basket_description || "-" },
        border: border)
      complement_ids = complements.map(&:id).to_set
      if complements.any?
        add_column(
          Basket.human_attribute_name(:complement_ids),
          members.map { |m| basket_complements_description(m.basket, complement_ids) },
          border: border)
      end
      if Current.org.feature?("shop")
        add_column(
          I18n.t("shop.title_orders", count: 2),
          members.map { |m| m.shop_order ? "X" : "" },
          border: border)
        if complements.any?
          add_column(
            "#{Basket.human_attribute_name(:complement_ids)} (#{::Shop::Order.model_name.human(count: 1)})",
            members.map { |m| shop_order_complements_description(m.shop_order, complement_ids) },
            border: border)
        end
        if @shop_products.any?
          add_column(
            "#{::Shop::Product.model_name.human(count: 2)} (#{I18n.t('shop.title')})",
            members.map { |m|
              @shop_products.filter_map { |p|
                item = m.shop_order&.items&.find { |i| i.product_id == p.id }
                "#{item.delivery_quantity_label} #{p.name_with_single_variant}" if item
              }.join(", ")
            },
            border: border)
        end
      end
      unless mode == "home_delivery"
        add_column(
          Member.human_attribute_name(:food_note),
          members.map { |m| truncate(m.food_note, length: 80) },
          border: border)
      end
      if mode == "home_delivery"
        note_column = @column
        add_column(
          Member.human_attribute_name(:note),
          members.map { |m|
            overlay = overlay_for(m, overlays)
            truncate(overlay ? overlay.sheet_note : m.delivery_note, length: 160)
          },
          border: border)
        add_column(t("delivered_by"), members.map { |m| " " * 25 }, border: border)
        highlight_overlay_cells(members, overlays, street_column, zip_column, city_column, note_column)
      end
    end

    def overlay_for(member, overlays)
      return if member.basket&.absent?

      overlays[member.id]
    end

    def basket_complements_description(basket, complement_ids)
      return unless basket

      basket.baskets_basket_complements
        .select { |bbc| complement_ids.include?(bbc.basket_complement_id) }
        .filter_map(&:description)
        .to_sentence
        .presence
    end

    def shop_order_complements_description(shop_order, complement_ids)
      return unless shop_order

      shop_order.items.filter_map { |item|
        complement = item.product_variant.basket_complement
        next unless complement && complement_ids.include?(complement.id)

        describe(complement, item.quantity.to_i, public_name: true)
      }.to_sentence.presence
    end

    def highlight_overlay_cells(members, overlays, street_column, zip_column, city_column, note_column)
      members.each_with_index do |member, i|
        overlay = overlay_for(member, overlays)
        next unless overlay

        [ street_column, zip_column, city_column ].each do |col|
          highlight_cell(i + 1, col)
        end
        highlight_cell(i + 1, note_column) if overlay.note.present?
      end
    end

    def highlight_cell(row, col)
      cell = @worksheet.sheet_data[row][col]
      return unless cell

      cell.change_font_bold(true)
      cell.change_fill("BBBBBB")
    end

    def build_changes_worksheet
      changes = ::Delivery::Changes.new(@delivery)
      return unless changes.any?

      add_worksheet(I18n.t("delivery.changes"))

      add_column(
        Member.human_attribute_name(:name),
        changes.entries.map { |e| e.member.name })
      add_column(
        Depot.model_name.human,
        changes.entries.map { |e| e.depot_name })
      add_column(
        I18n.t("delivery.changes"),
        changes.entries.map { |e| e.description })
    end

    def t(key, *args)
      I18n.t("delivery.#{key}", *args)
    end

    def worksheet_name(name, extra = "")
      extra = " – #{extra}"
      extra_length = extra ? " – #{extra}".length : 0
      name.truncate(31 - extra_length) + extra
    end
  end
end
