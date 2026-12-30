# frozen_string_literal: true

require "application_system_test_case"

class Members::MembersTest < ApplicationSystemTestCase
  setup { travel_to "2024-01-01" }

  test "registration" do
    org(allow_alternative_depots: true)
    admins(:super).update(notifications: [ "new_registration" ])

    visit "/new"

    fill_in "Name and surname", with: "Ryan and Sophie Doe"
    fill_in "Address", with: "Nowhere street 2"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    fill_in "Email(s)", with: "ryan@doe.com, sophie@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42, 077 143 44 44"

    choose "Large basket"
    check "Bread"
    check "Eggs"
    choose "+ 1.00/basket"
    choose "Bakery"
    check "Home"
    choose "Thursdays"
    choose "Quarterly"

    fill_in "Profession / Skills", with: "Software developer"
    fill_in "How did you hear about us?", with: "Friends"
    fill_in "Note", with: "Keep up the good work!"
    check "I have read and agree to the rules."
    fill_in_cap

    click_on "Submit"

    assert_text "Thank you for your registration!"
    assert_text "Your registration will be confirmed in the coming days."
    assert_text "We are at your disposal for any questions."

    member = Member.last
    assert_equal "pending", member.state
    assert_equal "Ryan and Sophie Doe", member.name
    assert_equal "Nowhere street 2", member.street
    assert_equal "2042", member.zip
    assert_equal "CH", member.country_code
    assert_equal [ "ryan@doe.com", "sophie@doe.com" ], member.emails_array
    assert_equal [ "+41771424242", "+41771434444" ], member.phones_array
    assert_equal "en", member.language
    assert_equal "Software developer", member.profession
    assert_equal "Friends", member.come_from
    assert_equal "Keep up the good work!", member.note
    assert_equal large_id, member.waiting_basket_size_id
    assert_equal 1, member.waiting_basket_price_extra
    assert_equal bakery_id, member.waiting_depot_id
    assert_equal [ home_id ], member.waiting_alternative_depot_ids
    assert_equal [ eggs_id, bread_id ], member.waiting_basket_complement_ids
    assert_equal [ 1, 1 ], member.members_basket_complements.map(&:quantity)
    assert_equal thursdays_id, member.waiting_delivery_cycle_id
    assert_equal 4, member.waiting_billing_year_division
    assert_equal 30, member.annual_fee

    assert_difference -> { ActionMailer::Base.deliveries.size } do
      perform_enqueued_jobs
    end
    mail = AdminMailer.deliveries.last
    assert_equal "New registration", mail.subject
    assert_equal [ admins(:super).email ], mail.to
    assert_includes mail.body.encoded, "Ryan and Sophie Doe"
  end

  test "put back inactive existing member to pending with membership request" do
    admins(:super).update(notifications: [ "new_registration" ])
    member = members(:mary)

    visit "/new"

    fill_in "Name", with: "Mary Doe"
    fill_in "Address", with: "Nowhere Street 47"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    select "Switzerland", from: "Country"

    fill_in "Email(s)", with: "mary@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    choose "Small basket"
    choose "Base price"
    choose "Our farm"
    choose "Mondays"
    choose "Annual"
    fill_in "Note", with: "I'm back!"
    check "I have read and agree to the rules."
    fill_in_cap

    assert_changes -> { member.reload.state }, from: "inactive", to: "pending" do
      click_button "Submit"
    end

    assert_text "Thank you for your registration!"

    assert_equal "Mary Doe", member.name
    assert_equal "Nowhere Street 47", member.street
    assert_equal small_id, member.waiting_basket_size_id
    assert_equal 0, member.waiting_basket_price_extra
    assert_equal farm_id, member.waiting_depot_id
    assert_equal mondays_id, member.waiting_delivery_cycle_id
    assert_equal 1, member.waiting_billing_year_division
    assert_nil member.annual_fee

    assert_difference -> { ActionMailer::Base.deliveries.size } do
      perform_enqueued_jobs
    end
    mail = AdminMailer.deliveries.last
    assert_equal "New re-registration", mail.subject
    assert_equal [ admins(:super).email ], mail.to
    assert_includes mail.body.encoded, "An existing member, Mary Doe, has re-registered!"
  end

  test "logged-in inactive member can re-register from /new" do
    travel_to "2024-01-01"
    create_membership(
      member: members(:mary),
      basket_size: basket_sizes(:small),
      depot: depots(:farm),
      delivery_cycle: delivery_cycles(:mondays),
      billing_year_division: 1,
      started_on: "2023-01-01",
      ended_on: "2023-12-31")
    member = members(:mary)
    login(member)

    visit "/new"

    assert_equal "/new", current_path
    assert_no_selector ".member-sidebar"
    assert_field "Name and surname", with: "Mary"
    assert_field "Address", with: "Nowhere 47"
    assert has_checked_field?("Small basket", visible: :all)
    assert has_checked_field?("Our farm", visible: :all)
    assert_no_selector 'input[name="cap-token"]', visible: :all

    fill_in "Name and surname", with: "Mary Doe"
    fill_in "Phone(s)", with: "077 142 42 42"
    check "I have read and agree to the rules."
    click_on "Submit"

    assert_equal "/memberships", current_path
    assert_text "Your request has been received and will be reviewed shortly."
    assert member.reload.pending?
    assert_equal "Mary Doe", member.name
    assert_equal members(:mary).id, member.id
    assert_selector "nav", text: member.name
  end

  test "active shop-depot member can re-register by email on public form and keeps shop depot" do
    org(features: Current.org.features | [ :shop ])
    admins(:super).update(notifications: [ "new_registration" ])
    member = members(:mary)
    member.update!(
      shop_depot: depots(:farm),
      shop_delivery_cycle: delivery_cycles(:mondays))
    perform_enqueued_jobs
    AdminMailer.deliveries.clear
    MemberMailer.deliveries.clear

    visit "/new"

    fill_in "Name", with: "Mary Shop"
    fill_in "Address", with: "Nowhere Street 47"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    select "Switzerland", from: "Country"
    fill_in "Email(s)", with: "mary@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    choose "Small basket"
    choose "Base price"
    choose "Bakery"
    choose "Thursdays"
    choose "Annual"
    check "I have read and agree to the rules."
    fill_in_cap

    assert_no_difference "Member.count" do
      assert_changes -> { member.reload.state }, from: "active", to: "pending" do
        click_button "Submit"
      end
    end

    assert_text "Thank you for your registration!"
    assert_equal farm_id, member.shop_depot_id
    assert_equal mondays_id, member.shop_delivery_cycle_id
    assert_equal small_id, member.waiting_basket_size_id
    assert_equal bakery_id, member.waiting_depot_id

    assert_difference -> { ActionMailer::Base.deliveries.size }, 1 do
      perform_enqueued_jobs
    end
    mail = ActionMailer::Base.deliveries.last
    assert_equal "New re-registration", mail.subject
    assert_equal [ admins(:super).email ], mail.to
    assert_includes mail.body.encoded, "An existing member, Mary Shop, has re-registered!"
  end

  test "logged-in active shop-depot member can re-register and still access the shop while pending" do
    org(features: Current.org.features | [ :shop ])
    deliveries(:monday_1).update!(shop_open: true)
    member = members(:mary)
    member.update!(
      shop_depot: depots(:farm),
      shop_delivery_cycle: delivery_cycles(:mondays))
    login(member)

    visit "/memberships"
    assert_text "You don't have a membership yet."
    click_on "Subscribe"

    assert_equal "/new", current_path
    fill_in "Phone(s)", with: "077 142 42 42"
    choose "Small basket"
    choose "Base price"
    choose "Bakery"
    choose "Thursdays"
    choose "Annual"
    check "I have read and agree to the rules."
    click_on "Submit"

    assert_equal "/memberships", current_path
    assert_text "Your request has been received and will be reviewed shortly."
    assert_no_text "Subscribe"

    member.reload
    assert member.pending?
    assert_equal farm_id, member.shop_depot_id
    assert_equal mondays_id, member.shop_delivery_cycle_id
    assert_equal small_id, member.waiting_basket_size_id

    # Shop remains reachable while registration is pending
    visit "/shop"
    assert_equal "/shop", current_path
    assert_text "Delivery of Monday 1 April 2024"
    assert_text "Available products"
    assert_selector "[data-test-shop-menu]"
  end

  test "does not allow existing active member" do
    visit "/new"

    fill_in "Name and surname", with: "John Doe"
    fill_in "Address", with: "Nowhere street 2"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    fill_in "Email(s)", with: "john@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    choose "Supporting member"
    check "I have read and agree to the rules."
    fill_in_cap

    assert_no_difference "Member.count" do
      click_button "Submit"
    end

    assert_text "An active account already exists for this email address!"
  end

  test "creates a new member with custom complement quantities" do
    org(member_form_complement_quantities: true)

    visit "/new"

    fill_in "Name and surname", with: "Ryan Doe"
    fill_in "Address", with: "Nowhere street 2"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    fill_in "Email(s)", with: "ryan@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    choose "Large basket"

    fill_in "Bread", with: "3"
    fill_in "Eggs", with: "2"

    choose "Base price"
    choose "Our farm"
    choose "Mondays"
    choose "Annual"
    check "I have read and agree to the rules."
    fill_in_cap

    click_button "Submit"

    assert_text "Thank you for your registration!"

    member = Member.last
    assert_equal "Ryan Doe", member.name
    assert_equal [ 3, 2 ], member.members_basket_complements.map(&:quantity)
  end

  test "creates a new member with basket quantity when only one basket size is visible" do
    org(member_form_basket_quantity: true)
    BasketSize.where.not(id: small_id).update_all(visible: false)

    visit "/new"

    fill_in "Name and surname", with: "Sam Doe"
    fill_in "Address", with: "Farm Road 1"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Greenville"
    fill_in "Email(s)", with: "sam@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    choose "Small basket"
    fill_in "Basket quantity", with: "3"
    choose "Base price"
    choose "Our farm"
    choose "Mondays"
    choose "Annual"
    check "I have read and agree to the rules."
    fill_in_cap

    click_button "Submit"

    assert_text "Thank you for your registration!"

    member = Member.last
    assert_equal small_id, member.waiting_basket_size_id
    assert_equal 3, member.waiting_basket_quantity
  end

  test "keeps custom complement quantities after an invalid registration" do
    org(member_form_complement_quantities: true)

    visit "/new"

    fill_in "Name and surname", with: "John Doe"
    fill_in "Address", with: "Nowhere street 2"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    fill_in "Email(s)", with: "john@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    choose "Large basket"
    fill_in "Bread", with: "3"
    fill_in "Eggs", with: "2"
    choose "Base price"
    choose "Our farm"
    choose "Mondays"
    choose "Annual"
    check "I have read and agree to the rules."
    fill_in_cap

    click_button "Submit"

    assert_text "An active account already exists for this email address!"
    assert_field "Bread", with: "3"
    assert_field "Eggs", with: "2"
  end

  test "creates a new member with custom activity participations" do
    org(activity_participations_form_min: 0)
    basket_complements(:eggs).update!(activity_participations_demanded_annually: 1)

    visit "/new"

    fill_in "Name and surname", with: "Ryan Doe"
    fill_in "Address", with: "Nowhere street 2"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    fill_in "Email(s)", with: "ryan@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    choose "Large basket"
    check "Eggs"
    fill_in "½ Days", with: 1
    choose "Base price"
    choose "Our farm"
    choose "Mondays"
    choose "Annual"
    fill_in "Note", with: "I'm back!"
    check "I have read and agree to the rules."
    fill_in_cap

    click_button "Submit"

    assert_text "Thank you for your registration!"

    member = Member.last
    assert_equal "Ryan Doe", member.name
    assert_equal 1, member.waiting_activity_participations_demanded_annually
  end

  test "shop-only member form mode" do
    travel_to "2024-01-01"
    org(member_form_mode: "shop", terms_of_service_urls: {})

    visit "/new"

    assert_no_text "Membership"
    assert_text "Farm shop"
    assert_text "Please choose a depot for your orders."

    fill_in "Name and surname", with: "Ryan Doe"
    fill_in "Address", with: "Nowhere street 2"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    fill_in "Email(s)", with: "ryan@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    assert_text "Our farm42 Nowhere, 1234 Unknown"
    assert_text "Bakery"
    assert_text "Home"
    choose "Bakery"
    fill_in_cap

    click_button "Submit"

    assert_text "Thank you for your registration!"

    member = Member.last
    assert_equal "pending", member.state
    assert_equal "Ryan Doe", member.name
    assert_nil member.waiting_basket_size
    assert_nil member.waiting_depot
    assert_equal bakery_id, member.shop_depot_id
    assert_nil member.waiting_billing_year_division
  end

  test "support member (annual fee)" do
    org(annual_fee_support_member_only: true)

    visit "/new"

    assert_text "Each supporting member (without subscription) pays an annual fee of CHF 30."

    fill_in "Name and surname", with: "Ryan Doe"
    fill_in "Address", with: "Nowhere street 2"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    fill_in "Email(s)", with: "ryan@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    choose "Supporting member"
    check "I have read and agree to the rules."
    fill_in_cap

    click_button "Submit"

    assert_text "Thank you for your registration!"

    member = Member.last
    assert_equal "pending", member.state
    assert_equal "Ryan Doe", member.name
    assert_nil member.waiting_basket_size
    assert_nil member.waiting_depot
    assert_equal 30, member.annual_fee
    assert_nil member.waiting_billing_year_division
  end

  test "creates a new support member (custom annual fee)" do
    org(annual_fee_member_form: true)

    visit "/new"

    assert_text "Each member also pays an annual fee of CHF 30 in addition to the membership to the basket."

    fill_in "Name and surname", with: "Ryan Doe"
    fill_in "Address", with: "Nowhere street 2"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    fill_in "Email(s)", with: "ryan@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    choose "Supporting member"
    fill_in "Annual fee", with: "50"
    check "I have read and agree to the rules."
    fill_in_cap

    click_button "Submit"

    assert_text "Thank you for your registration!"

    member = Member.last
    assert_equal "pending", member.state
    assert_equal "Ryan Doe", member.name
    assert_equal 50, member.annual_fee
  end

  test "support member (share)" do
    org(features: (Current.org.features - [ :annual_fee ]) | [ :shares ], annual_fee: nil, share_price: 250, shares_number: 2)

    visit "/new"

    assert_text "Each member joins the cooperative and must acquire one or more cooperative shares (CHF 250/cooperative share)."

    fill_in "Name and surname", with: "Ryan Doe"
    fill_in "Address", with: "Nowhere street 2"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    fill_in "Email(s)", with: "ryan@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    assert_no_text "Supporting memberAnnual fee only"
    assert_text "Supporting memberCooperative share only"
    choose "Supporting member"
    fill_in "Cooperative share certificates", with: "3"

    check "I have read and agree to the rules."
    fill_in_cap
    click_button "Submit"

    assert_text "Thank you for your registration!"

    member = Member.last
    assert_equal "pending", member.state
    assert_equal "Ryan Doe", member.name
    assert_nil member.waiting_basket_size
    assert_nil member.waiting_depot
    assert_nil member.annual_fee
    assert_equal 3, member.desired_shares_number
    assert_nil member.waiting_billing_year_division
  end

  test "different billing address" do
    org(terms_of_service_urls: {})

    visit "/new?different_billing_info=true"

    within "[aria-label='Contact']" do
      fill_in "Name and surname", with: "Ryan Doe"
      fill_in "Address", with: "Nowhere street 2"
      fill_in "ZIP", with: "2042"
      fill_in "City", with: "Moon City"
      fill_in "Email(s)", with: "ryan@doe.com"
      fill_in "Phone(s)", with: "077 142 42 42, 077 143 44 44"
    end

    choose "Supporting member"

    within "[aria-label='Billing']" do
      assert find("#member_different_billing_info").checked?
      fill_in "Name (billing)", with: "Ryan Corp."
      fill_in "Address (billing)", with: "Corp street 2"
      fill_in "ZIP", with: "4200"
      fill_in "City", with: "Corp City"
    end
    fill_in_cap

    click_button "Submit"
    assert_text "Thank you for your registration!"

    member = Member.last
    assert_equal "pending", member.state
    assert_equal "Ryan Doe", member.name
    assert_equal "Ryan Corp.", member.billing_name
    assert_equal "Corp street 2", member.billing_street
    assert_equal "4200", member.billing_zip
    assert_equal "Corp City", member.billing_city
    assert member.different_billing_info
  end

  test "annual fee only (no basket sizes, no depots)" do
    BasketSize.update_all(visible: false)
    Depot.update_all(visible: false)
    org(annual_fee_member_form: true)

    visit "/new"

    assert_no_text "Basket size"
    assert_no_text "Supporting member"
    assert_no_text "Depot"
    assert_text "Annual fee"

    fill_in "Name and surname", with: "Ryan Doe"
    fill_in "Address", with: "Nowhere street 2"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    fill_in "Email(s)", with: "ryan@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    fill_in "Annual fee", with: "50"
    check "I have read and agree to the rules."
    fill_in_cap

    click_button "Submit"

    assert_text "Thank you for your registration!"

    member = Member.last
    assert_equal "pending", member.state
    assert_equal "Ryan Doe", member.name
    assert_nil member.waiting_basket_size
    assert_nil member.waiting_depot
    assert_equal 50, member.annual_fee
  end

  test "rejects mismatched depot and delivery cycle in select mode and recovers on resubmit" do
    extra_cycles = 5.times.map do |i|
      create_delivery_cycle(
        names: { en: "Extra Cycle #{i}" },
        wdays: [ 1 ],
        depots: [ depots(:bakery) ])
    end
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays), delivery_cycles(:all) ])
    Current.reset

    visit "/new"

    fill_in "Name and surname", with: "Ryan Doe"
    fill_in "Address", with: "Nowhere street 2"
    fill_in "ZIP", with: "2042"
    fill_in "City", with: "Moon City"
    fill_in "Email(s)", with: "ryan@doe.com"
    fill_in "Phone(s)", with: "077 142 42 42"

    choose "Small basket"
    choose "Base price"
    choose "Our farm"
    find_field("Deliveries").find("option[value='#{extra_cycles.first.id}']").select_option
    choose "Annual"
    check "I have read and agree to the rules."
    fill_in_cap

    assert_no_difference "Member.count" do
      click_button "Submit"
    end

    assert_text "is not available for the selected depot"
    assert_selector "select[name='member[waiting_delivery_cycle_id]'] option[value='#{extra_cycles.first.id}'][disabled]"
    assert_selector "select[name='member[waiting_delivery_cycle_id]'] option[value='#{mondays_id}']:not([disabled])"

    find_field("Deliveries").find("option[value='#{mondays_id}']").select_option
    fill_in_cap

    assert_difference "Member.count", 1 do
      click_button "Submit"
    end

    assert_text "Thank you for your registration!"
    member = Member.last
    assert_equal farm_id, member.waiting_depot_id
    assert_equal mondays_id, member.waiting_delivery_cycle_id
  end

  test "formats EUR prices with trailing euro sign in German member registration" do
    german_org(annual_fee_support_member_only: true)

    visit "/new"

    assert_text "30 €"
    assert_no_text "€ 30"
    assert_text /\d+ € \(\d+\.\d{2} x \d+/
  end
end
