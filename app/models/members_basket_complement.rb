# frozen_string_literal: true

class MembersBasketComplement < ApplicationRecord
  include HasDescription

  belongs_to :member, touch: true
  belongs_to :basket_complement

  validates :basket_complement_id, uniqueness: { scope: :member_id }
  validates :quantity, numericality: { only_integer: true, greater_than_or_equal_to: 1 }, presence: true
  validates :quantity,
    numericality: { only_integer: true, less_than_or_equal_to: Organization::MEMBER_FORM_MAX_QUANTITY },
    if: -> { member&.public_create }

  def description(public_name: false)
    describe(basket_complement, quantity, public_name: public_name)
  end
end
