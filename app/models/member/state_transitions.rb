# frozen_string_literal: true

module Member::StateTransitions
  extend ActiveSupport::Concern

  WELCOME_EMAIL_RESEND_WINDOW = 2.weeks

  included do
    after_update :review_active_state!
  end

  def validate!(validator, send_email: true)
    invalid_transition(:validate!) unless pending?

    result = transaction { validate_pending_member!(validator) }
    deliver_validation_email! if result == true && send_email
    result
  end

  def review_active_state!
    return if pending?

    if current_or_future_membership
      if active?
        clear_waiting_membership_attributes! if waiting_started_at? || membership_request?
      else
        activate!
      end
    elsif shop_depot
      activate! unless active?
    elsif active?
      if waiting_started_at?
        update!(state: Member::WAITING_STATE)
      elsif last_membership&.renewal_annual_fee&.positive?
        support!(annual_fee: last_membership.renewal_annual_fee)
      elsif shares_number.positive?
        support!
      else
        deactivate!
      end
    end
  end

  def activate!
    membership = current_or_future_membership
    invalid_transition(:activate!) unless membership || shop_depot
    return if active?

    # A shop depot can activate a member who is still waiting for a membership.
    # Leave that request; only a real membership consumes it.
    clear_waiting_membership_attributes if membership
    self.state = Member::ACTIVE_STATE
    unless Current.org.annual_fee_support_member_only?
      self.annual_fee ||= Current.org.annual_fee
    end
    self.activated_at = Time.current
    save!

    if send_member_activated_email?
      MailTemplate.deliver(:member_activated, member: self)
    elsif send_member_shop_depot_activated_email?
      MailTemplate.deliver(:member_shop_depot_activated, member: self)
    end
  end

  def activate_for_membership!
    invalid_transition(:activate!) unless current_or_future_membership

    unless Current.org.annual_fee_support_member_only?
      self.annual_fee ||= Current.org.annual_fee
    end
    self.activated_at = Time.current
    save!

    if send_member_activated_email?
      MailTemplate.deliver(:member_activated, member: self)
    end
  end

  def support!(annual_fee: nil)
    invalid_transition(:support!) if support?

    assign_attributes(
      state: Member::SUPPORT_STATE,
      annual_fee: annual_fee || Current.org.annual_fee)
    clear_waiting_membership_attributes
    save!
  end

  def reject!
    invalid_transition(:reject!) unless can_reject?

    clear_waiting_membership_attributes
    self.waiting_promotion_id = nil
    self.state = Member::ACTIVE_STATE
    save!
  end

  def can_reject?
    pending_shop_depot_re_registration?
  end

  def pending_shop_depot_re_registration?
    pending? && use_shop_depot? && (membership_request? || !waiting_basket_size_id.nil?)
  end

  def deactivate!
    invalid_transition(:deactivate!) unless can_deactivate?

    attrs = {
      state: Member::INACTIVE_STATE,
      shop_depot: nil,
      shop_delivery_cycle: nil,
      annual_fee: nil,
      desired_shares_number: 0,
      waiting_started_at: nil
    }
    if shares_number.positive?
      attrs[:required_shares_number] = -1 * shares_number
    end

    assign_attributes(**attrs)
    clear_waiting_membership_attributes
    save!
  end

  def can_deactivate?
    !inactive? && !pending_shop_depot_re_registration? && (
      waiting?
      || support?
      || (!support? && !current_or_future_membership)
    )
  end

  def resend_welcome_email!
    return unless can_resend_welcome_email?

    MailTemplate.deliver(welcome_email_template, member: self)
  end

  def can_resend_welcome_email?
    emails? && !pending? && sessions.member_initiated.none? && recently_welcomed? &&
      MailTemplate.active_template?(welcome_email_template)
  end

  def welcome_email_template
    if current_or_future_membership
      :member_activated
    elsif Current.org.feature?(:shop) && shop_depot
      :member_shop_depot_activated
    elsif !pending?
      :member_validated
    end
  end

  private

  def recently_welcomed?
    at = case welcome_email_template
    when :member_activated, :member_shop_depot_activated then activated_at
    when :member_validated then validated_at
    end
    at.present? && at > WELCOME_EMAIL_RESEND_WINDOW.ago
  end

  def validate_pending_member!(validator)
    mark_as_validated_by(validator)
    membership_request? ? validate_membership_request! : validate_without_membership_request!
  end

  def mark_as_validated_by(validator)
    self.validated_at = Time.current
    self.validator = validator
  end

  def validate_membership_request!
    ensure_complete_membership_request!
    return validate_into_waiting_list! if waiting_list_validation?
    return refuse_taken_membership_year! if waiting_membership_year_taken?

    validate_with_direct_membership!
  end

  def refuse_taken_membership_year!
    errors.add(:base, :waiting_membership_year_taken)
    raise ActiveRecord::RecordInvalid, self
  end

  def validate_into_waiting_list!
    self.waiting_started_at ||= Time.current
    if shop_depot
      self.state = Member::ACTIVE_STATE
      self.activated_at ||= Time.current
    else
      self.state = Member::WAITING_STATE
    end
    apply_waiting_annual_fee
    save!
    true
  end

  def validate_with_direct_membership!
    save!
    membership = create_membership_from_waiting_request!
    association(:current_or_future_membership).reset
    activate!
    membership
  end

  def validate_without_membership_request!
    restoring_shop_member = pending_shop_depot_re_registration?
    clear_waiting_membership_attributes
    if restoring_shop_member
      self.state = Member::ACTIVE_STATE
      self.activated_at ||= Time.current
      save!
      true
    else
      self.state = support_after_validation? ? Member::SUPPORT_STATE : Member::INACTIVE_STATE
      save!
      !active?
    end
  end

  def waiting_list_validation?
    Current.org.waiting_list? && !direct_membership_start_requested?
  end

  def support_after_validation?
    !annual_fee.nil? || desired_shares_number.positive?
  end

  def deliver_validation_email!
    return unless emails?

    MailTemplate.deliver(:member_validated, member: self)
  end

  def send_member_activated_email?
    current_or_future_membership && send_activation_email?
  end

  def send_member_shop_depot_activated_email?
    Current.org.feature?(:shop) &&
      shop_depot &&
      !current_or_future_membership &&
      send_activation_email?
  end

  def send_activation_email?
    emails? &&
      (activated_at_previously_was.nil? || activated_at_previously_was < 1.week.ago)
  end
end
