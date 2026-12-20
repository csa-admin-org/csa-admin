# frozen_string_literal: true

# Typed Liquid variable catalog per template surface, filtered by Current.org
# features and SEPA/shift configuration. Drives context-aware `/` prompts,
# URL pickers for buttons/links, and client-side syntax/typo validation.
class Liquid::VariableCatalog
  Variable = Data.define(:path, :kind, :item_schema)

  # Schema for each Drop class: field_name => [kind, nested_drop_or_item_schema]
  # Kinds: :scalar, :url, :boolean, :collection, :object, :rich_text
  DROP_SCHEMAS = {
    organization: {
      "name" => [ :scalar ],
      "url" => [ :url ],
      "email" => [ :scalar ],
      "phone" => [ :scalar ],
      "activity_phone" => [ :scalar, nil, feature: :activity ],
      "absences_included_mode" => [ :scalar, nil, feature: :absence ],
      "next_delivery" => [ :object, :delivery ]
    },
    public_organization: {
      "name" => [ :scalar ],
      "url" => [ :url ],
      "email" => [ :scalar ],
      "phone" => [ :scalar ]
    },
    member: {
      "name" => [ :scalar ],
      "email" => [ :scalar ],
      "balance" => [ :scalar ],
      "annual_fee" => [ :scalar ],
      "page_url" => [ :url ],
      "account_url" => [ :url ],
      "edit_card_url" => [ :url, nil, feature: :price_reductions ],
      "billing_url" => [ :url ],
      "absences_url" => [ :url, nil, feature: :absence ],
      "activities_url" => [ :url, nil, feature: :activity ],
      "membership_renewal_url" => [ :url ],
      "memberships_url" => [ :url ],
      "new_sepa_mandate_url" => [ :url, nil, sepa: true ],
      "sepa" => [ :boolean, nil, sepa: true ],
      "deliveries_url" => [ :url ],
      "billing_email" => [ :boolean ],
      "shop_url" => [ :url, nil, feature: :shop ],
      "shop_depot" => [ :object, :depot, feature: :shop ]
    },
    membership: {
      "start_date" => [ :scalar ],
      "end_date" => [ :scalar ],
      "state" => [ :scalar ],
      "renewal_state" => [ :scalar ],
      "first_delivery" => [ :object, :delivery ],
      "last_delivery" => [ :object, :delivery ],
      "next_delivery" => [ :object, :delivery ],
      "trial_baskets_count" => [ :scalar ],
      "activity_participations_demanded_count" => [ :scalar, nil, feature: :activity ],
      "activity_participations_accepted_count" => [ :scalar, nil, feature: :activity ],
      "activity_participations_missing_count" => [ :scalar, nil, feature: :activity ],
      "basket_size" => [ :object, :basket_size ],
      "price_reduction" => [ :object, :price_reduction, feature: :price_reductions ],
      "basket_quantity" => [ :scalar ],
      "basket_complements" => [ :collection, :basket_complement ],
      "basket_complement_names" => [ :scalar ],
      "basket_complements_description" => [ :scalar ],
      "depot" => [ :object, :depot ],
      "delivery_cycle" => [ :object, :delivery_cycle ],
      "absences_included" => [ :scalar, nil, feature: :absence ],
      "absences_used" => [ :scalar, nil, feature: :absence ],
      "absences_remaining" => [ :scalar, nil, feature: :absence ],
      "provisional_baskets" => [ :collection, :basket, feature: :absence ],
      "forced_baskets" => [ :collection, :basket, feature: :absence ]
    },
    basket: {
      "delivery" => [ :object, :delivery ],
      "description" => [ :scalar ],
      "complements_description" => [ :scalar ],
      "size" => [ :object, :basket_size ],
      "depot" => [ :object, :depot ],
      "quantity" => [ :scalar ],
      "shifted" => [ :boolean, nil, basket_shift: true ],
      "shifts" => [ :collection, :basket_shift, basket_shift: true ],
      "contents" => [ :collection, :basket_content, feature: :basket_content ],
      "complements" => [ :collection, :basket_complement ]
    },
    basket_size: {
      "id" => [ :scalar ],
      "name" => [ :scalar ],
      "price" => [ :scalar ]
    },
    basket_complement: {
      "id" => [ :scalar ],
      "quantity" => [ :scalar ],
      "name" => [ :scalar ],
      "description" => [ :scalar ]
    },
    basket_content: {
      "product" => [ :scalar ],
      "producer" => [ :scalar ],
      "product_url" => [ :url ],
      "quantity" => [ :scalar ],
      "unit" => [ :scalar ],
      "price" => [ :scalar ],
      "unit_price" => [ :scalar ]
    },
    basket_shift: {
      "new_delivery_date" => [ :scalar ],
      "old_delivery_date" => [ :scalar ],
      "description" => [ :scalar ]
    },
    delivery: {
      "date" => [ :scalar ],
      "date_iso" => [ :scalar ],
      "date_long" => [ :scalar ]
    },
    delivery_cycle: {
      "id" => [ :scalar ],
      "name" => [ :scalar ],
      "absences_included_annually" => [ :scalar, nil, feature: :absence ]
    },
    depot: {
      "id" => [ :scalar ],
      "name" => [ :scalar ],
      "member_note" => [ :scalar ]
    },
    absence: {
      "start_date" => [ :scalar ],
      "end_date" => [ :scalar ],
      "note" => [ :scalar ],
      "baskets_count" => [ :scalar ]
    },
    activity: {
      "title" => [ :scalar ],
      "description" => [ :scalar ],
      "date" => [ :scalar ],
      "date_long" => [ :scalar ],
      "period" => [ :scalar ],
      "place" => [ :scalar ],
      "place_url" => [ :url ],
      "participants_limit" => [ :scalar ],
      "participants_total_count" => [ :scalar ],
      "participants_missing_count" => [ :scalar ]
    },
    activity_participation: {
      "activity" => [ :object, :activity ],
      "participants_count" => [ :scalar ],
      "note" => [ :scalar ],
      "carpooling" => [ :collection, :carpooling ]
    },
    carpooling: {
      "member_name" => [ :scalar ],
      "member_phone" => [ :scalar ],
      "leaving_from_city" => [ :scalar ]
    },
    bidding_round: {
      "title" => [ :scalar ],
      "number" => [ :scalar ],
      "fiscal_year" => [ :scalar ],
      "information_text" => [ :rich_text ]
    },
    bidding_round_pledge: {
      "basket_size_price" => [ :scalar ]
    },
    invoice: {
      "number" => [ :scalar ],
      "date" => [ :scalar ],
      "state" => [ :scalar ],
      "entity_type" => [ :scalar ],
      "entity_number" => [ :scalar ],
      "entity_period" => [ :scalar ],
      "object_type" => [ :scalar ],
      "object_number" => [ :scalar ],
      "only_partially_paid" => [ :boolean ],
      "amount" => [ :scalar ],
      "missing_amount" => [ :scalar ],
      "overdue_notices_count" => [ :scalar ]
    },
    member_card: {
      "name" => [ :scalar ],
      "number" => [ :scalar ],
      "expires_on" => [ :scalar ],
      "card_name" => [ :scalar ]
    },
    price_reduction: {
      "id" => [ :scalar ],
      "name" => [ :scalar ],
      "amount" => [ :scalar ]
    },
    sepa_mandate: {
      "umr" => [ :scalar ],
      "signed_on" => [ :scalar ],
      "debtor_name" => [ :scalar ],
      "masked_iban" => [ :scalar ]
    }
  }.freeze

  # Root context mapping per MailTemplate title.
  MAIL_TEMPLATE_ROOTS = {
    "member_validated" => {
      "member" => [ :object, :member ],
      "waiting_list_position" => [ :scalar ],
      "waiting_basket_size_id" => [ :scalar ],
      "waiting_basket_size" => [ :object, :basket_size ],
      "waiting_depot_id" => [ :scalar ],
      "waiting_depot" => [ :object, :depot ],
      "waiting_delivery_cycle_id" => [ :scalar ],
      "waiting_delivery_cycle" => [ :object, :delivery_cycle ],
      "waiting_price_reduction" => [ :object, :price_reduction, feature: :price_reductions ],
      "member_card" => [ :object, :member_card, feature: :price_reductions ]
    },
    "member_activated" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ],
      "basket" => [ :object, :basket ]
    },
    "member_shop_depot_activated" => {
      "member" => [ :object, :member ],
      "shop_depot" => [ :object, :depot ]
    },
    "price_reduction_card_expiring" => {
      "member" => [ :object, :member ],
      "member_card" => [ :object, :member_card ]
    },
    "membership_renewal" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ]
    },
    "membership_renewal_reminder" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ]
    },
    "absence_included_reminder" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ]
    },
    "basket_initial" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ],
      "basket" => [ :object, :basket ]
    },
    "basket_final" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ],
      "basket" => [ :object, :basket ]
    },
    "basket_first" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ],
      "basket" => [ :object, :basket ]
    },
    "basket_last" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ],
      "basket" => [ :object, :basket ]
    },
    "basket_second_last_trial" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ],
      "basket" => [ :object, :basket ]
    },
    "basket_last_trial" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ],
      "basket" => [ :object, :basket ]
    },
    "absence_created" => {
      "member" => [ :object, :member ],
      "absence" => [ :object, :absence ]
    },
    "absence_baskets_shifted" => {
      "member" => [ :object, :member ],
      "absence" => [ :object, :absence ],
      "basket_shifts" => [ :collection, :basket_shift ]
    },
    "activity_participation_reminder" => {
      "member" => [ :object, :member ],
      "activity" => [ :object, :activity ],
      "activity_participation" => [ :object, :activity_participation ]
    },
    "activity_participation_validated" => {
      "member" => [ :object, :member ],
      "activity" => [ :object, :activity ],
      "activity_participation" => [ :object, :activity_participation ]
    },
    "activity_participation_rejected" => {
      "member" => [ :object, :member ],
      "activity" => [ :object, :activity ],
      "activity_participation" => [ :object, :activity_participation ]
    },
    "bidding_round_opened" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ],
      "bidding_round" => [ :object, :bidding_round ]
    },
    "bidding_round_opened_reminder" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ],
      "bidding_round" => [ :object, :bidding_round ]
    },
    "bidding_round_completed" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ],
      "bidding_round" => [ :object, :bidding_round ],
      "bidding_round_pledge" => [ :object, :bidding_round_pledge ]
    },
    "bidding_round_failed" => {
      "member" => [ :object, :member ],
      "membership" => [ :object, :membership ],
      "bidding_round" => [ :object, :bidding_round ],
      "bidding_round_pledge" => [ :object, :bidding_round_pledge ]
    },
    "invoice_created" => {
      "member" => [ :object, :member ],
      "invoice" => [ :object, :invoice ]
    },
    "invoice_cancelled" => {
      "member" => [ :object, :member ],
      "invoice" => [ :object, :invoice ]
    },
    "invoice_overdue_notice" => {
      "member" => [ :object, :member ],
      "invoice" => [ :object, :invoice ]
    },
    "sepa_mandate_confirmation" => {
      "member" => [ :object, :member ],
      "sepa_mandate" => [ :object, :sepa_mandate ]
    }
  }.freeze

  NEWSLETTER_ROOTS = {
    "today" => [ :scalar ],
    "subject" => [ :scalar ],
    "member" => [ :object, :member ],
    "membership" => [ :object, :membership ],
    "basket" => [ :object, :basket ],
    "future_activities" => [ :collection, :activity, feature: :activity ],
    "coming_activity_participations" => [ :collection, :activity_participation, feature: :activity ]
  }.freeze

  PUBLIC_NEWSLETTER_ROOTS = {
    "today" => [ :scalar ]
  }.freeze

  # Legacy aliases kept valid for syntax highlighting without cluttering prompts.
  LEGACY_PATHS = %w[invoice.object_type invoice.object_number].freeze

  def self.for_mail_template(title, org: Current.org)
    roots = MAIL_TEMPLATE_ROOTS.fetch(title.to_s).merge("organization" => [ :object, :organization ])
    new(roots, org: org)
  end

  def self.for_newsletter_template(org: Current.org)
    roots = NEWSLETTER_ROOTS.merge("organization" => [ :object, :organization ])
    new(roots, org: org)
  end

  def self.for_newsletter_block(public_only: false, org: Current.org)
    roots =
      if public_only
        PUBLIC_NEWSLETTER_ROOTS.merge("organization" => [ :object, :public_organization ])
      else
        NEWSLETTER_ROOTS.merge("organization" => [ :object, :organization ])
      end
    new(roots, org: org)
  end

  def initialize(roots, org: Current.org)
    @roots = roots
    @org = org
  end

  def variables
    @variables ||= collect_variables(@roots)
  end

  # Variables suitable for `{{ ... }}` prose output prompts.
  def output_variables
    variables.select { |v|
      v.kind.in?(%i[scalar url rich_text]) && !v.path.in?(LEGACY_PATHS)
    }
  end

  # Variables suitable for `{% if ... %}` / `{% for ... %}` tag prompts.
  def tag_variables
    variables.reject { |v| v.path.in?(LEGACY_PATHS) }
  end

  # URL variables suitable for button/link pickers.
  def url_variables
    variables.select { |v| v.kind == :url }
  end

  # Payload serialized into data attributes for client-side syntax validation
  # and URL dropdowns.
  def to_editor_config
    {
      validPaths: valid_paths,
      outputVariables: output_variables.map(&:path),
      collections: collection_schemas,
      urls: url_variables.map(&:path)
    }
  end

  # All valid dot-paths on the template's Drops (including object roots,
  # `.size`/`.first`/`.last` on collections, and feature-gated Drop methods
  # that return nil/false/[] when disabled so default templates never trigger
  # false-positive unknown-variable warnings).
  def valid_paths
    paths = Set.new
    @roots.each do |name, spec|
      paths << name
      kind, schema = spec[0], spec[1]
      if kind == :object
        collect_all_paths(name, schema, paths)
      elsif kind == :collection
        paths << "#{name}.size"
        paths << "#{name}.first"
        paths << "#{name}.last"
      end
    end
    paths.to_a.sort
  end

  # Maps collection path (e.g. `basket.contents`) to the list of valid relative
  # paths on each loop item (e.g. `["product", "producer", "quantity", ...]`).
  def collection_schemas
    schemas = {}
    collect_all_collections(@roots, schemas)
    schemas
  end

  private

  def collect_variables(spec_map, prefix: nil, depth: 0)
    return [] if depth > 3

    list = []
    spec_map.each do |name, spec|
      next unless active_spec?(spec)

      path = prefix ? "#{prefix}.#{name}" : name
      kind, schema = spec[0], spec[1]

      case kind
      when :object
        list << Variable.new(path: path, kind: :boolean, item_schema: nil) if depth == 0
        list.concat(collect_variables(DROP_SCHEMAS.fetch(schema), prefix: path, depth: depth + 1))
      when :collection
        list << Variable.new(path: path, kind: :collection, item_schema: schema)
      else
        list << Variable.new(path: path, kind: kind, item_schema: nil)
      end
    end
    list
  end

  def collect_all_paths(prefix, schema_key, paths, depth: 0)
    return if depth > 3

    DROP_SCHEMAS.fetch(schema_key).each do |name, spec|
      path = prefix ? "#{prefix}.#{name}" : name
      paths << path
      kind, nested = spec[0], spec[1]
      if kind == :object
        collect_all_paths(path, nested, paths, depth: depth + 1)
      elsif kind == :collection
        paths << "#{path}.size"
        paths << "#{path}.first"
        paths << "#{path}.last"
      end
    end
  end

  def collect_all_collections(spec_map, schemas, prefix: nil, depth: 0)
    return if depth > 3

    spec_map.each do |name, spec|
      path = prefix ? "#{prefix}.#{name}" : name
      kind, nested = spec[0], spec[1]
      if kind == :object
        collect_all_collections(DROP_SCHEMAS.fetch(nested), schemas, prefix: path, depth: depth + 1)
      elsif kind == :collection && nested
        item_paths = Set.new
        collect_all_paths(nil, nested, item_paths)
        schemas[path] = item_paths.to_a.sort
      end
    end
  end

  def active_spec?(spec)
    opts = spec[2]
    return true unless opts.is_a?(Hash)

    return false if opts[:feature] && !@org.feature?(opts[:feature])
    return false if opts[:sepa] && !@org.sepa_configured?
    return false if opts[:basket_shift] && !@org.basket_shift_enabled?

    true
  end
end
