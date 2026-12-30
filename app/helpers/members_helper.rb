# frozen_string_literal: true

module MembersHelper
  include NumbersHelper

  def promotion_state_tag(code)
    content_tag(:span, t("states.promotion.#{code.state}"), class: "status-tag", data: { status: code.state })
  end

  def promotion_claim_state(redemption)
    return "voided" if redemption.voided?
    return "expired" if redemption.expired?
    return "held" if redemption.commitment_required? && redemption.membership&.trial_only?
    return "applied" if redemption.on_committed_membership?

    "pending"
  end

  def promotion_claim_status(redemption)
    t("promotions.status.#{promotion_claim_state(redemption)}")
  end

  def promotion_claim_status_tag(redemption)
    status = promotion_claim_state(redemption)
    content_tag(:span, promotion_claim_status(redemption), class: "status-tag", data: { status: status })
  end



  def memberships_with_promotion_path(promotion)
    memberships_path(scope: :all, q: { with_promotion: promotion.id })
  end

  def promotion_options(current = nil)
    offers = Promotion.claimable.to_a
    offers.reject! { |offer| !offer.uses_remaining? }
    offers.unshift(current) if current && offers.none? { |offer| offer.id == current.id }
    offers.uniq(&:id).map { |offer| [ promotion_option_label(offer), offer.id ] }
  end

  def promotion_option_label(code)
    "#{code.name} (#{promotion_banner_amount(code)})"
  end

  def promotion_banner_amount(code)
    amount = "-#{number_to_rounded(code.amount, precision: 2, strip_insignificant_zeros: true)}"
    "#{amount}#{NumbersHelper::NBSP}#{currency_symbol}"
  end

  def promotion_banner_note(code)
    return t("members.members.promotion_banner.salary_basket") if current_member&.salary_basket?

    notes = []
    notes << t("members.members.promotion_banner.expires", date: l(code.ends_on, format: :short)) if code.ends_on
    notes << t("members.members.promotion_banner.commitment") if code.commitment_required?
    notes.presence&.join(" ")
  end

  RADIO_BUTTONS_MAX = 6
  DEPOT_FILTER_MIN = 8
  FEATURED_MEMBER_LIMIT = 8

  def price_reduction_options(reductions, selected_id: nil, blank_id: nil, data: {})
    # The blank value still posts nothing. Its generated id ends in "_"
    # while the label for does not, so clicking the row does nothing.
    # Collection item data replaces input_html[:data], so the refresh action
    # has to ride on every option or the program radios never fetch a quote.
    none = [
      collection_text(t("members.shared.price_reductions.none")),
      "",
      { checked: selected_id.blank?, id: blank_id, data: data.presence }.compact
    ]
    programs = reductions.map { |reduction|
      [
        collection_text(reduction.public_name, details: price_reduction_form_detail(reduction)),
        reduction.id,
        {
          checked: selected_id.to_s == reduction.id.to_s,
          data: {
            depot_ids: reduction.depot_ids.join(","),
            card_id: reduction.price_reduction_card_id
          }.merge(data)
        }
      ]
    }
    [ none, *programs ]
  end

  def price_reduction_form_detail(reduction, force_default: false)
    return reduction.form_detail if !force_default && reduction.form_detail?

    reduction.placeholder_form_detail.to_s
  end

  def notice_pane(icon_name = nil, &block)
    content_tag :div, class: "pane pane--notice" do
      concat icon(icon_name, class: "pane-icon") if icon_name
      concat content_tag(:span, capture(&block))
    end
  end

  def warning_pane(icon_name = nil, &block)
    content_tag :div, class: "pane pane--warning" do
      concat icon(icon_name, class: "pane-icon") if icon_name
      concat content_tag(:span, capture(&block))
    end
  end

  def link_with_session(member, session)
    content_tag(:span) {
      link = if member.is_a?(Unavailable)
        content_tag(:span, member.name, class: "muted-data")
      else
        auto_link(member).html_safe
      end

      if session && (!session.admin_id? && session.email)
        link += content_tag(:span, class: "is-block text-sm is-muted", title: Session.human_attribute_name(:email_session)) {
          session.email
        }
      end
      link
    }
  end

  def with_note_icon(note, reply: nil)
    if note.present?
      id = SecureRandom.hex(6)
      Arbre::Context.new({}, self) do
        div class: "cluster is-spread" do
          div yield
          div class: "cluster" do
            if reply&.dig(:to).present?
              helpers.note_popover(id, note, reply: reply)
            else
              helpers.tooltip(id, note, icon_name: "message-square-text")
            end
          end
        end
      end.html_safe
    else
      yield
    end
  end

  def note_popover(id, note, reply:)
    popover(id, icon_name: "message-square-text", label: t("attributes.note"), hover: true) do
      content_tag(:p, note) +
        content_tag(:div, class: "note-quote-reply") do
          note_mail_to(note, reply: reply)
        end
    end
  end

  def note_panel(note, reply: nil)
    content = tag.blockquote(class: "note-quote") {
      tag.p(note)
    }
    if reply&.dig(:to).present?
      content += tag.div(class: "note-quote-reply") {
        note_mail_to(note, reply: reply, class: "btn btn-sm")
      }
    end
    tag.div content, class: "panel-copy"
  end

  def members_collection(relation = nil, featured: nil)
    visible = kept_members(relation)
    featured_ids = featured_member_ids(featured, visible)
    return visible if featured_ids.blank?

    featured_members = visible.where(id: featured_ids).index_by(&:id).values_at(*featured_ids).compact
    others = visible.where.not(id: featured_ids).map { |member| [ member.name, member.id ] }
    [
      [ t("active_admin.searchable_select.recent"), featured_members.map { |member| [ member.name, member.id, { data: { recent: true } } ] } ],
      [ t("active_admin.searchable_select.all"), others ]
    ]
  end

  def searchable_select_input_html(extra = {})
    return extra if extra[:disabled]

    data = extra.fetch(:data, {})
    extra.merge(
      data: {
        controller: "searchable-select",
        searchable_select_placeholder_value: t("active_admin.searchable_select.placeholder"),
        searchable_select_empty_value: t("active_admin.searchable_select.no_results"),
        searchable_select_more_value: t("active_admin.searchable_select.keep_typing"),
        searchable_select_clear_value: t("active_admin.searchable_select.clear")
      }.merge(data)
    )
  end

  def searchable_select_collection(options, recent_ids)
    return options if recent_ids.empty?

    by_id = options.index_by { |(_, id, _)| id }
    recent = recent_ids.filter_map { |id| by_id[id] }
    return options if recent.empty?

    recent.each { |(_, _, html)| html[:data][:recent] = true }
    return options if recent.size == options.size

    others = options.reject { |(_, id, _)| recent_ids.include?(id) }
    [
      [ t("active_admin.searchable_select.recent"), recent ],
      [ t("active_admin.searchable_select.all"), others ]
    ]
  end

  private def kept_members(relation)
    collection = Member.kept
    return collection.order_by_name unless relation

    collection.where(id: member_ids_for_filter(relation)).order_by_name
  end

  # Index collections carry includes, sort, and pagination. Keep joins so
  # association filters still apply, and reselect member_id as a subquery.
  private def member_ids_for_filter(relation)
    relation = relation.all
    relation
      .except(:order, :limit, :offset, :includes, :preload, :eager_load)
      .unscope(where: "#{relation.klass.table_name}.member_id")
      .reselect(:member_id)
      .distinct
  end

  private def featured_member_ids(featured, visible)
    return if featured.nil?

    ids = recent_member_ids(featured) & visible.pluck(:id)
    return if ids.empty? || ids.size == visible.size

    ids
  end

  private def recent_member_ids(featured)
    table = featured.klass.table_name
    featured
      .unscope(:order, :limit, :offset, :includes, :select)
      .joins(:member)
      .merge(Member.kept)
      .group(:member_id)
      .order(Arel.sql("MAX(#{table}.created_at) DESC"))
      .limit(FEATURED_MEMBER_LIMIT)
      .pluck(:member_id)
  end

  def organization_billing_year_divisions_collection(data: {}, membership: nil)
    divisions = Current.org.billing_year_divisions

    # Still allow renewing with the current membership division
    if membership && divisions.exclude?(membership.billing_year_division)
      divisions << membership.billing_year_division
    end

    divisions.sort.map { |i|
      [
        I18n.t("billing.year_division.x#{i}"),
        i,
        data: data
      ]
    }
  end

  def basket_size_details(bs, force_default: false)
    return bs.form_detail if !force_default && bs.form_detail?

    @org_shares_numbers ||= BasketSize.visible.pluck(:shares_number).uniq
    details = []
    if bs.price.positive?
      details << "#{deliveries_based_price_info(bs.price, bs.billable_deliveries_counts)} (#{short_price(bs.price)} x #{deliveries_count(bs.billable_deliveries_counts)})"
    else
      details << deliveries_count(bs.billable_deliveries_counts)
    end
    details << activities_count(bs.activity_participations_demanded_annually)
    if @org_shares_numbers.size > 1
      details << shares_number(bs.shares_number)
    end
    details.compact.join(", ").html_safe
  end

  def basket_sizes_collection(membership: nil, no_basket_option: true, data: {}, no_basket_data: {})
    col = visible_basket_sizes(object: membership).map { |bs|
      [
        collection_text(bs.public_name, details: basket_size_details(bs)),
        bs.id,
        data: {
          form_min_value_min_value_param: bs.shares_number,
          activity: bs.activity_participations_demanded_annually
        }.merge(data)
      ]
    }
    if no_basket_option && (Current.org.member_support?)
      col << [
        collection_text(t("helpers.no_basket_size"),
          details:
            if Current.org.feature?("annual_fee") && Current.org.feature?("shares")
              t("helpers.no_basket_size_annual_fee_and_share")
            elsif Current.org.feature?("annual_fee")
              t("helpers.no_basket_size_annual_fee")
            elsif Current.org.feature?("shares")
              t("helpers.no_basket_size_share")
            end
        ),
        0,
        data: {
          form_min_value_min_value_param: Current.org.shares_number,
          activity: 0
        }.merge(no_basket_data)
      ]
    end
    col
  end

  def baskets_basket_complements(basket)
    complements = basket.delivery.basket_complements.visible.member_ordered
    existing_ids = basket.baskets_basket_complements.map(&:basket_complement_id)
    complements.each do |complement|
      unless complement.id.in?(existing_ids)
        basket.baskets_basket_complements.build(
          quantity: 0,
          basket_complement: complement)
      end
    end
    basket.baskets_basket_complements
  end

  def basket_prices_extra_collection(data: {}, current_price_extra: nil, org: Current.org, deliveries_counts: billable_deliveries_counts)
    return unless org.basket_price_extras?

    label_template = Liquid::Template.parse(org.basket_price_extra_label_for)
    details_template = Liquid::Template.parse(org.basket_price_extra_label_detail_for)
    extras = org[:basket_price_extras].dup
    extras << current_price_extra if current_price_extra
    extras.map(&:to_f).uniq.compact.sort.map do |extra|
      full_year_price = deliveries_based_price_info(extra, deliveries_counts) if extra.positive?
      details = details_template.render(
        "extra" => extra,
        "full_year_price" => full_year_price)

      label = label_template.render("extra" => extra).strip
      label = basket_price_extra_default_label(extra, org: org) if label.blank?
      text = collection_text(label, details: details)
      [ text, extra, data: data ]
    end
  end

  def basket_complement_details(bc, force_default: false, only_price_per_delivery: false)
    return bc.form_detail if !force_default && bc.form_detail?

    details = []
    if only_price_per_delivery
      details << t("helpers.price_per_delivery", price: short_price(bc.price))
    else
      details << basket_complement_delivery_count_detail(bc, with_tooltip: !force_default)
    end
    details << activities_count(bc.activity_participations_demanded_annually)
    details.compact.join(", ").html_safe
  end

  def basket_complement_delivery_count_detail(bc, with_tooltip: true)
    cycles = depots_delivery_cycles
    counts = cycles.map { |dc| dc.billable_deliveries_count_for_basket_complement(bc) }.uniq
    price_detail = "#{deliveries_based_price_info(bc.price, counts)} (#{short_price(bc.price)} x #{deliveries_count(counts)})".html_safe
    return price_detail unless with_tooltip && cycles.any? { |dc|
      dc.absences_included_count_for_basket_complement(bc).positive?
    }

    content_tag(:span, price_detail, title: t("helpers.basket_complement_absences_included"))
  end

  def basket_complement_label(bc, only_price_per_delivery: false)
    collection_text(bc.public_name, details: basket_complement_details(bc, only_price_per_delivery: only_price_per_delivery))
  end

  def member_form_depot_map_markers(depots)
    public_depot_markers(depots.select(&:maps_visible?))
  end

  def member_form_depot_map?(depots)
    Current.org.member_form_depot_map_enabled? && member_form_depot_map_markers(depots).any?
  end

  def depots_collection(depots: nil, membership: nil, basket: nil, delivery_cycle: nil, only_with_future_deliveries: false, show_price: true, only_price_per_delivery: false, data: {})
    year = form_deliveries_fy_year(membership) if only_with_future_deliveries
    (depots || visible_depots(
      object: membership || basket,
      delivery_cycle: delivery_cycle,
      only_with_future_deliveries: only_with_future_deliveries
    )).map { |d|
      cycle_ids = if year
        d.delivery_cycles.filter_map { |dc| dc.id if dc.deliveries_count_for(year).positive? }
      else
        d.delivery_cycle_ids
      end
      if membership && d.id == membership.depot_id && membership.delivery_cycle
        if !year || membership.delivery_cycle.deliveries_count_for(year).positive?
          cycle_ids |= [ membership.delivery_cycle_id ]
        end
      end
      [
        collection_text(d.public_name,
          details: depot_details(d, show_price: show_price, only_price_per_delivery: only_price_per_delivery),
          icon: map_icon(d)&.html_safe),
        d.id,
        data: {
          form_choices_limiter_values_param: cycle_ids.join(","),
          depot_name: d.public_name,
          depot_city: d.city,
          depot_zip: d.zip,
          depot_address: d.full_address
        }.compact.merge(data)
      ]
    }
  end

  def depot_details(d, show_price: true, only_price_per_delivery: false, force_default: false)
    return d.form_detail if !force_default && d.form_detail?

    details = []
    if show_price
      if only_price_per_delivery
        if d.price.positive?
          details << "#{t('helpers.price_per_delivery', price: short_price(d.price))}"
        end
      elsif billable_deliveries_counts.many?
        if d.price.positive?
          details << "#{deliveries_based_price_info(d.price, d.billable_deliveries_counts)} (#{short_price(d.price)} x #{deliveries_count(d.billable_deliveries_counts)})"
        elsif d.delivery_cycle_ids.sort != depots_delivery_cycle_ids
          details << deliveries_count(d.billable_deliveries_counts)
        end
      elsif d.price.positive?
        details << "#{deliveries_based_price_info(d.price, d.billable_deliveries_counts)} (#{t('helpers.price_per_delivery', price: short_price(d.price))})"
      end
    end
    if address = d.full_address
      details << address
    elsif d.street.present?
      details << d.street
    end
    details.compact.join(", ").html_safe
  end

  def delivery_cycle_details(dc, force_default: false, fy_year: nil)
    return dc.form_detail if !force_default && dc.form_detail?

    details = []
    count = if fy_year
      dc.deliveries_count_for(fy_year) - dc.absences_included_annually
    else
      dc.billable_deliveries_count
    end
    if dc.price.positive?
      counts = [ count ]
      details << "#{deliveries_based_price_info(dc.price, counts)} (#{short_price(dc.price)} x #{deliveries_count(counts)})"
    else
      details << deliveries_count(count)
    end
    absences_included_text = t("helpers.absences_included", count: dc.absences_included_annually)
    if dc.absences_included_annually.positive? && dc.public_name.to_s.exclude?(absences_included_text)
      details << absences_included_text
    end
    details.compact.join(", ")
  end

  def form_details_preview_frame(name, placeholders)
    turbo_frame_tag(
      "#{name}-form-details",
      class: "is-hidden",
      data: { form_details_preview_target: "frame" }) {
        tag.div(data: {
          form_details_preview_target: "payload",
          **placeholders.transform_keys { |locale| :"placeholder_#{locale}" }
        })
      }
  end

  def form_details_preview_placeholders(record, method_name)
    Current.org.languages.index_with { |locale|
      I18n.with_locale(locale) { public_send(method_name, record, force_default: true).to_s }
    }
  end

  def form_details_preview_prepare(record)
    case record
    when DeliveryCycle
      form_details_preview_stamp_cycle_counts!(record)
    when Depot
      if record.new_record? && record.delivery_cycle_ids.empty?
        record.delivery_cycle_ids = DeliveryCycle.kept.ids
      end
    end
    record
  end

  def form_details_preview_attrs(raw)
    if raw.respond_to?(:to_unsafe_h)
      raw.to_unsafe_h.with_indifferent_access
    elsif raw.is_a?(Hash)
      raw.with_indifferent_access
    else
      {}.with_indifferent_access
    end
  end

  def form_details_preview_organization(raw)
    attrs = form_details_preview_attrs(raw)
    org = Current.org.dup
    org.activity_price = attrs[:activity_price].presence || 0
    org.activity_participations_form_min = attrs[:activity_participations_form_min].presence
    org.activity_participations_form_max = attrs[:activity_participations_form_max].presence
    org
  end

  def form_details_preview_price_reduction(raw)
    attrs = form_details_preview_attrs(raw)
    PriceReduction.new(
      percentage: attrs[:percentage].presence,
      fixed_amount: attrs[:fixed_amount].presence,
      price_reduction_card_id: attrs[:price_reduction_card_id].presence,
      depot_ids: Array(attrs[:depot_ids]).compact_blank)
  end

  def form_details_preview_basket_size(raw)
    attrs = form_details_preview_attrs(raw)
    BasketSize.new(
      price: attrs[:price].presence || 0,
      activity_participations_demanded_annually: attrs[:activity_participations_demanded_annually].presence || 0,
      shares_number: attrs[:shares_number].presence,
      first_cweek: attrs[:first_cweek].presence,
      last_cweek: attrs[:last_cweek].presence)
  end

  def form_details_preview_basket_complement(raw)
    attrs = form_details_preview_attrs(raw)
    complement = BasketComplement.new(
      price: attrs[:price].presence || 0,
      activity_participations_demanded_annually: attrs[:activity_participations_demanded_annually].presence || 0)
    complement.current_delivery_ids = Array(attrs[:current_delivery_ids]).compact_blank
    complement.future_delivery_ids = Array(attrs[:future_delivery_ids]).compact_blank
    complement
  end

  def form_details_preview_depot(raw)
    attrs = form_details_preview_attrs(raw)
    depot = Depot.new(
      price: attrs[:price].presence || 0,
      street: attrs[:street],
      zip: attrs[:zip],
      city: attrs[:city])
    depot.delivery_cycle_ids = Array(attrs[:delivery_cycle_ids]).compact_blank
    depot
  end

  def form_details_preview_delivery_cycle(raw)
    attrs = form_details_preview_attrs(raw)
    cycle = DeliveryCycle.new(
      price: attrs[:price].presence || 0,
      absences_included_annually: attrs[:absences_included_annually].presence || 0,
      first_cweek: attrs[:first_cweek].presence,
      last_cweek: attrs[:last_cweek].presence,
      exclude_cweek_range: ActiveRecord::Type::Boolean.new.cast(attrs[:exclude_cweek_range]),
      week_numbers: attrs[:week_numbers].presence || "all")
    cycle.wdays = Array(attrs[:wdays]).compact_blank
    Current.org.languages.each do |locale|
      cycle.public_send("public_name_#{locale}=", attrs["public_name_#{locale}"])
    end
    form_details_preview_assign_periods(cycle, attrs[:periods_attributes])
    form_details_preview_stamp_cycle_counts!(cycle)
    cycle
  end

  def form_details_preview_assign_periods(cycle, nested)
    Array(nested&.values || nested).each do |period|
      next if ActiveRecord::Type::Boolean.new.cast(period[:_destroy])

      cycle.periods.build(
        from_fy_month: period[:from_fy_month].presence,
        to_fy_month: period[:to_fy_month].presence,
        results: period[:results].presence || "all")
    end
    cycle.periods.build(from_fy_month: 1, to_fy_month: 12) if cycle.periods.empty?
  end

  def form_details_preview_stamp_cycle_counts!(cycle)
    if Array(cycle.wdays).empty?
      cycle.deliveries_counts = {}
      return
    end

    year = Current.fy_year
    cycle.deliveries_counts = {
      year.to_s => cycle.deliveries(year).size,
      (year + 1).to_s => cycle.deliveries(year + 1).size
    }
    cycle.instance_variable_set(:@current_deliveries, nil)
    cycle.instance_variable_set(:@future_deliveries, nil)
  end

  def form_deliveries_fy_year(membership = nil)
    DeliveryCycle.member_form_deliveries_year(membership)
  end

  def visible_delivery_cycles_collection(membership: nil, only_with_future_deliveries: false, data: {})
    cycles = DeliveryCycle.for_member_form(membership, only_with_future_deliveries: only_with_future_deliveries)
    year = form_deliveries_fy_year(membership) if only_with_future_deliveries
    checked_id = selected_renewal_delivery_cycle_id(cycles, membership) if only_with_future_deliveries && membership

    cycles.map { |dc|
      text = collection_text(dc.public_name, details: delivery_cycle_details(dc, fy_year: year))
      [
        text,
        dc.id,
        data: data,
        checked: dc.id == checked_id
      ]
    }
  end

  def selected_renewal_delivery_cycle_id(cycles, membership)
    cycles.find { |dc| dc.id == membership&.delivery_cycle_id }&.id ||
      cycles.find { |dc| dc.depots.include?(membership&.depot) }&.id ||
      cycles.find(&:primary?)&.id ||
      cycles.first&.id
  end

  def terms_of_service_label
    docs = []
    if Current.org.charter_url
      docs << document_link(:charter, Current.org.charter_url)
    end
    if Current.org.statutes_url
      docs << document_link(:statutes, Current.org.statutes_url)
    end
    if Current.org.terms_of_service_url
      docs << document_link(:terms_of_service, Current.org.terms_of_service_url)
    end
    if Current.org.privacy_policy_url
      docs << document_link(:privacy_policy, Current.org.privacy_policy_url)
    end

    content_tag :span, class: "terms-label" do
      t(".terms_of_service_html", documents: docs.to_sentence.html_safe)
    end
  end

  def document_link(type, url)
    link_to t(".documents.#{type}"), url, target: "_blank", rel: "noopener noreferrer"
  end

  def display_address(member)
    safe_join([
      member.street,
      [ member.zip, member.city ].compact_blank.join(" ")
    ].compact_blank, tag.br)
  end

  def display_home_delivery_address(overlay)
    safe_join([
      overlay.name,
      overlay.street,
      [ overlay.zip, overlay.city ].compact_blank.join(" ")
    ].compact_blank, tag.br)
  end

  def display_member_city_with_zip(member)
    city = member.city.presence
    zip = member.zip.presence

    if city && zip
      "#{city} (#{zip})"
    else
      city || zip || member_empty_value
    end
  end

  def display_billing_address(member)
    safe_join([
      member.billing_info(:street),
      [ member.billing_info(:zip), member.billing_info(:city) ].compact_blank.join(" ")
    ].compact_blank, tag.br)
  end

  def display_emails(member)
    emails = member.emails_array - [ current_session.email ]
    parts = emails
    parts << content_tag(:i, current_session.email) unless current_session.admin_originated?
    parts.join(", ").html_safe
  end

  def member_empty_value
    content_tag(:span, t("active_admin.empty"), class: "attributes-table-empty-value")
  end

  def display_phones(member)
    parts = []
    member.phones_array.each do |phone|
      parts << phone_link(phone)
    end
    parts.join(", ").html_safe
  end

  def display_shares_number(member)
    parts = []
    if member.existing_shares_number&.positive?
      parts << t(".shares_number.existing", count: member.existing_shares_number)
    end
    invoiced_number = member.invoices.not_canceled.share.sum(:shares_number)
    if invoiced_number.positive?
      parts << link_to(
        t(".shares_number.invoiced", count: invoiced_number),
        invoices_path(q: { member_id_eq: member.id, entity_type_in: "Share" }, scope: :all))
    end
    if member.missing_shares_number.positive?
      parts << t(".shares_number.missing", count: member.missing_shares_number)
    end
    txt = parts.to_sentence.html_safe
    if member.shares_number > member.required_shares_number
      sign = member.required_shares_number.negative? ? "-" : ""
      txt += " (#{sign}#{t('.shares_number.required', count: member.required_shares_number.abs)})"
    end
    txt
  end

  def deliveries_based_price_info(price, counts = billable_deliveries_counts)
    if counts.many?
      prices = [ counts.min * price, counts.max * price ].select(&:positive?)
      if prices.many?
        cur_range(*prices.map { |p| price_info(p, unit: false) })
      elsif prices.one?
        price_info(prices.first)
      end
    else
      price_info(counts.first.to_i * price)
    end
  end

  def deliveries_count_range(counts = billable_deliveries_counts)
    if counts.many?
      [ counts.min, counts.max ].uniq.join("-")
    else
      counts.first.to_i
    end
  end

  def deliveries_count_range_with_absences(deliveries_counts, absences_counts)
    counts = Array(deliveries_counts)
    txt = deliveries_count_range(counts).to_s
    return txt unless counts.any?(&:positive?)
    absences = Array(absences_counts).select(&:positive?)
    txt += " (-#{[ absences.min, absences.max ].uniq.join("-")})" if absences.any?
    txt
  end

  def collection_as_plain_text(collection)
    collection.map { |item|
      html = item[0].to_s
      parts = html.scan(%r{<span[^>]*>(.*?)</span>}m).map { |m| strip_tags(m[0]).strip }
      parts = [ strip_tags(html).gsub(/\s+/, " ").strip ] if parts.empty?
      text = parts.reject(&:blank?).join(" – ")
      [ text, *item[1..] ]
    }
  end

  private

  def note_mail_to(note, reply:, **options)
    quoted = note.lines.map { |line| "> #{line}" }.join
    body = "#{quoted}\n\n"
    mail_options = { subject: "Re: #{reply[:subject]}", body: body }
    mail_options[:cc] = reply[:cc] if reply[:cc].present?
    mail_to(reply[:to],
      **mail_options,
      **options) do
      icon("message-square-reply", class: "icon-4") +
        I18n.t("active_admin.resource.show.reply")
    end
  end

  def deliveries_count(counts = billable_deliveries_counts)
    case counts
    when Array
      if counts.many?
        t("helpers.deliveries_counts_range", range: "#{counts.min}-#{counts.max}")
      else
        t("helpers.deliveries_count", count: counts.first.to_i)
      end
    when Integer
      t("helpers.deliveries_count", count: counts)
    end
  end

  def visible_basket_sizes(object: nil)
    ids = BasketSize.visible.pluck(:id)
    ids << object.basket_size_id if object
    BasketSize
      .where(id: ids.uniq)
      .member_ordered
      .to_a
  end

  def visible_depots(object: nil, delivery_cycle: nil, only_with_future_deliveries: false)
    depots = Depot
      .for_member_form(object)
      .includes(:group, :delivery_cycles)
      .member_ordered
      .to_a

    if delivery_cycle
      new_depots = depots.select { |d| delivery_cycle.in?(d.delivery_cycles) }
      if new_depots.empty?
        depots = [ object&.depot || depots.first ]
      else
        depots = new_depots
      end
    end

    if only_with_future_deliveries
      year = form_deliveries_fy_year(object.is_a?(Membership) ? object : nil)
      depots = depots.select { |d|
        d.delivery_cycles.any? { |dc| dc.deliveries_count_for(year).positive? }
      }
    end

    depots
  end

  def billable_deliveries_counts
    @billable_deliveries_counts ||=
      (visible_basket_sizes + visible_depots).map(&:billable_deliveries_counts).flatten.uniq.sort
  end

  def depots_delivery_cycles
    @depots_delivery_cycles ||= visible_depots.flat_map(&:delivery_cycles).uniq
  end

  def depots_delivery_cycle_ids
    @depots_delivery_cycle_ids ||= depots_delivery_cycles.map(&:id).sort
  end

  def short_price(price)
    precision = price_precision(price)
    case precision
    when 0; "%.2f" % price
    when 3; "~%.2f" % price.round_to_five_cents
    else
      "%.#{precision}f" % price
    end
  end

  def price_info(price, **options)
    options[:precision] ||= price_precision(price.round_to_five_cents)
    cur(price.round_to_five_cents, **options) if price.positive?
  end

  def price_precision(price)
    splitted = price.to_s.split(".")
    if splitted.many?
      decimals = splitted.last
      decimals.to_i == 0 ? 0 : [ decimals.length, 2 ].max
    else
      0
    end
  end

  def collection_text(text, details: nil, icon: nil)
    txts = [ "<div class='choice'>" ]
    txts << "<span class='choice-title'>#{text}</span>"
    if details.present?
      txts << "<span class='choice-details'>#{details}</span>"
    end
    txts << "</div>"
    if icon
      txts << "<div class='choice-icon'>#{icon}</div>"
    end
    txts.join.html_safe
  end

  def map_icon(depot)
    return unless location = depot_map_icon_location(depot)

    link_to depot_google_maps_url(location),
      title: depot_map_title(depot),
      aria: { label: depot_map_title(depot) },
      target: "_blank",
      rel: "noopener noreferrer" do
      icon "map", class: "map-icon", aria_hidden: true
    end
  end

  def home_delivery_overlay_for(basket)
    return unless basket.depot.delivery_sheets_mode == "home_delivery"
    return if basket.absent?

    @home_delivery_overlays_by_delivery_id&.[](basket.delivery_id)
  end

  def depot_map_link(depot)
    if location = depot_map_location(depot)
      link_to depot_google_maps_url(location), title: depot_map_title(depot), target: "_blank", rel: "noopener noreferrer", class: "depot-link" do
        h depot.public_name
      end
    else
      h depot.public_name
    end
  end

  def depot_google_maps_url(location)
    "https://www.google.com/maps?q=#{location}"
  end

  def depot_map_icon_location(depot)
    if feature?("maps")
      depot_map_coordinates(depot) if depot.maps_visible?
    else
      depot.full_address
    end
  end

  def depot_map_location(depot)
    depot_map_coordinates(depot) || depot.full_address
  end

  def depot_map_coordinates(depot)
    "#{depot.latitude},#{depot.longitude}" if depot.map_coordinates?
  end

  def depot_map_title(depot)
    depot.full_address || depot.public_name
  end

  def activities_count(count)
    return unless feature?("activity")
    return if count.zero?

    t("helpers.activities_count_per_year", count: count).gsub(/\s/, "&nbsp;")
  end

  def shares_number(number)
    return unless number

    t("helpers.shares_number", count: number)
  end

  def member_features_sentence
    features = []
    features << t(".features.activity_text") if feature?("activity")
    features << t(".features.absence_text") if feature?("absence")
    features << t(".features.deliveries_text")
    features << t(".features.billing_text")
    features.to_sentence
  end

  def member_information_title
    Current.org.member_information_title.presence || t("members.information.default_title")
  end
end
