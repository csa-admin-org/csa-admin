# frozen_string_literal: true

require "test_helper"

class MemberRegistrationTest < ActiveSupport::TestCase
  def register(member, params)
    registration = MemberRegistration.new(member, params)
    registration.save
    registration.member
  end

  test "do not persist invalid member" do
    member = build_member(name: "")

    assert_no_difference "Member.count" do
      member = register(member, {})
    end

    assert_not member.persisted?
    assert_not member.valid?
    assert_includes member.errors[:name], "can't be blank"
  end

  test "persist valid new member" do
    admin = admins(:ultra)
    admin.update!(notifications: %w[ new_registration ])

    member = build_member(name: "Dylan Doe")

    assert_difference "Member.count", 1 do
      register(member, {})
    end

    assert member.persisted?
    perform_enqueued_jobs

    assert_equal 1, AdminMailer.deliveries.size
    mail = AdminMailer.deliveries.last
    assert_equal "New registration", mail.subject
    assert_equal [ admin.email ], mail.to
    assert_includes mail.body.encoded, admin.name
    assert_includes mail.body.encoded, "Dylan Doe"
  end

  test "do not persist invalid new member and clear emails taken errors" do
    email = members(:john).emails_array.first
    member = build_member(emails: "#{email}, wrong", phones: nil)
    member.public_create = true

    assert_no_difference "Member.count" do
      member = register(member, { phones: "not a phone" })
    end

    assert_not member.persisted?
    assert_includes member.errors[:phones], "can't be blank"
    assert_includes member.errors[:emails], "is invalid"
  end

  test "do not persist existing and active member" do
    email = members(:john).emails_array.first
    member = build_member(emails: email)

    assert_no_difference "Member.count" do
      member = register(member, {})
    end

    assert_not member.valid?
    assert_includes member.errors[:emails], "has already been taken"
  end

  test "matching inactive member becomes pending after re-registration" do
    admin = admins(:ultra)
    admin.update!(notifications: %w[ new_registration ])

    inactive_member = members(:mary)
    email = inactive_member.emails_array.first
    member = build_member(emails: email)

    assert_no_difference "Member.count" do
      assert_changes -> { inactive_member.reload.state }, from: "inactive", to: "pending" do
        member = register(member, { name: "Mary and John", waiting_basket_size_id: "1" })
      end
    end

    assert member.persisted?
    assert member.valid?
    assert_equal inactive_member.id, member.id
    assert_equal "Mary and John", member.name
    assert_equal 1, member.waiting_basket_size_id

    perform_enqueued_jobs
    assert_equal 1, AdminMailer.deliveries.size
    mail = AdminMailer.deliveries.last
    assert_equal "New re-registration", mail.subject
    assert_equal [ admin.email ], mail.to
    assert_includes mail.body.encoded, admin.name
    assert_includes mail.body.encoded, "An existing member"
    assert_includes mail.body.encoded, "Mary and John"
  end

  test "matching support member becomes pending after re-registration" do
    support_member = members(:martha)
    email = support_member.emails_array.first
    member = build_member(emails: email)

    assert_no_difference "Member.count" do
      assert_changes -> { support_member.reload.state }, from: "support", to: "pending" do
        member = register(member, { name: "Martha and John", waiting_basket_size_id: "1" })
      end
    end

    assert member.persisted?
    assert member.valid?
    assert_equal support_member.id, member.id
    assert_equal "Martha and John", member.name
  end

  test "support only matching inactive member becomes pending after re-registration" do
    inactive_member = members(:mary)
    email = inactive_member.emails_array.first
    member = build_member(emails: email)

    assert_no_difference "Member.count" do
      assert_changes -> { inactive_member.reload.state }, from: "inactive", to: "pending" do
        member = register(member, name: "Mary and John", waiting_basket_size_id: "0")
      end
    end

    assert member.persisted?
    assert member.valid?
    assert_equal inactive_member.id, member.id
    assert_equal "Mary and John", member.name
    assert_equal 0, member.waiting_basket_size_id
    assert_equal 30, member.annual_fee
  end

  test "matching inactive member becomes pending after re-registration when waiting list is disabled" do
    org(features: Current.org.features - [ :waiting_list ])
    inactive_member = members(:mary)
    email = inactive_member.emails_array.first
    member = build_member(emails: email)

    assert_no_difference "Member.count" do
      assert_changes -> { inactive_member.reload.state }, from: "inactive", to: "pending" do
        member = register(member, { name: "Mary and John", waiting_basket_size_id: "1" })
      end
    end

    assert member.persisted?
    assert member.valid?
    assert_equal inactive_member.id, member.id
    assert_equal "Mary and John", member.name
  end

  test "re-registration cancels leftover open renewal without extra emails" do
    admin = admins(:ultra)
    admin.update!(notifications: %w[ new_registration ])
    travel_to "2024-01-01"
    membership = create_membership(
      member: members(:mary),
      started_on: "2023-01-01",
      ended_on: "2023-12-31")
    membership.update_columns(renew: true, renewal_opened_at: Time.current)
    perform_enqueued_jobs
    AdminMailer.deliveries.clear
    MembershipMailer.deliveries.clear

    member = members(:mary)
    member.public_create = true

    assert_no_difference -> { AdminMailer.deliveries.size } do
      assert_no_difference -> { MembershipMailer.deliveries.size } do
        assert_changes -> { member.reload.state }, from: "inactive", to: "pending" do
          member = register(member, {
            name: "Mary Doe",
            phones: "+41 79 142 42 42",
            waiting_basket_size_id: basket_sizes(:small).id,
            waiting_depot_id: depots(:farm).id,
            terms_of_service: "1"
          })
        end
      end
    end

    membership.reload
    assert membership.canceled?
    assert_not membership.renew
    assert_nil membership.renewal_opened_at
    assert_not membership.renewed?

    assert_difference -> { ActionMailer::Base.deliveries.size }, 1 do
      perform_enqueued_jobs
    end
    assert_equal "New re-registration", ActionMailer::Base.deliveries.last.subject
  end

  test "persisted inactive member re-registers without email match" do
    admin = admins(:ultra)
    admin.update!(notifications: %w[ new_registration ])
    member = members(:mary)
    member.public_create = true

    assert_no_difference "Member.count" do
      assert_changes -> { member.reload.state }, from: "inactive", to: "pending" do
        member = register(member, {
          name: "Mary Doe",
          phones: "+41 79 142 42 42",
          waiting_basket_size_id: basket_sizes(:small).id,
          waiting_depot_id: depots(:farm).id,
          terms_of_service: "1"
        })
      end
    end

    assert_equal members(:mary).id, member.id
    assert_equal "Mary Doe", member.name
    assert_equal basket_sizes(:small).id, member.waiting_basket_size_id
    assert_equal depots(:farm).id, member.waiting_depot_id

    perform_enqueued_jobs
    assert_equal 1, AdminMailer.deliveries.size
    assert_equal "New re-registration", AdminMailer.deliveries.last.subject
  end

  test "persisted support member re-registers without email match" do
    member = members(:martha)
    member.public_create = true

    assert_changes -> { member.reload.state }, from: "support", to: "pending" do
      member = register(member, {
        name: "Martha Doe",
        phones: "+41 79 142 42 42",
        waiting_basket_size_id: basket_sizes(:small).id,
        waiting_depot_id: depots(:farm).id,
        terms_of_service: "1"
      })
    end

    assert_equal members(:martha).id, member.id
    assert_equal "Martha Doe", member.name
  end

  test "persisted active member is not re-registered" do
    member = members(:john)
    member.public_create = true

    assert_no_changes -> { member.reload.state } do
      result = register(member, { name: "John Doe" })
      assert_equal member.id, result.id
    end
  end

  test "matching active shop-depot member becomes pending and keeps shop depot on public re-registration" do
    admin = admins(:ultra)
    admin.update!(notifications: %w[ new_registration ])
    org(features: Current.org.features | [ :shop ])
    mail_templates(:member_activated).update!(active: true)
    mail_templates(:member_shop_depot_activated).update!(active: true)

    shop_member = members(:mary)
    shop_member.update!(
      shop_depot: depots(:farm),
      shop_delivery_cycle: delivery_cycles(:mondays))
    perform_enqueued_jobs
    AdminMailer.deliveries.clear
    MemberMailer.deliveries.clear

    email = shop_member.emails_array.first
    member = build_member(emails: email)

    assert_no_difference -> { MailDelivery.where(mailable_type: "Member").count } do
      assert_no_difference "Member.count" do
        assert_changes -> { shop_member.reload.state }, from: "active", to: "pending" do
          member = register(member, {
            name: "Mary Shop",
            waiting_basket_size_id: basket_sizes(:small).id,
            waiting_depot_id: depots(:bakery).id,
            shop_depot_id: nil
          })
        end
      end
    end

    assert member.persisted?
    assert_equal shop_member.id, member.id
    assert_equal "Mary Shop", member.name
    assert_equal basket_sizes(:small).id, member.waiting_basket_size_id
    assert_equal depots(:bakery).id, member.waiting_depot_id
    assert_equal depots(:farm).id, member.shop_depot_id
    assert_equal delivery_cycles(:mondays).id, member.shop_delivery_cycle_id

    perform_enqueued_jobs
    assert_equal 1, ActionMailer::Base.deliveries.size
    mail = ActionMailer::Base.deliveries.last
    assert_equal "New re-registration", mail.subject
    assert_equal [ admin.email ], mail.to
    assert_includes mail.body.encoded, "An existing member"
  end

  test "persisted active shop-depot member re-registers and keeps shop depot" do
    admin = admins(:ultra)
    admin.update!(notifications: %w[ new_registration ])
    org(features: Current.org.features | [ :shop ])
    mail_templates(:member_activated).update!(active: true)
    mail_templates(:member_shop_depot_activated).update!(active: true)

    member = members(:mary)
    member.update!(
      shop_depot: depots(:farm),
      shop_delivery_cycle: delivery_cycles(:mondays))
    perform_enqueued_jobs
    AdminMailer.deliveries.clear
    MemberMailer.deliveries.clear

    member.public_create = true

    assert_no_difference -> { MailDelivery.where(mailable_type: "Member").count } do
      assert_no_difference "Member.count" do
        assert_changes -> { member.reload.state }, from: "active", to: "pending" do
          member = register(member, {
            name: "Mary Shop",
            phones: "+41 79 142 42 42",
            waiting_basket_size_id: basket_sizes(:small).id,
            waiting_depot_id: depots(:bakery).id,
            terms_of_service: "1"
          })
        end
      end
    end

    assert_equal depots(:farm).id, member.shop_depot_id
    assert_equal delivery_cycles(:mondays).id, member.shop_delivery_cycle_id
    assert_equal basket_sizes(:small).id, member.waiting_basket_size_id

    perform_enqueued_jobs
    assert_equal 1, ActionMailer::Base.deliveries.size
    mail = ActionMailer::Base.deliveries.last
    assert_equal "New re-registration", mail.subject
    assert_equal [ admin.email ], mail.to
  end

  test "active shop-depot member is not re-registered in shop form mode" do
    org(member_form_mode: "shop")
    shop_member = members(:mary)
    shop_member.update!(shop_depot: depots(:farm))
    member = build_member(emails: shop_member.emails_array.first, shop_depot_id: depots(:bakery).id)

    assert_no_difference "Member.count" do
      assert_no_changes -> { shop_member.reload.state } do
        member = register(member, { shop_depot_id: depots(:bakery).id })
      end
    end

    assert_includes member.errors[:emails], "has already been taken"
  end

  test "active shop-depot member already on waiting list is not re-registered" do
    member = members(:aria)
    member.update!(shop_depot: depots(:farm))
    assert member.reload.active?

    submitted = build_member(emails: member.emails_array.first)
    assert_no_changes -> { member.reload.state } do
      submitted = register(submitted, { waiting_basket_size_id: basket_sizes(:small).id })
    end

    assert_includes submitted.errors[:emails], "has already been taken"
  end

  test "active member with membership and shop depot column is not re-registered" do
    travel_to "2024-01-01"
    member = members(:john)
    member.update_columns(shop_depot_id: depots(:farm).id)

    submitted = build_member(emails: member.emails_array.first)
    assert_no_changes -> { member.reload.state } do
      submitted = register(submitted, { waiting_basket_size_id: basket_sizes(:small).id })
    end

    assert_includes submitted.errors[:emails], "has already been taken"
  end

  test "persisted public_create update requires a complete membership request" do
    member = members(:mary)
    member.public_create = true

    member = register(member, {
      phones: "+41 79 142 42 42",
      waiting_basket_size_id: basket_sizes(:small).id,
      terms_of_service: "1"
    })

    assert members(:mary).reload.inactive?
    assert_includes member.errors[:waiting_depot_id], "can't be blank"
  end

  test "can reuse discarded member email" do
    member = discardable_member
    email = member.emails_array.first
    member.discard

    new_member = build_member(emails: email, phones: "+41 79 999 99 99", waiting_basket_size_id: 0)
    new_member.public_create = true

    # Email is still in the DB but discarded members should not block reuse
    assert_not_empty Member.including_email(email)
    assert_predicate new_member, :valid?, new_member.errors.full_messages.join(", ")
  end

  test "can use email after member is anonymized" do
    member = discardable_member
    email = member.emails_array.first
    member.discard
    member.anonymize!

    new_member = build_member(emails: email, phones: "+41 79 999 99 99", waiting_basket_size_id: 0)
    new_member.public_create = true

    # Email should now be available after anonymization cleared it
    assert_empty Member.including_email(email)
    assert_predicate new_member, :valid?, new_member.errors.full_messages.join(", ")
  end

  test "rejects re-registration with mismatched depot and delivery cycle" do
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    depots(:bakery).update!(delivery_cycles: [ delivery_cycles(:thursdays) ])

    # Logged-in inactive member re-registration
    member = members(:mary)
    member.public_create = true
    result = register(member, {
      phones: "+41 79 142 42 42",
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:farm).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
      terms_of_service: "1"
    })

    assert members(:mary).reload.inactive?
    assert_includes result.errors[:waiting_delivery_cycle_id], "is not available for the selected depot"

    # Guest email-matching re-registration
    submitted = build_member(
      emails: members(:mary).emails_array.first,
      phones: "+41 79 142 42 42",
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:farm).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
      terms_of_service: "1")
    submitted.public_create = true

    result = register(submitted, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:farm).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id
    })

    assert members(:mary).reload.inactive?
    assert_not_includes result.errors[:emails], "has already been taken"
    assert_includes result.errors[:waiting_delivery_cycle_id], "is not available for the selected depot"
  end

  test "guest cannot take over inactive member by appending another email" do
    admin = admins(:ultra)
    admin.update!(notifications: %w[ new_registration ])
    travel_to "2024-01-01"
    victim = members(:mary)
    membership = create_membership(
      member: victim,
      started_on: "2023-01-01",
      ended_on: "2023-12-31")
    membership.update_columns(renew: true, renewal_opened_at: Time.current)
    perform_enqueued_jobs
    AdminMailer.deliveries.clear

    submitted_emails = "attacker@attacker.test, #{victim.emails_array.first}"
    member = build_member(emails: submitted_emails)
    registration = MemberRegistration.new(member, {
      name: "Attacker",
      emails: submitted_emails,
      waiting_basket_size_id: basket_sizes(:small).id.to_s
    })

    assert_no_difference "Member.count" do
      assert_not registration.save
    end

    assert_not registration.member.persisted?
    assert_predicate registration.member.errors, :any?
    assert registration.member.errors.of_kind?(:emails, :taken)
    assert_equal 1, registration.member.errors.size

    victim.reload
    assert_equal "inactive", victim.state
    assert_equal [ "mary@doe.com" ], victim.emails_array
    assert_equal "Mary", victim.name

    membership.reload
    assert membership.renewal_opened?
    assert_not membership.canceled?

    perform_enqueued_jobs
    assert_empty AdminMailer.deliveries
  end

  test "guest cannot take over support member by appending another email" do
    admin = admins(:ultra)
    admin.update!(notifications: %w[ new_registration ])
    victim = members(:martha)
    submitted_emails = "attacker@attacker.test, #{victim.emails_array.first}"
    member = build_member(emails: submitted_emails)
    registration = MemberRegistration.new(member, {
      name: "Attacker",
      emails: submitted_emails,
      waiting_basket_size_id: basket_sizes(:small).id.to_s
    })

    assert_no_difference "Member.count" do
      assert_not registration.save
    end

    assert_not registration.member.persisted?
    assert registration.member.errors.of_kind?(:emails, :taken)

    victim.reload
    assert_equal "support", victim.state
    assert_equal [ "support@annual.com" ], victim.emails_array
    assert_equal "Martha", victim.name

    perform_enqueued_jobs
    assert_empty AdminMailer.deliveries
  end

  test "guest cannot take over active shop-depot member by appending another email" do
    admin = admins(:ultra)
    admin.update!(notifications: %w[ new_registration ])
    org(features: Current.org.features | [ :shop ])
    victim = members(:mary)
    victim.update!(
      shop_depot: depots(:farm),
      shop_delivery_cycle: delivery_cycles(:mondays))
    perform_enqueued_jobs
    AdminMailer.deliveries.clear

    submitted_emails = "attacker@attacker.test, #{victim.emails_array.first}"
    member = build_member(emails: submitted_emails)
    registration = MemberRegistration.new(member, {
      name: "Attacker",
      emails: submitted_emails,
      waiting_basket_size_id: basket_sizes(:small).id.to_s,
      waiting_depot_id: depots(:bakery).id.to_s
    })

    assert_no_difference "Member.count" do
      assert_not registration.save
    end

    assert_not registration.member.persisted?
    assert registration.member.errors.of_kind?(:emails, :taken)

    victim.reload
    assert_equal "active", victim.state
    assert_equal [ "mary@doe.com" ], victim.emails_array
    assert_equal "Mary", victim.name
    assert_equal depots(:farm).id, victim.shop_depot_id

    perform_enqueued_jobs
    assert_empty AdminMailer.deliveries
  end

  test "guest submitting a subset of a household member's emails re-registers without dropping other addresses" do
    admin = admins(:ultra)
    admin.update!(notifications: %w[ new_registration ])
    household = members(:mary)
    household.update!(emails: "mary@doe.com, partner@doe.com")

    member = build_member(emails: "mary@doe.com")

    assert_no_difference "Member.count" do
      assert_changes -> { household.reload.state }, from: "inactive", to: "pending" do
        member = register(member, {
          name: "Mary and Partner",
          emails: "mary@doe.com",
          waiting_basket_size_id: basket_sizes(:small).id.to_s
        })
      end
    end

    assert member.persisted?
    assert_equal household.id, member.id
    assert_equal [ "mary@doe.com", "partner@doe.com" ], household.reload.emails_array
    assert_equal "Mary and Partner", household.name

    perform_enqueued_jobs
    assert_equal 1, AdminMailer.deliveries.size
    assert_equal "New re-registration", AdminMailer.deliveries.last.subject
  end

  test "persisted member can update emails during authenticated re-registration" do
    member = members(:mary)
    member.public_create = true

    assert_changes -> { member.reload.state }, from: "inactive", to: "pending" do
      member = register(member, {
        name: "Mary Doe",
        emails: "mary@doe.com, new-partner@doe.com",
        phones: "+41 79 142 42 42",
        waiting_basket_size_id: basket_sizes(:small).id,
        waiting_depot_id: depots(:farm).id,
        terms_of_service: "1"
      })
    end

    assert_equal [ "mary@doe.com", "new-partner@doe.com" ], member.reload.emails_array
  end

  test "guest submitting exact same emails with case, whitespace, and order differences re-registers" do
    household = members(:mary)
    household.update!(emails: "mary@doe.com, partner@doe.com")

    submitted_emails = "  PARTNER@Doe.com ,  Mary@DOE.com  "
    member = build_member(emails: submitted_emails)

    assert_no_difference "Member.count" do
      assert_changes -> { household.reload.state }, from: "inactive", to: "pending" do
        member = register(member, {
          name: "Mary and Partner",
          emails: submitted_emails,
          waiting_basket_size_id: basket_sizes(:small).id.to_s
        })
      end
    end

    assert member.persisted?
    assert_equal household.id, member.id
    assert_equal [ "mary@doe.com", "partner@doe.com" ], member.emails_array
    assert_equal "Mary and Partner", member.name
  end
end
