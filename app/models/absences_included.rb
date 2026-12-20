# frozen_string_literal: true

class AbsencesIncluded
  LIQUID_VARIABLES = %w[
    membership.baskets
    membership.full_year_deliveries
    membership.full_year_absences_included
    membership.started_fy_month
    membership.started_day
    membership.basket_size_id
    membership.depot_id
    membership.depot_group_id
    membership.delivery_cycle_id
  ].freeze

  class MembershipDrop < Liquid::Drop
    include MembershipLiquidIdentifiers

    def initialize(membership)
      @membership = membership
    end

    def full_year_absences_included
      @membership.absences_included_annually.to_f
    end

    def baskets
      @membership.baskets.count.to_f
    end

    def full_year_deliveries
      fy_deliveries_count.to_f
    end

    def depot_id
      @membership.depot_id
    end

    def depot_group_id
      @membership.depot&.group_id
    end

    private

    def fy_deliveries_count
      @membership.delivery_cycle.deliveries_in(@membership.fiscal_year.range).size
    end
  end

  class PreviewMembershipDrop < MembershipDrop
    def baskets
      return 0.to_f unless @membership.delivery_cycle && @membership.started_on && @membership.ended_on

      @membership.delivery_cycle.deliveries_in(@membership.period).size.to_f
    end
  end

  def initialize(membership, logic: Current.org.absences_included_logic)
    @membership = membership
    @strict_render = logic.is_a?(Liquid::Template)
    @liquid_template = @strict_render ? logic : Liquid::Template.parse(logic)
  end

  def count
    return 0 unless fy_deliveries_count.positive?
    return forced_count if @membership.force_absences_included_annually?
    return 0 unless @membership.absences_included_annually.positive?

    rendered_count(MembershipDrop.new(@membership))
  end

  def preview_count
    return unless @membership.delivery_cycle && @membership.started_on && @membership.ended_on
    return 0 unless fy_deliveries_count.positive?
    return forced_count if @membership.force_absences_included_annually?
    return 0 unless @membership.absences_included_annually.to_i.positive?

    rendered_count(PreviewMembershipDrop.new(@membership))
  end

  private

  def forced_count
    [ @membership.absences_included_annually.to_i, 0 ].max
  end

  def rendered_count(drop)
    context = { "membership" => drop }
    rendered = @strict_render ? @liquid_template.render!(context) : @liquid_template.render(context)
    [ rendered.to_i, 0 ].max
  end

  def fy_deliveries_count
    @membership.delivery_cycle.deliveries_in(@membership.fiscal_year.range).size
  end
end
