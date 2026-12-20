# frozen_string_literal: true

class ActivityParticipationDemanded
  LIQUID_VARIABLES = %w[
    member.salary_basket
    full_year_max_deliveries
    membership.full_year_deliveries
    membership.baskets
    membership.full_year_activity_participations
    membership.started_fy_month
    membership.started_day
    membership.basket_size_id
    membership.depot_id
    membership.depot_group_id
    membership.delivery_cycle_id
  ].freeze

  class MemberDrop < Liquid::Drop
    def initialize(member)
      @member = member
    end

    def salary_basket
      @member.salary_basket?
    end
  end

  class MembershipDrop < Liquid::Drop
    include MembershipLiquidIdentifiers

    def initialize(membership)
      @membership = membership
    end

    def full_year_deliveries
      [
        deliveries_count(@membership.fiscal_year.range),
        baskets
      ].max
    end

    def full_year_activity_participations
      @membership.activity_participations_demanded_annually.to_f
    end

    def baskets
      @baskets ||= deliveries_count(@membership.period)
    end

    def depot_id
      @membership.depot_id
    end

    def depot_group_id
      @membership.depot&.group_id
    end

    private

    def deliveries_count(range)
      @membership.delivery_cycle.deliveries_in(range).size.to_f
    end
  end

  def initialize(membership, logic: Current.org.activity_participations_demanded_logic)
    @membership = membership
    @strict_render = logic.is_a?(Liquid::Template)
    @liquid_template = @strict_render ? logic : Liquid::Template.parse(logic)
  end

  def count
    return @membership.activity_participations_demanded_annually.to_i if @membership.force_activity_participations_demanded_annually?

    context = {
      "member" => MemberDrop.new(@membership.member),
      "membership" => MembershipDrop.new(@membership),
      "full_year_max_deliveries" => full_year_max_deliveries
    }
    rendered = @strict_render ? @liquid_template.render!(context) : @liquid_template.render(context)
    rendered.to_i
  end

  private

  def full_year_max_deliveries
    DeliveryCycle.kept.map { |dc|
      dc.deliveries_count_for(@membership.fy_year)
    }.max
  end
end
