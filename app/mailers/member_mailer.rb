# frozen_string_literal: true

class MemberMailer < ApplicationMailer
  include Templatable

  before_action :set_context

  def activated_email
    template_mail(@member,
      "member" => Liquid::MemberDrop.new(@member),
      "membership" => Liquid::MembershipDrop.new(@membership),
      "basket" => Liquid::BasketDrop.new(@basket))
  end

  def shop_depot_activated_email
    template_mail(@member,
      "member" => Liquid::MemberDrop.new(@member),
      "shop_depot" => Liquid::DepotDrop.new(@shop_depot))
  end

  def validated_email
    template_mail(@member,
      "member" => Liquid::MemberDrop.new(@member),
      "waiting_list_position" => waiting_list_position,
      "waiting_basket_size_id" => @member.waiting_basket_size_id,
      "waiting_basket_size" => @member.waiting_basket_size && Liquid::BasketSizeDrop.new(@member.waiting_basket_size),
      "waiting_depot_id" => @member.waiting_depot_id,
      "waiting_depot" => @member.waiting_depot && Liquid::DepotDrop.new(@member.waiting_depot),
      "waiting_delivery_cycle_id" => @member.waiting_delivery_cycle_id,
      "waiting_delivery_cycle" => @member.waiting_delivery_cycle && Liquid::DeliveryCycleDrop.new(@member.waiting_delivery_cycle),
      "waiting_price_reduction" => waiting_price_reduction_drop,
      "member_card" => waiting_member_card_drop)
  end

  private

  def waiting_price_reduction_drop
    reduction = @member.waiting_price_reduction
    return unless reduction

    Liquid::PriceReductionDrop.new(reduction)
  end

  def waiting_member_card_drop
    reduction = @member.waiting_price_reduction
    card = reduction && @member.member_card_for(reduction.price_reduction_card)
    Liquid::MemberCardDrop.new(card) if card
  end

  def waiting_list_position
    return unless @member.respond_to?(:waiting_for_membership?) && @member.waiting_for_membership?

    Member.waiting.order(:waiting_started_at, :id).pluck(:id).index(@member.id)&.+(1)
  end

  def set_context
    @member = params[:member]
    @membership = @member.current_or_future_membership
    @basket = @membership&.next_basket
    @shop_depot = params[:shop_depot] || @member.shop_depot
  end
end
