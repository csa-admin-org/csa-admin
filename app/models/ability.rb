# frozen_string_literal: true

class Ability
  include CanCan::Ability

  MODELS_MAPPING = {
    delivery: [ Delivery, DeliveryCycle ],
    depot: [ Depot, DepotGroup ],
    membership: [ Membership, Basket, BasketShift, BasketOverride, Promotion, PromotionClaim ],
    billing: [ Invoice, Payment ],
    activity: [ Activity, ActivityParticipation, ActivityPreset ],
    basket_content: [ BasketContent, BasketContent::Product, Producer ],
    bidding_round: [ BiddingRound, BiddingRound::Pledge ],
    maps: [],
    member: [ Member, HomeDeliveryAddress ],
    price_reductions: [ PriceReduction, PriceReductionCard, MemberCard, MembershipPriceReduction ],
    member_information: [],
    sepa: [ SEPAMandate ],
    vat: [],
    shop: [
      Shop::Order,
      Shop::OrderItem,
      Producer,
      Shop::Product,
      Shop::SpecialDelivery,
      Shop::Tag
    ],
    newsletter: [
      Newsletter,
      MailDelivery,
      Newsletter::Segment,
      Newsletter::Template,
      Newsletter::Publication
    ]
  }

  def initialize(admin)
    can :read, [ ActiveAdmin::Page, ActiveAdmin::Comment, Audit ]
    can :read, non_discardable_models
    can :read, discardable_models, discarded_at: nil
    can :pdf, Invoice
    can :sepa_pain, Invoice
    can :sepa_pain_all, Invoice
    can :delivery, Shop::Order if Current.org.feature?("shop")
    can :read, Support::Ticket
    can :create, Support::Ticket
    can :reply, Support::Ticket
    can :create, Support::Message

    writable_models = []

    can :read, Organization
    if admin.permission.can_write?(:organization)
      can :update, Organization, id: Current.org.id
    end

    if admin.permission.superadmin?
      can :manage, BankConnection
    end

    if admin.permission.can_write?(:admin) && !Tenant.demo?
      can :manage, Admin
      can :invite, Admin
    end
    cannot :manage, Admin, email: Admin.ultra_email
    cannot :invite, Admin, email: Admin.ultra_email
    can :read, Admin, id: admin.id
    can :update, Admin, id: admin.id
    cannot :destroy, Admin, id: admin.id

    if admin.permission.can_write?(:basket_complement)
      writable_models += models_for(:basket_complement)
    end

    if admin.permission.can_write?(:basket_size)
      writable_models += models_for(:basket_size)
    end

    if admin.permission.can_write?(:comment)
      can :manage, ActiveAdmin::Comment
    end
    can :create, ActiveAdmin::Comment
    can :manage, ActiveAdmin::Comment, author: admin

    if admin.permission.can_write?(:delivery)
      writable_models += models_for(:delivery)
    end

    if admin.permission.can_write?(:permission)
      writable_models += models_for(:permission)
    end

    if admin.permission.can_write?(:mail_template)
      writable_models += models_for(:mail_template)
      can :preview, MailTemplate
    end

    can :become, Member

    if admin.permission.can_write?(:member)
      writable_models += models_for(:member)

      can :validate, Member, pending?: true
      can :reject, Member, can_reject?: true
      can :deactivate, Member, can_deactivate?: true
      can :disable_sepa, Member, can_disable_sepa?: true
      can :resend_welcome_email, Member
    end

    if admin.permission.can_write?(:membership)
      writable_models += models_for(:membership)

      can :create_membership, Member, can_create_membership?: true
      can :renew_all, Membership
      can :open_renewal_all, Membership
      can :open_renewal, Membership, can_open_renewal?: true
      can :clear_activity_participations_demanded, Membership, can_clear_activity_participations_demanded?: true
      can :mark_renewal_as_pending, Membership
      can :future_billing, Membership
      can :renew, Membership
      can :cancel, Membership, can_cancel?: true
      can :cancel_keep_support, Membership, can_cancel?: true if Current.org.feature?("annual_fee")
      can :stop, Membership, can_stop?: true
      can :force, Basket, can_force?: true
      can :unforce, Basket, can_unforce?: true
      can :archive, Promotion, discarded_at: nil
      can :unarchive, Promotion, discarded_at: nil
    end

    if admin.permission.can_write?(:billing)
      writable_models += models_for(:billing)

      can :recurring_billing, Member
      can :force_share_billing, Member
      can :send_email, Invoice, can_send_email?: true
      can :mark_as_sent, Invoice, can_be_mark_as_sent?: true
      can :upload_sepa_direct_debit_order, Invoice, sepa_direct_debit_order_uploadable?: true
      can :cancel, Invoice, can_cancel?: true, shop_order_type?: false
      can :import, Payment
      can :invoice_all, ActivityParticipation if Current.org.feature?("activity")
      can :ignore, Payment, can_ignore?: true
      can :unignore, Payment, can_unignore?: true
    end

    if admin.permission.can_write?(:depot)
      writable_models += models_for(:depot)
    end

    if admin.permission.can_write?(:announcement)
      writable_models += models_for(:announcement)
    end

    if admin.permission.can_write?(:absence)
      writable_models += models_for(:absence)
    end

    if Current.org.feature?("activity") && admin.permission.can_write?(:activity)
      writable_models += models_for(:activity)

      can :validate, ActivityParticipation, can_validate?: true
      can :reject, ActivityParticipation, can_reject?: true
    end

    if admin.permission.can_write?(:basket_content)
      writable_models += models_for(:basket_content)
    end

    if admin.permission.can_write?(:price_reductions)
      writable_models += models_for(:price_reductions)
    end

    if Current.org.feature?("bidding_round") && admin.permission.can_write?(:bidding_round)
      writable_models += models_for(:bidding_round)

      can :open, BiddingRound, can_open?: true
      can :complete, BiddingRound, can_complete?: true
      can :fail, BiddingRound, can_fail?: true
      can :export_csv, BiddingRound
    end

    if Current.org.feature?("shop") && admin.permission.can_write?(:shop)
      writable_models += models_for(:shop)

      can :invoice, Shop::Order, can_invoice?: true
      can :invoice_period, Shop::Order, can_invoice_period?: true
      can :cancel, Shop::Order, can_cancel?: true
      can :cancel, Shop::OrderGroup, can_cancel?: true
      can :cancel_shop_order_group, Invoice, shop_order_group_type?: true
    end

    if admin.permission.can_write?(:newsletter)
      writable_models += models_for(:newsletter)

      can :preview, [ Newsletter, Newsletter::Template ]
      can :unschedule, Newsletter
      can :send_email, Newsletter, can_send_email?: true
      can :withdraw_publication, Newsletter, can_withdraw_publication?: true
      can :deliver_missing_member, Newsletter, missing_delivery_emails_allowed?: true
      can :deliver_missing_email, MailDelivery, missing_emails_allowed?: true, session?: false
    end

    if admin.permission.can_write?(:member) || admin.permission.can_write?(:newsletter) || admin.permission.can_write?(:depot)
      can :destroy, EmailSuppression, unsuppressable?: true
    end

    if admin.ultra?
      can :manage, Admin
      cannot :destroy, Admin, id: admin.id
      can :manage, Session
      can :manage, Demo::PageVisit if Tenant.demo?
      can :update, Support::Ticket
      can :destroy, Support::Ticket
      can :mark_as_replied, Support::Ticket
    end

    can :create, writable_models
    can :update, writable_models, can_update?: true
    can :destroy, writable_models, can_destroy?: true
    can :batch_action, writable_models

    # Publications are side-effects of Newsletter#send!, not admin-created records.
    cannot :create, Newsletter::Publication
    cannot :batch_action, Newsletter::Publication

    if admin.permission.can_write?(:bidding_round) && !BiddingRound.can_create?
      cannot :create, BiddingRound
    end

    # Block write actions on discarded resources
    # For discardable models, only allow update/destroy on kept records
    writable_discardable = writable_models & discardable_models
    cannot :update, writable_discardable
    cannot :destroy, writable_discardable
    can :update, writable_discardable, can_update?: true, discarded_at: nil
    can :destroy, writable_discardable, can_destroy?: true, discarded_at: nil
  end

  private

  def available_models
    @available_models ||= Permission.features.map { |f| models_mapping(f) }.flatten
  end

  def discardable_models
    @discardable_models ||= available_models.select { |m| m.include?(Discard::Model) }
  end

  def non_discardable_models
    @non_discardable_models ||= available_models - discardable_models
  end

  def models_for(feature)
    models_mapping(feature) & available_models
  end

  def models_mapping(feature)
    MODELS_MAPPING[feature] || [ feature.to_s.classify.constantize ]
  end
end
