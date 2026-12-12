# frozen_string_literal: true

require "rounding"
require "bigdecimal"
require "stringio"

class Invoice < ApplicationRecord
  include HasFiscalYear
  include HasState
  include HasComment
  include Auditable
  include HasAttachments
  include HasCurrency
  include ActionView::Helpers::NumberHelper

  include Searchable

  # Sub-model concerns (order matters for callbacks!)
  include EntityType
  include SEPA
  include Processing
  include MembershipBilling
  include ActivityParticipationBilling
  include SharesBilling
  include Amounts

  UnprocessedError = Class.new(StandardError)

  attribute :activity_price, :decimal, default: -> { Current.org.activity_price }
  attr_writer :membership_amount_fraction, :send_email

  has_states :processing, :open, :closed, :canceled

  searchable :id, :amount, :date, priority: 3, date: :date

  # Include all open invoices in the search index regardless of date,
  # so unpaid invoices from older fiscal years remain findable.
  # Old open invoices that get closed/canceled are automatically pruned
  # by the nightly prune_stale_entries! job.
  def self.search_reindex_scope
    scope = where(date: search_min_date..)
    scope.or(open)
  end

  def search_indexable?
    open? || (date.present? && date >= self.class.search_min_date)
  end

  audited_attributes \
    :state,
    :sent_at,
    :sepa_direct_debit_order_uploaded_at,
    :sepa_direct_debit_order_id,
    :sepa_direct_debit_transaction_id,
    :sepa_direct_debit_submission_state,
    :sepa_direct_debit_submission_attempted_at,
    :sepa_direct_debit_pain_message_id,
    :sepa_direct_debit_pain_payload_sha256

  belongs_to :member
  has_many :items, class_name: "InvoiceItem", dependent: :destroy
  has_many :payments, dependent: :destroy

  accepts_nested_attributes_for :items, allow_destroy: true

  validates :member, presence: true
  validates :date, presence: true
  validate :organization_iban_must_be_present

  before_create :set_local_currency_code
  before_destroy :ensure_latest_invoice!
  after_destroy -> { self.class.reset_pk_sequence! }
  after_destroy -> { Billing::PaymentsRedistributor.redistribute!(member_id) }

  def self.ransackable_scopes(_auth_object = nil)
    super + %i[
      balance_eq balance_gt balance_lt
      sent_eq sepa_eq
      activity_participations_fiscal_year
      membership_eq
      entity_type_eq entity_type_in
    ]
  end

  def display_name
    "#{document_name} ##{id} (#{I18n.l date, format: :short})"
  end

  def document_name
    Current.org.invoice_document_name || model_name.human
  end

  def reference
    Billing.reference.new(self)
  end

  def attachments
    if entity&.respond_to?(:attachments)
      entity.attachments
    else
      super
    end
  end

  def latest?
    id == self.class.maximum(:id)
  end

  def entity_latest?
    return false unless entity_id?

    id == self.class.not_canceled.same_entity(self).maximum(:id)
  end

  def previously_canceled_entity_invoice_ids
    return [] unless entity_id?

    ids = []
    invoices = self.class.same_entity(self).where(id: ...id).order(id: :desc)
    invoices.each do |invoice|
      if invoice.canceled?
        ids << invoice.id
      else
        break
      end
    end
    ids.sort
  end

  def items_attributes=(attrs)
    return if attrs.empty?

    super
    self[:entity_type] = "Other" unless entity_type?
    self[:amount] = items.reject(&:marked_for_destruction?).sum { |item| item.amount.to_d }
  end

  def shop_order_section_description?(description)
    return false unless shop_order_group_type?

    shop_order_section_descriptions.include?(description)
  end

  def shop_order_section_descriptions
    return [] unless shop_order_group_type?

    @shop_order_section_descriptions ||= entity.orders.flat_map { |order|
      Current.org.languages.map { |locale|
        I18n.with_locale(locale) { order.invoice_section_description }
      }
    }
  end

  private

  def set_local_currency_code
    return unless Current.org.feature?(:local_currency)
    return unless member&.use_local_currency?
    if Current.org.local_currency_membership_annual_fee_only?
      return unless entity_type.in?(%w[Membership AnnualFee])
    end

    self.currency_code = Current.org.local_currency_code
  end

  def organization_iban_must_be_present
    return if Current.org.iban?

    errors.add(:base, :missing_iban)
  end

  def ensure_latest_invoice!
    throw :abort unless latest?
  end
end
