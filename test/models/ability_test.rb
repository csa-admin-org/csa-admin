# frozen_string_literal: true

require "test_helper"

class AbilityTest < ActiveSupport::TestCase
  test "superadmin permissions" do
    ability = Ability.new(admins(:ultra))

    assert ability.can?(:read, Organization)
    assert ability.can?(:update, Current.org)
    assert ability.can?(:manage, Admin)
    assert ability.can?(:manage, ActiveAdmin::Comment)
    assert ability.can?(:create, Absence)
    assert ability.can?(:manage, BankConnection)

    org(features: [])
    ability = Ability.new(admins(:ultra))

    assert_not ability.can?(:create, Absence)
    assert_not ability.can?(:read, PriceReduction)
    assert_not ability.can?(:read, PriceReductionCard)
    assert_not ability.can?(:read, MemberCard)
  end

  test "price reductions are readable when the feature is on" do
    org(features: Current.org.features | [ "price_reductions" ])
    ability = Ability.new(admins(:ultra))

    assert ability.can?(:read, PriceReduction)
    assert ability.can?(:create, PriceReduction)
    assert ability.can?(:update, PriceReduction)
    assert ability.can?(:read, PriceReductionCard)
    assert ability.can?(:create, PriceReductionCard)
    assert ability.can?(:update, PriceReductionCard)
    assert ability.can?(:read, MemberCard)
  end

  test "price reductions stay read-only without write permission" do
    org(features: [ "price_reductions" ])
    ability = Ability.new(admins(:external))

    assert ability.can?(:read, PriceReduction)
    assert_not ability.can?(:create, PriceReduction)
    assert_not ability.can?(:create, PriceReductionCard)
  end

  test "read only permissions" do
    admin = admins(:external)
    ability = Ability.new(admin)

    assert ability.can?(:read, ActiveAdmin::Page)
    assert ability.can?(:pdf, Invoice)
    assert ability.can?(:read, Organization)
    assert_not ability.can?(:manage, Admin)
    assert_not ability.can?(:destroy, admin)
    assert ability.can?(:update, admin)
    assert ability.can?(:read, ActiveAdmin::Comment)
    assert ability.can?(:create, ActiveAdmin::Comment)
    assert_not ability.can?(:manage, active_admin_comments(:super_admin))
    assert ability.can?(:manage, active_admin_comments(:external))
    assert ability.can?(:become, Member)
    assert_not ability.can?(:batch_action, Member)
    assert_not ability.can?(:batch_action, Membership)
    assert_not ability.can?(:batch_action, Invoice)
    assert_not ability.can?(:batch_action, Shop::Product)
  end

  test "member write permissions" do
    admin = admins(:external)
    admin.permission.update!(rights: { member: :write })
    ability = Ability.new(admin)

    assert ability.can?(:create, Member)
    assert ability.can?(:update, Member)
    assert ability.can?(:batch_action, Member)
    assert ability.can?(:become, Member)
    assert ability.can?(:validate, Member.new(state: "pending"))
    assert ability.can?(:create, HomeDeliveryAddress)
    assert ability.can?(:update, HomeDeliveryAddress)
    assert ability.can?(:destroy, HomeDeliveryAddress)
  end

  test "membership write permissions" do
    travel_to "2024-05-01"
    admin = admins(:external)
    admin.permission.update!(rights: { membership: :write })
    ability = Ability.new(admin)

    assert ability.can?(:create, Membership)
    assert ability.can?(:update, Membership)
    assert ability.can?(:update, Basket)
    assert ability.can?(:batch_action, Membership)
    assert ability.can?(:renew_all, Membership)
    assert ability.can?(:open_renewal_all, Membership)
    assert ability.can?(:open_renewal, Membership)
    assert ability.can?(:mark_renewal_as_pending, Membership)
    assert ability.can?(:future_billing, Membership)
    assert ability.can?(:renew, Membership)
    assert ability.can?(:cancel, Membership)
    assert ability.can?(:destroy, memberships(:jane))
    assert ability.cannot?(:destroy, memberships(:john))
    assert ability.can?(:stop, memberships(:jane))
    assert ability.cannot?(:stop, memberships(:john))
    assert ability.can?(:create_membership, Member)
  end

  test "billing write permissions" do
    admin = admins(:external)
    admin.permission.update!(rights: { billing: :write })
    ability = Ability.new(admin)

    assert ability.can?(:create, Invoice)
    assert ability.can?(:update, Invoice)
    assert ability.can?(:batch_action, Invoice)
    assert ability.can?(:create, Payment)
    assert ability.can?(:update, Payment)
    assert ability.can?(:batch_action, Payment)
    assert ability.can?(:recurring_billing, Member)
    assert ability.can?(:force_share_billing, Member)
    assert ability.can?(:send_email, Invoice)
    assert ability.can?(:cancel, Invoice)
    assert ability.can?(:import, Payment)

    invoice = invoices(:annual_fee)
    assert ability.can?(:send_email, invoice)

    invoice.member.update!(emails: "")
    assert_not ability.can?(:send_email, invoice)

    invoice.member.update!(emails: "", billing_email: "billing@test.com")
    assert ability.can?(:send_email, invoice)
  end

  test "newsletter write permissions include withdraw publication" do
    admin = admins(:external)
    admin.permission.update!(rights: { newsletter: :write })
    ability = Ability.new(admin)

    newsletter = Newsletter.new
    newsletter.define_singleton_method(:can_withdraw_publication?) { true }
    assert ability.can?(:withdraw_publication, newsletter)

    newsletter.define_singleton_method(:can_withdraw_publication?) { false }
    assert_not ability.can?(:withdraw_publication, newsletter)
  end

  test "newsletter write cannot create or mutate publications directly" do
    admin = admins(:external)
    admin.permission.update!(rights: { newsletter: :write })
    ability = Ability.new(admin)
    publication = Newsletter::Publication.new

    assert ability.can?(:read, Newsletter::Publication)
    assert_not ability.can?(:create, Newsletter::Publication)
    assert_not ability.can?(:update, publication)
    assert_not ability.can?(:destroy, publication)
    assert_not ability.can?(:batch_action, Newsletter::Publication)
  end

  test "newsletter read only cannot withdraw publication" do
    admin = admins(:external)
    ability = Ability.new(admin)

    newsletter = Newsletter.new
    newsletter.define_singleton_method(:can_withdraw_publication?) { true }
    assert_not ability.can?(:withdraw_publication, newsletter)
  end

  test "shop write permissions" do
    org(features: [ :shop ])
    admin = admins(:external)
    admin.permission.update!(rights: { shop: :write })
    ability = Ability.new(admin)

    assert ability.can?(:create, Shop::Order)
    assert ability.can?(:update, Shop::Order)
    assert ability.can?(:batch_action, Shop::Order)
    assert ability.can?(:create, Shop::Product)
    assert ability.can?(:update, Shop::Product)
    assert ability.can?(:batch_action, Shop::Product)
    assert ability.can?(:create, Producer)
    assert ability.can?(:update, Producer)
    assert_not ability.can?(:create, BasketContent::Product)
    assert ability.can?(:create, Shop::Tag)
    assert ability.can?(:update, Shop::Tag)
    assert ability.can?(:invoice, Shop::Order)
    assert ability.can?(:cancel, Shop::Order)
    assert ability.can?(:delivery, Shop::Order)
  end

  test "shop delivery PDF permissions" do
    org(features: [ :shop ])

    assert Ability.new(admins(:external)).can?(:delivery, Shop::Order)
    assert Ability.new(admins(:super)).can?(:delivery, Shop::Order)
    assert Ability.new(admins(:ultra)).can?(:delivery, Shop::Order)

    org(features: [])

    assert_not Ability.new(admins(:external)).can?(:delivery, Shop::Order)
    assert_not Ability.new(admins(:super)).can?(:delivery, Shop::Order)
    assert_not Ability.new(admins(:ultra)).can?(:delivery, Shop::Order)
  end

  test "mail preview permissions" do
    read_only = admins(:external)
    read_only_ability = Ability.new(read_only)
    assert_not read_only_ability.can?(:preview, MailTemplate)
    assert_not read_only_ability.can?(:preview, Newsletter)
    assert_not read_only_ability.can?(:preview, Newsletter::Template)

    read_only.permission.update!(rights: { newsletter: :write })
    newsletter_ability = Ability.new(read_only)
    assert_not newsletter_ability.can?(:preview, MailTemplate)
    assert newsletter_ability.can?(:preview, Newsletter)
    assert newsletter_ability.can?(:preview, Newsletter::Template)

    super_ability = Ability.new(admins(:super))
    assert super_ability.can?(:preview, MailTemplate)
    assert super_ability.can?(:preview, Newsletter)
    assert super_ability.can?(:preview, Newsletter::Template)
  end

  test "basket content write can manage producers without shop" do
    org(features: [ :basket_content ])
    admin = admins(:external)
    admin.permission.update!(rights: { basket_content: :write })
    ability = Ability.new(admin)

    assert ability.can?(:read, Producer)
    assert ability.can?(:create, Producer)
    assert ability.can?(:update, Producer)
    assert_not ability.can?(:read, Shop::Product)
  end

  test "producer is hidden when shop and basket content are off" do
    org(features: [])
    ability = Ability.new(admins(:external))

    assert_not ability.can?(:read, Producer)
    assert_not ability.can?(:create, Producer)
  end

  test "discarded resources cannot be managed" do
    admin = admins(:super)
    ability = Ability.new(admin)

    # Discarded member cannot be managed
    member = members(:john)
    assert ability.can?(:read, member)
    assert ability.can?(:update, member)

    member.discard
    ability = Ability.new(admin)

    assert_not ability.can?(:read, member)
    assert_not ability.can?(:update, member)
    assert_not ability.can?(:destroy, member)
  end

  test "discarded shop products cannot be managed" do
    org(features: [ :shop ])
    admin = admins(:super)

    product = shop_products(:oil)
    ability = Ability.new(admin)
    assert ability.can?(:read, product)
    assert ability.can?(:update, product)

    product.discard
    ability = Ability.new(admin)

    assert_not ability.can?(:read, product)
    assert_not ability.can?(:update, product)
    assert_not ability.can?(:destroy, product)
  end

  test "demo tenant restricts admin management" do
    with_tenant("demo-fr") do
      admin = admins(:super)
      other_admin = admins(:external)
      ability = Ability.new(admin)

      # Cannot manage other admins in demo mode
      assert_not ability.can?(:create, Admin)
      assert_not ability.can?(:update, other_admin)
      assert_not ability.can?(:destroy, admin)
      assert_not ability.can?(:destroy, other_admin)

      # Can still read and update own account
      assert ability.can?(:read, admin)
      assert ability.can?(:update, admin)
    end
  end

  test "demo page visits are only manageable by ultra admin in demo tenants" do
    assert_not Ability.new(admins(:ultra)).can?(:manage, Demo::PageVisit)

    with_tenant("demo-fr") do
      assert Ability.new(admins(:ultra)).can?(:manage, Demo::PageVisit)
      assert_not Ability.new(admins(:super)).can?(:manage, Demo::PageVisit)
    end
  end
end
