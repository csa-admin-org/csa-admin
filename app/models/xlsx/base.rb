# frozen_string_literal: true

require "rubyXL"
require "rubyXL/convenience_methods"

# rubyXL 3.4.41 calls gsub on a raw-string cell that has no value.
# https://github.com/weshatheleopard/rubyXL/issues/490 is fixed on master; drop this with that release.
if RubyXL::VERSION == "3.4.41"
  RubyXL::Cell.prepend(Module.new do
    def value(args = {})
      return if datatype == RubyXL::DataType::RAW_STRING && raw_value.nil?

      super
    end
  end)
end

module XLSX
  class Base
    include ActionView::Helpers::NumberHelper
    include ActionView::Helpers::TextHelper
    include NumbersHelper
    include ApplicationHelper
    include NumbersHelper

    delegate :content_type, to: :workbook

    def data
      workbook.stream.string
    end

    def filename
      raise NotImplementedError
    end

    def file
      {
        io: workbook.stream,
        filename: filename,
        content_type: content_type
      }
    end

    private

    def workbook
      @workbook ||= RubyXL::Workbook.new
    end

    def add_worksheet(name)
      name = name.gsub(RubyXL::Workbook::SHEET_NAME_FORBIDDEN_CHARS, " ")
      if !@first_worksheet_used
        @worksheet = workbook.worksheets[0]
        @worksheet.sheet_name = name
        @first_worksheet_used = true
      else
        @worksheet = workbook.add_worksheet(name)
      end
      @line = 1
      @column = 0
      @worksheet
    end

    def add_headers(*cols)
      cols.each_with_index do |col, i|
        @worksheet.add_cell(0, i, col)
      end
      @worksheet.change_row_bold(0, true)
    end

    def add_print_header(text)
      @worksheet.header_footer ||= RubyXL::HeaderFooterSettings.new
      @worksheet.header_footer.odd_header = RubyXL::StringNode.new(value: text)
    end

    def default_border
      "none"
    end

    def add_column(header, values, border: default_border, align: "left", max_width: nil, min_width: 5, format: nil)
      values = Array(values)
      header_cell = @worksheet.add_cell(0, @column, header)
      header_cell.style_index = cell_style_index(bold: true, border:, align:)

      default_style_index = cell_style_index(border:, align:)
      formatted_style_index = format ? cell_style_index(border:, align:, format:) : default_style_index
      wrapped_style_index = nil
      wrapped_formatted_style_index = nil

      values.each_with_index do |val, i|
        cell = @worksheet.add_cell(i + 1, @column, val)
        if val.is_a?(String) && val.include?("\n")
          if format
            wrapped_formatted_style_index ||= cell_style_index(border:, align:, format:, wrap: true)
            cell.style_index = wrapped_formatted_style_index
          else
            wrapped_style_index ||= cell_style_index(border:, align:, wrap: true)
            cell.style_index = wrapped_style_index
          end
        else
          cell.style_index = (format && !val.nil?) ? formatted_style_index : default_style_index
        end
      end

      max_width ||= ([ header ] + values).map { |value| value.to_s.length }.max.to_i + 2
      @worksheet.change_column_width(@column, [ min_width, max_width ].max)
      @worksheet.cols.get_range(@column).style_index = default_style_index

      @column += 1
    end

    def add_money_cell(row, column, amount, precision: 2)
      cell = @worksheet.add_cell(row, column, money(amount, precision:))
      cell.style_index = cell_style_index(format: money_format(precision)) unless amount.nil?
      cell
    end

    def add_count_cell(row, column, amount)
      cell = @worksheet.add_cell(row, column, count(amount))
      cell.style_index = cell_style_index(format: count_format)
      cell
    end

    def add_quantity_cell(row, column, amount)
      cell = @worksheet.add_cell(row, column, quantity(amount))
      cell.style_index = cell_style_index(format: flexible_quantity_format)
      cell
    end

    def cell_style_index(bold: false, border: "none", align: nil, format: nil, wrap: false)
      @style_indices ||= {}
      @style_indices[[ bold, border, align, format, wrap ]] ||= begin
        xf = workbook.cell_xfs[0].dup
        if bold
          xf.font_id = bold_font_id
          xf.apply_font = true
        end
        if border && border != "none"
          xf.border_id = border_id_for(border)
          xf.apply_border = true
        end
        if format
          xf.num_fmt_id = number_format_id_for(format)
          xf.apply_number_format = true
        end
        if align || wrap
          xf.alignment = RubyXL::Alignment.new
          xf.alignment.horizontal = align if align
          xf.alignment.wrap_text = true if wrap
          xf.apply_alignment = true
        end
        workbook.register_new_xf(xf)
      end
    end

    def bold_font_id
      @bold_font_id ||= begin
        font = workbook.fonts[0].dup
        font.set_bold(true)
        id = workbook.fonts.find_index { |f| f == font }
        unless id
          id = workbook.fonts.size
          workbook.fonts << font
        end
        id
      end
    end

    def border_id_for(weight)
      return 0 if weight.nil? || weight == "none"

      @border_ids ||= {}
      @border_ids[weight] ||= begin
        border = workbook.borders[0].dup
        %i[top bottom left right].each do |side|
          border.set_edge_style(side, weight)
        end
        id = workbook.borders.find_index { |b| b == border }
        unless id
          id = workbook.borders.size
          workbook.borders << border
        end
        id
      end
    end

    def number_format_id_for(format_code)
      return 0 if format_code.nil?

      @number_format_ids ||= {}
      @number_format_ids[format_code] ||= workbook.stylesheet.register_number_format(format_code)
    end

    def add_empty_line
      @worksheet.add_cell(@line, 0)
      @line += 1
    end

    def t(key, **args)
      I18n.t("billing.#{key}", **args)
    end

    def money(amount, precision: 2)
      return if amount.nil?

      BigDecimal(amount.to_s).round(precision, :half_up).to_f
    end

    def quantity(amount, precision: 3)
      BigDecimal((amount || 0).to_s).round(precision, :half_up).to_f
    end

    def count(amount)
      (amount || 0).to_i
    end

    def money_price(unit_price, amount)
      return if unit_price.nil?

      money(BigDecimal(unit_price.to_s) * BigDecimal((amount || 0).to_s))
    end

    # [$CHF] is a currency token. A quoted "CHF" is text, which Numbers, Excel,
    # and LibreOffice file under Custom instead of Currency.
    def money_format(precision = 2)
      decimals = "0" * precision
      number = precision.positive? ? "#,##0.#{decimals}" : "#,##0"
      token = "[\$#{currency_symbol}]"
      positive = currency_format.sub("%u", token).sub("%n", number).tr(NumbersHelper::NBSP, " ")
      negative = currency_negative_format.sub("%u", token).sub("%n", number).tr(NumbersHelper::NBSP, " ")
      "#{positive};#{negative}"
    end

    def quantity_format(precision = 3)
      precision.positive? ? "0.#{"0" * precision}" : count_format
    end

    def count_format
      "0"
    end

    def flexible_quantity_format
      "0.##"
    end

    def percentage_format
      "0%"
    end
  end
end
