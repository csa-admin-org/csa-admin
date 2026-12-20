# frozen_string_literal: true

require "rounding"

module ActiveAdmin::LiquidSettingsHelper
  PREVIEW_MAX_EXTRAS = 50
  PREVIEW_MAX_EXTRA_ABS = 1_000_000
  PREVIEW_LIQUID_LIMITS = {
    render_length_limit: 10_000,
    render_score_limit: 5_000,
    assign_score_limit: 5_000
  }.freeze

  def liquid_code_editor_data(variables, **extra)
    {
      mode: "liquid",
      code_editor_target: "editor",
      liquid_variables: Array(variables).to_json,
      **extra
    }
  end

  def basket_price_extra_editor_organization(org, activating: false)
    return org unless org[:basket_price_extras].empty? && org.errors.empty?
    return org unless activating || !org.feature?(:basket_price_extra)

    copy = org.dup
    copy[:basket_price_extras] = Organization::BasketPriceExtraFeature::DEFAULT_EXTRAS.dup
    copy
  end

  def basket_price_extra_preview_organization(raw_params = nil)
    org = Current.org.dup
    org[:basket_price_extras] = Current.org[:basket_price_extras].dup
    org[:basket_price_extra_titles] = Current.org[:basket_price_extra_titles].dup
    org[:basket_price_extra_public_titles] = Current.org[:basket_price_extra_public_titles].dup
    org[:basket_price_extra_labels] = Current.org[:basket_price_extra_labels].dup
    org[:basket_price_extra_label_details] = Current.org[:basket_price_extra_label_details].dup
    return org if raw_params.blank?

    attrs = form_details_preview_attrs(raw_params)
    if attrs[:basket_price_extras].is_a?(String)
      org.basket_price_extras = attrs[:basket_price_extras]
    end
    if attrs.key?(:basket_price_extra_dynamic_pricing) &&
        (attrs[:basket_price_extra_dynamic_pricing].is_a?(String) || attrs[:basket_price_extra_dynamic_pricing].nil?)
      org.basket_price_extra_dynamic_pricing = attrs[:basket_price_extra_dynamic_pricing]
    end
    Organization.languages.each do |locale|
      %w[
        basket_price_extra_title
        basket_price_extra_public_title
        basket_price_extra_label
        basket_price_extra_label_detail
      ].each do |attr|
        key = :"#{attr}_#{locale}"
        value = attrs[key]
        org.public_send("#{key}=", value) if attrs.key?(key) && (value.is_a?(String) || value.nil?)
      end
    end
    org
  end

  def basket_price_extra_preview_context(org = Current.org)
    basket_size =
      BasketSize.kept.visible.paid.first ||
      BasketSize.kept.paid.first ||
      BasketSize.kept.first
    delivery_cycle =
      DeliveryCycle.kept.visible.first ||
      DeliveryCycle.kept.first
    deliveries_counts = delivery_cycle ? Array(billable_deliveries_counts).select(&:positive?) : []
    cycle_deliveries_count =
      if delivery_cycle && basket_size
        delivery_cycle.billable_deliveries_count_for_basket_size(basket_size)
      elsif delivery_cycle
        delivery_cycle.billable_deliveries_count
      else
        org.deliveries_count(Current.fy_year)
      end.to_i
    if deliveries_counts.empty?
      deliveries_counts = [ cycle_deliveries_count ].select(&:positive?)
    end
    deliveries_counts = [ 40 ] if deliveries_counts.empty?
    deliveries_count = org.deliveries_count(Current.fy_year).to_i
    deliveries_count = deliveries_counts.max if deliveries_count.zero?
    cycle_count = cycle_deliveries_count.zero? ? deliveries_count : cycle_deliveries_count

    {
      basket_size: basket_size,
      delivery_cycle: delivery_cycle,
      deliveries_counts: deliveries_counts,
      deliveries_count: deliveries_count,
      cycle_count: cycle_count
    }
  end

  def basket_price_extra_preview_for(org, locale:, context: basket_price_extra_preview_context(org))
    I18n.with_locale(locale) do
      title = org.basket_price_extra_public_title
      extras = org[:basket_price_extras]
        .map(&:to_f)
        .select { |e| e.finite? && e.abs <= PREVIEW_MAX_EXTRA_ABS }
        .uniq
        .sort
        .first(PREVIEW_MAX_EXTRAS)
      return { title: title, options: [], error: nil, select_fallback: false } if extras.empty?

      label_template = parse_preview_liquid(org.basket_price_extra_label_for(locale))
      details_template = parse_preview_liquid(org.basket_price_extra_label_detail_for(locale))
      dynamic_template =
        if org.basket_price_extra_dynamic_pricing.present?
          parse_preview_liquid(org.basket_price_extra_dynamic_pricing)
        end

      basket_size = context[:basket_size]
      delivery_cycle = context[:delivery_cycle]
      deliveries_counts = context[:deliveries_counts]
      deliveries_count = context[:deliveries_count]
      cycle_count = context[:cycle_count]

      options = extras.map do |extra|
        full_year_price = deliveries_based_price_info(extra, deliveries_counts) if extra.positive?
        details = details_template.render!(
          "extra" => extra,
          "full_year_price" => full_year_price)
        label = label_template.render!("extra" => extra).strip
        label = basket_price_extra_default_label(extra, org: org) if label.blank?

        dynamic_note = nil
        if dynamic_template && basket_size
          calculated = dynamic_template.render!(
            org.basket_price_extra_dynamic_pricing_context(
              extra: extra,
              basket_size_price: basket_size.price,
              basket_size_id: basket_size.id,
              complements_price: 0.0,
              deliveries_count: deliveries_count,
              delivery_cycle: delivery_cycle,
              delivery_cycle_deliveries_count: (delivery_cycle ? cycle_count : 0.0))
          ).to_f
          yearly = calculated * cycle_count
          if calculated.finite? && yearly.finite?
            dynamic_note = t(
              "active_admin.organization_settings.basket_price_extra.preview_dynamic_note",
              per_basket: cur(calculated, currency_code: org.currency_code),
              yearly: cur(yearly, currency_code: org.currency_code))
          end
        end

        {
          extra: extra,
          label: label,
          details: details,
          dynamic_note: dynamic_note
        }
      end

      {
        title: title,
        options: options,
        error: nil,
        select_fallback: options.size > MembersHelper::RADIO_BUTTONS_MAX
      }
    end
  rescue Liquid::Error => e
    { title: org.basket_price_extra_public_title, options: [], error: e.message, select_fallback: false }
  end

  def basket_price_extra_editor_rows(org, label_overrides:, detail_parsed:)
    extras = org[:basket_price_extras].map(&:to_f)

    extras.map do |extra|
      {
        amount: extra,
        formatted_amount: organization_settings_number_value(BigDecimal(extra.to_s)),
        labels: org.languages.index_with { |l| label_overrides[l]&.[](extra) || "" },
        details: org.languages.index_with { |l| detail_parsed[l]&.dig(:overrides, extra) || "" }
      }
    end
  end

  def basket_price_extra_default_label_templates(org)
    org.languages.index_with do |locale|
      I18n.with_locale(locale) do
        {
          base: I18n.t("organization.basket_price_extra_label.base_price"),
          non_zero: basket_price_extra_default_label(1.0, org: org)
            .sub("+", "__SIGN__")
            .sub("1.00", "__AMOUNT__")
        }
      end
    end
  end

  def activity_participations_simulation(logic)
    template = parse_preview_liquid(logic)
    fy = simulation_fiscal_year
    cycles = simulation_delivery_cycles(fy)
    return { rows: [], error: nil, fy: fy, assumed_annual: false, annual: 0 } if cycles.empty?

    primary = cycles.find(&:primary?) || cycles.max_by { |dc| dc.deliveries_in(fy.range).size } || cycles.first
    basket_size =
      BasketSize.kept.where("activity_participations_demanded_annually > 0").order(:price).first ||
      BasketSize.kept.paid.first ||
      BasketSize.kept.first
    annual = basket_size&.activity_participations_demanded_annually.to_i
    assumed_annual = false
    if annual.zero?
      annual = [
        Current.org.activity_participations_form_min,
        Current.org.activity_participations_form_max
      ].filter_map { |v| v if v.to_i.positive? }.first || 4
      assumed_annual = true
    end
    depot = Depot.kept.visible.first || Depot.kept.first

    scenarios = [
      activity_simulation_row(
        label: t("active_admin.organization_settings.simulation.full_year"),
        cycle: primary, fy: fy, started_on: fy.beginning_of_year,
        annual: annual, basket_size: basket_size, depot: depot, logic: template),
      activity_simulation_row(
        label: t("active_admin.organization_settings.simulation.half_year"),
        cycle: primary, fy: fy, started_on: simulation_start_date(primary, fy, ratio: 0.5),
        annual: annual, basket_size: basket_size, depot: depot, logic: template),
      activity_simulation_row(
        label: t("active_admin.organization_settings.simulation.late_start"),
        cycle: primary, fy: fy, started_on: simulation_start_date(primary, fy, ratio: 0.8),
        annual: annual, basket_size: basket_size, depot: depot, logic: template),
      activity_simulation_row(
        label: Member.human_attribute_name(:salary_basket),
        cycle: primary, fy: fy, started_on: fy.beginning_of_year,
        annual: annual, basket_size: basket_size, depot: depot, logic: template, salary_basket: true)
    ]

    (cycles - [ primary ]).each do |cycle|
      scenarios << activity_simulation_row(
        label: t("active_admin.organization_settings.simulation.cycle_full_year", cycle: cycle.name),
        cycle: cycle, fy: fy, started_on: fy.beginning_of_year,
        annual: annual, basket_size: basket_size, depot: depot, logic: template)
    end

    {
      rows: scenarios,
      error: nil,
      fy: fy,
      assumed_annual: assumed_annual,
      annual: annual
    }
  rescue Liquid::Error => e
    { rows: [], error: e.message, fy: Current.fiscal_year, assumed_annual: false, annual: 0 }
  end

  def absences_included_simulation(logic)
    if logic.to_s.strip.blank?
      return {
        rows: [],
        error: I18n.t("errors.messages.blank"),
        fy: Current.fiscal_year,
        assumed_annual: false,
        annual: 0
      }
    end

    template = parse_preview_liquid(logic)
    fy = simulation_fiscal_year
    cycles = simulation_delivery_cycles(fy)
    return { rows: [], error: nil, fy: fy, assumed_annual: false, annual: 0 } if cycles.empty?

    cycles_with_absences = cycles.select { |dc| dc.absences_included_annually.positive? }
    primary =
      cycles_with_absences.find(&:primary?) ||
      cycles_with_absences.max_by { |dc| dc.deliveries_in(fy.range).size } ||
      cycles.find(&:primary?) ||
      cycles.first
    annual = primary.absences_included_annually.to_i
    assumed_annual = false
    if annual.zero?
      annual = 4
      assumed_annual = true
    end
    basket_size = BasketSize.kept.paid.first || BasketSize.kept.first
    depot = Depot.kept.visible.first || Depot.kept.first

    scenarios = [
      absences_simulation_row(
        label: t("active_admin.organization_settings.simulation.full_year"),
        cycle: primary, fy: fy, started_on: fy.beginning_of_year,
        annual: annual, basket_size: basket_size, depot: depot, logic: template),
      absences_simulation_row(
        label: t("active_admin.organization_settings.simulation.quarter_year"),
        cycle: primary, fy: fy, started_on: simulation_start_date(primary, fy, ratio: 0.25),
        annual: annual, basket_size: basket_size, depot: depot, logic: template),
      absences_simulation_row(
        label: t("active_admin.organization_settings.simulation.half_year"),
        cycle: primary, fy: fy, started_on: simulation_start_date(primary, fy, ratio: 0.5),
        annual: annual, basket_size: basket_size, depot: depot, logic: template),
      absences_simulation_row(
        label: t("active_admin.organization_settings.simulation.late_start"),
        cycle: primary, fy: fy, started_on: simulation_start_date(primary, fy, ratio: 0.8),
        annual: annual, basket_size: basket_size, depot: depot, logic: template)
    ]

    (cycles - [ primary ]).each do |cycle|
      cycle_annual = cycle.absences_included_annually.to_i
      cycle_annual = annual if cycle_annual.zero? && assumed_annual
      next if cycle_annual.zero?

      scenarios << absences_simulation_row(
        label: t("active_admin.organization_settings.simulation.cycle_full_year", cycle: cycle.name),
        cycle: cycle, fy: fy, started_on: fy.beginning_of_year,
        annual: cycle_annual, basket_size: basket_size, depot: depot, logic: template)
    end

    {
      rows: scenarios,
      error: nil,
      fy: fy,
      assumed_annual: assumed_annual,
      annual: annual
    }
  rescue Liquid::Error => e
    { rows: [], error: e.message, fy: Current.fiscal_year, assumed_annual: false, annual: 0 }
  end

  private

  def parse_preview_liquid(source)
    template = Liquid::Template.parse(String.new(source.to_s))
    PREVIEW_LIQUID_LIMITS.each do |attr, limit|
      template.resource_limits.public_send("#{attr}=", limit)
    end
    template
  end

  def simulation_fiscal_year
    current = Current.fiscal_year
    return current if Delivery.during_year(current.year).exists?

    next_fy = Current.org.fiscal_year_for(current.year + 1)
    return next_fy if Delivery.during_year(next_fy.year).exists?

    prev_fy = Current.org.fiscal_year_for(current.year - 1)
    return prev_fy if Delivery.during_year(prev_fy.year).exists?

    current
  end

  def simulation_delivery_cycles(fy)
    DeliveryCycle.kept.ordered.select { |dc| dc.deliveries_in(fy.range).any? }
  end

  def simulation_start_date(cycle, fy, ratio:)
    deliveries = cycle.deliveries_in(fy.range)
    if deliveries.many?
      index = (deliveries.size * ratio).floor.clamp(1, deliveries.size - 1)
      deliveries[index].date
    else
      days = ((fy.end_of_year - fy.beginning_of_year) * ratio).round
      fy.beginning_of_year + days.days
    end
  end

  def activity_simulation_row(label:, cycle:, fy:, started_on:, annual:, basket_size:, depot:, logic:, salary_basket: false)
    simulation_row(
      label: label, cycle: cycle, fy: fy, started_on: started_on, annual: annual,
      basket_size: basket_size, depot: depot,
      member: Member.new(salary_basket: salary_basket),
      activity_participations_demanded_annually: annual) { |membership|
      ActivityParticipationDemanded.new(membership, logic: logic).count
    }
  end

  def absences_simulation_row(label:, cycle:, fy:, started_on:, annual:, basket_size:, depot:, logic:)
    simulation_row(
      label: label, cycle: cycle, fy: fy, started_on: started_on, annual: annual,
      basket_size: basket_size, depot: depot,
      absences_included_annually: annual) { |membership|
      AbsencesIncluded.new(membership, logic: logic).preview_count || 0
    }
  end

  def simulation_row(label:, cycle:, fy:, started_on:, annual:, basket_size:, depot:, **attrs)
    membership = Membership.new(
      delivery_cycle: cycle,
      basket_size: basket_size,
      depot: depot,
      started_on: started_on,
      ended_on: fy.end_of_year,
      **attrs)

    {
      label: label,
      cycle_name: String.new(cycle.name.to_s),
      started_on: started_on,
      baskets: cycle.deliveries_in(membership.period).size,
      full_year_deliveries: cycle.deliveries_in(fy.range).size,
      annual: annual,
      result: yield(membership)
    }
  end
end
