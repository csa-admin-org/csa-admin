# frozen_string_literal: true

require "test_helper"

class MailTemplate::DeliveryTest < ActiveSupport::TestCase
  test "deliveries_with_missing_emails returns deliveries with new member emails" do
    template = mail_templates(:invoice_created)
    member = members(:john)
    invoice = invoices(:annual_fee)

    MailDelivery.deliver!(
      member: member, mailable: invoice, action: "created")

    assert_empty template.deliveries_with_missing_emails

    member.update!(emails: "john@doe.com, john@new.com")

    deliveries = template.deliveries_with_missing_emails
    assert_equal 1, deliveries.size
    assert_equal member, deliveries.first.member
    assert_equal %w[john@new.com], deliveries.first.missing_emails
  end

  test "deliveries_with_missing_emails ignores deliveries outside allowed period" do
    template = mail_templates(:invoice_created)
    member = members(:john)
    invoice = invoices(:annual_fee)

    travel_to 2.weeks.ago do
      MailDelivery.deliver!(
        member: member, mailable: invoice, action: "created")
    end

    member.update!(emails: "john@doe.com, john@new.com")

    assert_empty template.deliveries_with_missing_emails
  end

  test "deliveries_with_missing_emails ignores draft deliveries" do
    template = mail_templates(:invoice_created)
    member = members(:john)

    MailDelivery.deliver!(
      member: member,
      mailable: nil,
      mailable_type: "Invoice",
      action: "created",
      draft: true)

    member.update!(emails: "john@doe.com, john@new.com")

    assert_empty template.deliveries_with_missing_emails
  end

  test "deliveries_with_missing_emails returns deliveries across multiple members" do
    template = mail_templates(:invoice_created)
    john = members(:john)
    jane = members(:jane)
    invoice = invoices(:annual_fee)

    MailDelivery.deliver!(
      member: john, mailable: invoice, action: "created")
    MailDelivery.deliver!(
      member: jane, mailable: invoice, action: "created")

    john.update!(emails: "john@doe.com, john@new.com")
    jane.update!(emails: "jane@doe.com, jane@new.com")

    deliveries = template.deliveries_with_missing_emails
    assert_equal 2, deliveries.size
    missing = deliveries.flat_map(&:missing_emails).sort
    assert_equal %w[jane@new.com john@new.com], missing
  end

  test "deliveries_with_missing_emails skips deliveries without missing emails" do
    template = mail_templates(:invoice_created)
    john = members(:john)
    jane = members(:jane)
    invoice = invoices(:annual_fee)

    # Two deliveries, only one member changes email
    MailDelivery.deliver!(
      member: john, mailable: invoice, action: "created")
    MailDelivery.deliver!(
      member: jane, mailable: invoice, action: "created")

    john.update!(emails: "john@doe.com, john@new.com")

    deliveries = template.deliveries_with_missing_emails
    assert_equal 1, deliveries.size
    assert_equal john, deliveries.first.member
  end

  test "show_missing_delivery_emails? is true when deliveries have missing emails" do
    template = mail_templates(:invoice_created)
    member = members(:john)
    invoice = invoices(:annual_fee)

    MailDelivery.deliver!(
      member: member, mailable: invoice, action: "created")

    assert_not template.show_missing_delivery_emails?

    member.update!(emails: "john@doe.com, john@new.com")

    assert template.show_missing_delivery_emails?
  end

  test "MailTemplate.deliver creates delivery when template is active" do
    template = mail_templates(:member_activated)
    template.update!(active: true)
    member = members(:john)

    assert_difference -> { MailDelivery.count }, 1 do
      delivery = MailTemplate.deliver(:member_activated, member: member)
      assert_equal "Member", delivery.mailable_type
      assert_equal [ member.id ], delivery.mailable_ids
      assert_equal "activated", delivery.action
      assert_equal "processing", delivery.state
      assert_equal [ "john@doe.com" ], delivery.emails.pluck(:email)
    end
  end

  test "MailTemplate.deliver returns nil when template is inactive or missing" do
    inactive = mail_templates(:member_activated)
    inactive.update!(active: false)

    assert_no_difference -> { MailDelivery.count } do
      assert_nil MailTemplate.deliver(:member_activated, member: members(:john))
      assert_nil MailTemplate.deliver(:non_existent_template, member: members(:john))
    end
  end

  test "deliver! returns nil when member cannot be resolved" do
    template = mail_templates(:invoice_created)

    assert_no_difference -> { MailDelivery.count } do
      assert_nil template.deliver!(invoice: nil)
      assert_nil mail_templates(:bidding_round_opened).deliver!(bidding_round: bidding_rounds(:open_2024))
    end
  end

  test "deliver! creates not_delivered trace when member has no recipients" do
    member = members(:john)
    member.update!(emails: "")
    invoice = invoices(:annual_fee)
    invoice.update!(member: member)

    assert_difference -> { MailDelivery.count }, 1 do
      assert_no_difference -> { MailDelivery::Email.count } do
        delivery = mail_templates(:invoice_created).deliver!(invoice: invoice)
        assert_equal "not_delivered", delivery.state
        assert_equal member, delivery.member
      end
    end
  end

  test "deliver! routes invoice titles to billing_emails and other titles to active_emails" do
    member = members(:john)
    member.update!(emails: "john@doe.com", billing_email: "billing@doe.com")
    invoice = invoices(:other_closed)

    invoice_delivery = mail_templates(:invoice_created).deliver!(invoice: invoice)
    assert_equal [ "billing@doe.com" ], invoice_delivery.emails.pluck(:email)

    member_template = mail_templates(:member_activated)
    member_delivery = member_template.deliver!(member: member)
    assert_equal [ "john@doe.com" ], member_delivery.emails.pluck(:email)
  end

  test "recipients_for returns nil when member has no matching emails" do
    member = members(:john)
    member.update!(emails: "", billing_email: "billing@doe.com")

    assert_equal [ "billing@doe.com" ], mail_templates(:invoice_created).recipients_for(member)
    assert_nil mail_templates(:member_activated).recipients_for(member)

    member.update!(emails: "john@doe.com", billing_email: "suppressed@doe.com")
    suppress_email("suppressed@doe.com")
    assert_nil mail_templates(:invoice_created).recipients_for(member)
  end

  test "mailable and member resolve across all mailable types" do
    card_type = PriceReductionCard.create!(
      names: { en: "Card" },
      require_name: true,
      require_number: true,
      require_expires_on: true)
    card = members(:jane).member_cards.create!(
      price_reduction_card: card_type,
      name: "Jane Doe",
      number: "123456",
      expires_on: Date.new(2024, 12, 31))
    card_template = mail_templates(:price_reduction_card_expiring)
    assert_equal card, card_template.mailable(member_card: card, member: members(:jane))
    assert_equal members(:jane), card_template.member(member_card: card)
    assert_equal members(:bob), card_template.member(member_card: card, member: members(:bob))

    p1 = activity_participations(:john_harvest)
    p2 = ActivityParticipation.create!(
      member: members(:john),
      activity: activities(:harvest_afternoon),
      participants_count: 2)
    group = ActivityParticipationGroup.group([ p1, p2 ]).first
    activity_template = mail_templates(:activity_participation_validated)
    assert_equal [ p1, p2 ].sort_by(&:id),
      activity_template.mailable(activity_participation_ids: group.ids).sort_by(&:id)
    assert_equal members(:john), activity_template.member(activity_participation_ids: group.ids)

    invoice = invoices(:bob_membership)
    invoice_template = mail_templates(:invoice_created)
    assert_equal invoice, invoice_template.mailable(invoice: invoice)
    assert_equal members(:bob), invoice_template.member(invoice: invoice)

    membership = memberships(:bob)
    membership_template = mail_templates(:membership_renewal)
    assert_equal membership, membership_template.mailable(membership: membership)
    assert_equal members(:bob), membership_template.member(membership: membership)

    basket = baskets(:bob_1)
    basket_template = mail_templates(:basket_first)
    assert_equal basket, basket_template.mailable(basket: basket)
    assert_equal members(:bob), basket_template.member(basket: basket)

    absence = absences(:jane_thursday_5)
    absence_template = mail_templates(:absence_created)
    assert_equal absence, absence_template.mailable(absence: absence)
    assert_equal members(:jane), absence_template.member(absence: absence)

    member_template = mail_templates(:member_activated)
    assert_equal members(:john), member_template.mailable(member: members(:john))
    assert_equal members(:john), member_template.member(member: members(:john))
    assert_equal members(:john), member_template.member(member_ids: [ members(:john).id ])

    bidding_round = bidding_rounds(:open_2024)
    bidding_template = mail_templates(:bidding_round_opened)
    assert_equal bidding_round, bidding_template.mailable(bidding_round: bidding_round, member: members(:john))
    assert_equal members(:john), bidding_template.member(bidding_round: bidding_round, member: members(:john))
  end

  test "mail_deliveries scopes by mailable_type and action including MemberCard and membership reminders" do
    card_type = PriceReductionCard.create!(
      names: { en: "Card" },
      require_name: true,
      require_number: true,
      require_expires_on: true)
    card = members(:jane).member_cards.create!(
      price_reduction_card: card_type,
      name: "Jane Doe",
      number: "123456",
      expires_on: Date.new(2024, 12, 31))

    card_delivery = mail_templates(:price_reduction_card_expiring).deliver!(member_card: card, member: members(:jane))
    invoice_delivery = mail_templates(:invoice_created).deliver!(invoice: invoices(:other_closed))
    absence_reminder_delivery = mail_templates(:absence_included_reminder).deliver!(membership: memberships(:john))

    assert_equal [ card_delivery ], mail_templates(:price_reduction_card_expiring).mail_deliveries.to_a
    assert_equal [ invoice_delivery ], mail_templates(:invoice_created).mail_deliveries.to_a
    assert_equal [ absence_reminder_delivery ], mail_templates(:absence_included_reminder).mail_deliveries.to_a
  end

  test "build_mail_for constructs mailer message with mailable params" do
    template = mail_templates(:invoice_created)
    invoice = invoices(:other_closed)
    mail = template.build_mail_for(invoice.member, email: "custom@doe.com", invoice: invoice)

    assert_equal [ "custom@doe.com" ], mail.to
    assert_equal "invoice-created", mail.tag
  end
end
