# frozen_string_literal: true

# Handles activity participation tracking and calculations for memberships.
#
# Activity participations are optional volunteer hours that members contribute
# to the CSA. This concern manages the demanded, accepted, and missing counts,
# as well as the associated price adjustments.
#
# Key Concepts:
#   - demanded_annually: Number of participations expected based on basket size/complements
#   - demanded: Actual number demanded after applying delivery count ratio
#   - accepted: Number of participations completed or invoiced
#   - missing: Difference between demanded and accepted
#
# The activity feature can be disabled per organization via Current.org.feature?("activity").
#
module Membership::Activity
  extend ActiveSupport::Concern

  included do
    validates :activity_participations_demanded_annually,
      numericality: { greater_than_or_equal_to: 0, only_integer: true }
    validates :activity_participations_annual_price_change, numericality: true, allow_nil: true

    scope :activity_participations_missing_eq, ->(count) {
      where("MAX(activity_participations_demanded - activity_participations_accepted, 0) = ?", count.to_i)
    }
    scope :activity_participations_missing_gt, ->(count) {
      where("MAX(activity_participations_demanded - activity_participations_accepted, 0) > ?", count.to_i)
    }
    scope :activity_participations_missing_lt, ->(count) {
      where("MAX(activity_participations_demanded - activity_participations_accepted, 0) < ?", count.to_i)
    }

    before_validation :set_activity_participations_demanded_annually_default
    before_save :set_activity_participations
  end

  def activity_participations_annual_price_change=(price)
    if price.to_s.strip == ""
      super(nil)
    else
      super(rounded_price(price.to_f))
    end
  end

  def activity_participations_demanded_annually_by_default
    return 0 unless Current.org.feature?("activity")

    count = basket_quantity.to_i * basket_size&.activity_participations_demanded_annually.to_i
    memberships_basket_complements.each do |mbc|
      count += mbc.quantity.to_i * mbc.basket_complement&.activity_participations_demanded_annually.to_i
    end
    count
  end

  def activity_participations_demanded_diff_from_default
    activity_participations_demanded - activity_participations_default_demanded
  end

  def activity_participations_missing
    return 0 if trial? || trial_only?

    [ activity_participations_demanded - activity_participations_accepted, 0 ].max
  end

  def update_activity_participations_accepted!
    participations = member.activity_participations.not_rejected.during_year(fiscal_year)
    invoices = member.invoices.not_canceled.activity_participations_fiscal_year(fiscal_year)
    update_column(
      :activity_participations_accepted,
      participations.sum(:participants_count) + invoices.sum(:missing_activity_participations_count))
  end

  def clear_activity_participations_demanded!
    return unless Current.org.feature?("activity")

    update_column(:activity_participations_demanded, 0)
  end

  def can_clear_activity_participations_demanded?
    return false unless Current.org.feature?("activity")

    fiscal_year.past? && activity_participations_demanded > activity_participations_accepted
  end

  private

  def set_activity_participations
    if Current.org.feature?("activity")
      self.activity_participations_demanded = ActivityParticipationDemanded.new(self).count
      if activity_participations_annual_price_change.nil?
        self.activity_participations_annual_price_change =
          -1 * activity_participations_demanded_diff_from_default * Current.org.activity_price
      end
    else
      self.activity_participations_demanded = 0
      self.activity_participations_annual_price_change = 0
    end
  end

  def activity_participations_default_demanded
    copy = dup
    copy.member = member if member
    copy.force_activity_participations_demanded_annually = false
    copy.activity_participations_demanded_annually = activity_participations_demanded_annually_by_default
    ActivityParticipationDemanded.new(copy).count
  end

  def set_activity_participations_demanded_annually_default
    return unless activity_participations_demanded_annually.nil?
    return if Current.org.feature?("activity") && (basket_size.nil? || basket_quantity.nil?)

    self.activity_participations_demanded_annually = activity_participations_demanded_annually_by_default
  end
end
