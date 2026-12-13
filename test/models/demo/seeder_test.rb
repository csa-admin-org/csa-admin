# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class Demo::SeederTest < ActiveSupport::TestCase
  test "raises error when not in demo tenant" do
    error = assert_raises(RuntimeError) do
      Demo::Seeder.new
    end

    assert_equal "Demo::Seeder can only run in a demo tenant", error.message
  end

  test "cohort split covers all current-year active members" do
    assert_equal Demo::Seeder::ACTIVE_MEMBERS_COUNT,
      Demo::Seeder::FOUNDING_MEMBERS_COUNT +
        Demo::Seeder::YEAR_MINUS_ONE_JOINERS_COUNT +
        Demo::Seeder::CURRENT_YEAR_JOINERS_COUNT
  end

  test "seed_fiscal_years spans three years ending at the current FY" do
    travel_to Date.new(2024, 8, 15)
    Current.reset
    with_demo_tenant do
      years = Demo::Seeder.new.send(:seed_fiscal_years)

      assert_equal [ 2022, 2023, 2024 ], years.map(&:year)
    end
  end

  test "seed_next_fiscal_year? activates only in the last 4 months of a January FY" do
    with_demo_tenant do
      {
        Date.new(2024, 8, 31) => false,
        Date.new(2024, 9, 1) => true,
        Date.new(2024, 12, 31) => true,
        Date.new(2025, 1, 1) => false
      }.each do |date, expected|
        travel_to date
        Current.reset
        assert_equal expected, Demo::Seeder.new.send(:seed_next_fiscal_year?),
          "expected seed_next_fiscal_year? to be #{expected} on #{date}"
      end
    end
  end

  test "seed_next_fiscal_year? follows the org fiscal_year_start_month rather than calendar Sep-Dec" do
    org(fiscal_year_start_month: 4)
    with_demo_tenant do
      {
        Date.new(2024, 10, 15) => false,
        Date.new(2024, 11, 30) => false,
        Date.new(2024, 12, 1) => true,
        Date.new(2025, 2, 15) => true,
        Date.new(2025, 3, 31) => true,
        Date.new(2025, 4, 1) => false
      }.each do |date, expected|
        travel_to date
        Current.reset
        assert_equal expected, Demo::Seeder.new.send(:seed_next_fiscal_year?),
          "expected seed_next_fiscal_year? to be #{expected} on #{date} (FY start month 4)"
      end
    end
  end

  test "create_deliveries! builds Tuesday deliveries for three fiscal years outside the year-end window" do
    travel_to Date.new(2024, 8, 15)
    Current.reset
    with_demo_tenant do
      clear_seed_records_for_membership_test!
      seeder = Demo::Seeder.new
      seeder.send(:create_delivery_cycles!)
      seeder.send(:create_basket_complements!)
      seeder.send(:create_deliveries!)

      seeder.send(:seed_fiscal_years).each do |fy|
        deliveries = Delivery.during_year(fy).to_a
        tuesdays = deliveries.select { |delivery| delivery.date.tuesday? }

        assert deliveries.all? { |delivery| delivery.date.month.between?(4, 12) }
        assert tuesdays.any? { |delivery| delivery.date.month == 12 },
          "expected a December delivery in #{fy.year}"
        assert tuesdays.size >= 20, "expected Tuesday deliveries in #{fy.year}, got #{tuesdays.size}"
        assert_includes seeder.instance_variable_get(:@weekly_cycle).deliveries(fy.year),
          tuesdays.find { |delivery| delivery.date.month == 12 }
      end

      assert_empty Delivery.during_year(2025).select { |delivery| delivery.date.tuesday? }
    end
  end

  test "create_deliveries! also seeds next FY deliveries with matching cycles inside the year-end window" do
    travel_to Date.new(2024, 10, 15)
    Current.reset
    with_demo_tenant do
      clear_seed_records_for_membership_test!
      seeder = Demo::Seeder.new
      seeder.send(:create_delivery_cycles!)
      seeder.send(:create_basket_complements!)
      seeder.send(:create_deliveries!)

      weekly = seeder.instance_variable_get(:@weekly_cycle)
      biweekly = seeder.instance_variable_get(:@biweekly_cycle)
      next_fy = Current.org.fiscal_year_for(2025)
      next_tuesdays = Delivery.during_year(next_fy).select { |delivery| delivery.date.tuesday? }

      assert next_tuesdays.size >= 20, "expected Tuesday deliveries in 2025, got #{next_tuesdays.size}"
      assert next_tuesdays.all? { |delivery| next_fy.fy_month(delivery.date).between?(4, 12) }
      assert_equal next_tuesdays.size, weekly.deliveries_count_for(2025)
      assert_operator biweekly.deliveries_count_for(2025), :>, 0
      assert_operator biweekly.deliveries_count_for(2025), :<, weekly.deliveries_count_for(2025)
      assert next_tuesdays.first.basket_complement_ids.any?
    end
  end

  test "create_deliveries! uses fiscal-year months for non-January fiscal years inside the year-end window" do
    travel_to Date.new(2025, 1, 15)
    org(fiscal_year_start_month: 4)
    Current.reset
    with_demo_tenant do
      clear_seed_records_for_membership_test!
      seeder = Demo::Seeder.new
      seeder.send(:create_delivery_cycles!)
      seeder.send(:create_basket_complements!)
      seeder.send(:create_deliveries!)

      weekly = seeder.instance_variable_get(:@weekly_cycle)
      next_fy = Current.org.fiscal_year_for(2025) # Apr 2025 - Mar 2026
      next_tuesdays = Delivery.during_year(next_fy).select { |delivery| delivery.date.tuesday? }

      assert next_tuesdays.size >= 20, "expected Tuesday deliveries in FY 2025-26, got #{next_tuesdays.size}"
      assert next_tuesdays.all? { |delivery| next_fy.fy_month(delivery.date).between?(4, 12) }
      assert next_tuesdays.any? { |delivery| delivery.date.month == 2 && delivery.date.year == 2026 },
        "expected a February 2026 delivery in FY 2025-26"
      assert_equal next_tuesdays.size, weekly.deliveries_count_for(2025)
    end
  end

  test "seed_members! leaves next FY empty outside the year-end window" do
    travel_to Date.new(2024, 8, 15)
    Current.reset
    with_demo_tenant do
      with_compact_seed_counts do
        clear_seed_records_for_membership_test!
        seeder = compact_seeder
        seeder.send(:seed_reference_data!)
        seeder.send(:seed_members!)

        assert_empty Delivery.during_year(2025)
        assert_empty Membership.during_year(2025)
        assert Membership.during_year(2024).all? { |membership| membership.renewal_state == :renewal_pending }
      end
    end
  end

  test "seed_members! seeds next FY renewals, declined/open states, and new next-FY members inside the year-end window" do
    travel_to Date.new(2024, 10, 15)
    Current.reset
    with_demo_tenant do
      with_compact_seed_counts do
        clear_seed_records_for_membership_test!
        seeder = compact_seeder
        seeder.send(:seed_reference_data!)
        seeder.send(:seed_members!)

        current_memberships = Membership.during_year(2024).order(:id).to_a
        next_memberships = Membership.during_year(2025).order(:id).to_a
        expected_renewed = current_memberships.size -
          Demo::Seeder::NEXT_FY_RENEWAL_CANCELED_COUNT -
          Demo::Seeder::NEXT_FY_RENEWAL_OPENED_COUNT -
          Demo::Seeder::NEXT_FY_RENEWAL_PENDING_COUNT

        renewal = MembershipsRenewal.new(2024)
        assert renewal.future_deliveries?
        assert renewal.actionable?
        assert_equal expected_renewed, renewal.renewed_count
        assert_equal Demo::Seeder::NEXT_FY_RENEWAL_CANCELED_COUNT, renewal.canceled_count
        assert_equal Demo::Seeder::NEXT_FY_RENEWAL_OPENED_COUNT, renewal.opened_count
        assert_equal Demo::Seeder::NEXT_FY_RENEWAL_PENDING_COUNT, renewal.openable_count

        # Renewed memberships went through real renewal domain logic
        renewed_memberships = current_memberships.select(&:renewed?)
        assert_equal expected_renewed, renewed_memberships.size
        renewed_memberships.each do |membership|
          assert_equal :renewed, membership.renewal_state
          next_membership = membership.renewed_membership
          assert next_membership, "expected renewed FY 2025 membership for member #{membership.member_id}"
          assert_equal 2025, next_membership.fy_year
          assert_equal next_membership.basket_size.price, next_membership.basket_size_price
          assert next_membership.baskets.any?
        end

        # Declined renewals are canceled at year end with no next-FY membership
        canceled_memberships = current_memberships.select(&:canceled?)
        assert_equal Demo::Seeder::NEXT_FY_RENEWAL_CANCELED_COUNT, canceled_memberships.size
        canceled_memberships.each do |membership|
          assert_equal :renewal_canceled, membership.renewal_state
          assert_equal Current.fiscal_year.end_of_year, membership.ended_on
          assert_nil membership.member.memberships.during_year(2025).first
        end

        # Open renewals have renewal_opened_at and renewal emails queued
        opened_memberships = current_memberships.select(&:renewal_opened?)
        assert_equal Demo::Seeder::NEXT_FY_RENEWAL_OPENED_COUNT, opened_memberships.size
        opened_memberships.each do |membership|
          assert_equal :renewal_opened, membership.renewal_state
          assert membership.member_can_decide_renewal?
          assert MailDelivery.where(mailable_type: "Membership", action: "renewal", member: membership.member).exists?
          assert_nil membership.member.memberships.during_year(2025).first
        end

        # Pending renewals stay openable
        pending_memberships = current_memberships.select(&:renewal_pending?)
        assert_equal Demo::Seeder::NEXT_FY_RENEWAL_PENDING_COUNT, pending_memberships.size

        # New members starting only in next FY
        next_year_only_members = Member.joins(:memberships)
          .merge(Membership.during_year(2025))
          .where.not(id: Membership.during_year(2024).select(:member_id))
          .distinct
          .to_a
        assert_equal Demo::Seeder::NEXT_FY_NEW_MEMBERS_COUNT, next_year_only_members.size
        next_year_only_members.each do |member|
          assert member.active?
          assert_equal 1, member.memberships.count
          assert_nil member.current_membership
          assert_equal 2025, member.first_membership.fy_year
          assert_equal member.first_membership.basket_size.price, member.first_membership.basket_size_price
          assert member.first_membership.baskets.any?
        end

        assert_equal expected_renewed + Demo::Seeder::NEXT_FY_NEW_MEMBERS_COUNT, next_memberships.size
      end
    end
  end

  test "seed_members! seeds next FY for a non-January FY in its last 4 months and skips in calendar October" do
    org(fiscal_year_start_month: 4)
    with_demo_tenant do
      with_compact_seed_counts do
        travel_to Date.new(2024, 10, 15) # FY 2024-25 month 7 (outside window)
        Current.reset
        clear_seed_records_for_membership_test!
        seeder = compact_seeder
        seeder.send(:seed_reference_data!)
        seeder.send(:seed_members!)
        assert_empty Delivery.during_year(2025)
        assert_empty Membership.during_year(2025)

        travel_to Date.new(2025, 1, 15) # FY 2024-25 month 10 (inside window)
        Current.reset
        clear_seed_records_for_membership_test!
        seeder = compact_seeder
        seeder.send(:seed_reference_data!)
        seeder.send(:seed_members!)

        renewal = MembershipsRenewal.new(2024)
        assert renewal.future_deliveries?
        assert_operator renewal.renewed_count, :>, 0
        assert_equal Demo::Seeder::NEXT_FY_RENEWAL_CANCELED_COUNT, renewal.canceled_count
        assert_equal Demo::Seeder::NEXT_FY_RENEWAL_OPENED_COUNT, renewal.opened_count
        assert_equal Demo::Seeder::NEXT_FY_RENEWAL_PENDING_COUNT, renewal.openable_count
        assert_equal renewal.renewed_count + Demo::Seeder::NEXT_FY_NEW_MEMBERS_COUNT,
          Membership.during_year(2025).count
      end
    end
  end

  test "late year-end seeding keeps upcoming deliveries, basket contents, renewal mails, and bidding rounds consistent" do
    travel_to Date.new(2024, 12, 31)
    Current.reset
    with_demo_tenant do
      with_compact_seed_counts do
        clear_seed_records_for_membership_test!
        german_org(
          sepa_creditor_identifier: "DE98ZZZ09999999999",
          features: Current.org.features | [ :sepa, :bidding_round ],
          bidding_round_basket_size_price_min_percentage: 50,
          bidding_round_basket_size_price_max_percentage: 50)

        seeder = compact_seeder
        seeder.send(:seed_reference_data!)
        seeder.send(:seed_members!)
        seeder.send(:seed_mail_deliveries!)
        seeder.send(:seed_basket_contents!)
        seeder.send(:seed_bidding_rounds!)

        upcoming = Delivery.where("date > ?", Date.current).order(:date).to_a
        assert upcoming.any?, "expected upcoming 2025 deliveries at year end"
        assert upcoming.all? { |delivery| delivery.fy_year == 2025 }
        assert upcoming.first(Demo::Seeder::UPCOMING_BASKET_CONTENTS_COUNT).all? { |delivery|
          delivery.basket_contents.exists?
        }

        renewal_deliveries = MailDelivery.where(mailable_type: "Membership", action: "renewal")
        assert_equal Demo::Seeder::NEXT_FY_RENEWAL_OPENED_COUNT, renewal_deliveries.count
        assert_equal 1, BiddingRound.completed.where(fy_year: 2024).count
      end
    end
  end

  test "Demo::ResetJob runs Demo::Seeder#seed! for every demo tenant" do
    seeded = []
    fake_seeder = Minitest::Mock.new
    2.times { fake_seeder.expect(:seed!, nil) }

    Tenant.stub(:demo_tenants, %w[demo-en demo-fr]) do
      Tenant.stub(:switch_each, ->(tenants, &block) { tenants.each { |t| seeded << t; block.call } }) do
        Demo::Seeder.stub(:new, fake_seeder) do
          Demo::ResetJob.perform_now
        end
      end
    end

    assert_equal %w[demo-en demo-fr], seeded
    assert_mock fake_seeder
  end

  test "create_membership! and mark_renewed! link a member across closed years" do
    travel_to Date.new(2024, 8, 15)
    with_demo_tenant do
      seeder = prepare_membership_seeder
      member = seeder.send(:create_member!, state: "active", trial_baskets_count: 0)
      fy_2023 = Current.org.fiscal_year_for(2023)
      fy_2024 = Current.org.fiscal_year_for(2024)

      past = seeder.send(:create_membership!, member, fiscal_year: fy_2023)
      current = seeder.send(:create_membership!, member, fiscal_year: fy_2024, previous: past)
      seeder.send(:mark_renewed!, past, current)

      assert past.reload.renewed_at?
      assert past.renew?
      assert_equal fy_2023.year, past.fy_year
      assert_equal fy_2024.year, current.fy_year
      assert current.basket_size_price > past.basket_size_price
    end
  end

  test "seed_basket_contents! keeps one piece quantity when ratios round down to zero" do
    with_demo_tenant do
      [ 22, 33, 44 ].each_with_index do |price, index|
        BasketSize.create!(
          names: { "en" => "Demo #{index}" },
          public_names: { "en" => "Demo basket #{index}" },
          price: price,
          activity_participations_demanded_annually: 1
        )
      end

      product = BasketContent::Product.create!(
        names: { "en" => "Salad" },
        unit: "pc",
        default_price: 2.5
      )

      seeder = Demo::Seeder.new
      seeder.instance_variable_set(:@products, [ product ])
      seeder.instance_variable_set(:@current_year_deliveries, [ deliveries(:monday_1) ])
      seeder.instance_variable_set(:@all_depots, Depot.all)

      assert_difference -> { BasketContent.count }, 1 do
        seeder.stub(:rand, 1) do
          seeder.send(:seed_basket_contents!)
        end
      end

      content = BasketContent.order(:id).last
      largest_basket_size = BasketSize.order(:price).last

      assert_equal "pc", content.unit
      assert_equal({ largest_basket_size.id => 1 }, content.basket_size_ids_quantities)
    end
  end

  test "seed_basket_contents! always fills the last past delivery and the next two" do
    travel_to Date.new(2024, 4, 10)
    with_demo_tenant do
      last_past = deliveries(:monday_2)
      upcoming = deliveries(:monday_future_1)
      following = deliveries(:monday_future_2)
      later = deliveries(:monday_future_3)
      product = BasketContent::Product.create!(
        names: { "en" => "Salad" },
        unit: "pc",
        default_price: 2.5
      )

      seeder = Demo::Seeder.new
      seeder.instance_variable_set(:@products, [ product ])
      seeder.instance_variable_set(:@current_year_deliveries, [
        deliveries(:monday_1), last_past, upcoming, following, later
      ])
      seeder.instance_variable_set(:@all_depots, Depot.all)

      seeder.stub(:rand, 1) do
        seeder.send(:seed_basket_contents!)
      end

      assert BasketContent.where(delivery: last_past, product: product).exists?
      assert BasketContent.where(delivery: upcoming, product: product).exists?
      assert BasketContent.where(delivery: following, product: product).exists?
      assert_not BasketContent.where(delivery: later, product: product).exists?
    end
  end

  test "seed_basket_contents! fills the next deliveries when they have no baskets" do
    travel_to Date.new(2024, 12, 31)
    Current.reset
    with_demo_tenant do
      product = BasketContent::Product.create!(
        names: { "en" => "Salad" },
        unit: "pc",
        default_price: 2.5
      )
      last_past = Delivery.new(date: Date.new(2024, 12, 17), shop_open: false)
      last_past.save!(validate: false)
      first, second, later = [ Date.new(2025, 1, 7), Date.new(2025, 1, 14), Date.new(2025, 1, 21) ].map { |date|
        Delivery.create!(date: date, shop_open: false)
      }

      seeder = Demo::Seeder.new
      seeder.instance_variable_set(:@products, [ product ])
      seeder.instance_variable_set(:@current_year_deliveries, [ last_past, first, second, later ])
      seeder.instance_variable_set(:@all_depots, Depot.all)

      seeder.stub(:rand, 1) do
        seeder.send(:seed_basket_contents!)
      end

      assert_equal 0, first.baskets.count
      assert BasketContent.where(delivery: last_past, product: product).exists?
      assert BasketContent.where(delivery: first, product: product).exists?
      assert BasketContent.where(delivery: second, product: product).exists?
      assert_not BasketContent.where(delivery: later, product: product).exists?
    end
  end

  test "ensure_invoice_pdfs_uploaded! re-attaches when the blob row exists but the file does not" do
    stub_invoice_pdf
    with_demo_tenant do
      invoice = create_other_invoice(amount: 10)
      blob = invoice.pdf_file.blob
      blob.service.delete(blob.key)

      assert invoice.pdf_file.attached?
      assert_not blob.service.exist?(blob.key)
      assert invoice.pdf_current?

      Demo::Seeder.new.send(:ensure_invoice_pdfs_uploaded!)
      invoice.reload

      assert invoice.pdf_file.attached?
      assert invoice.pdf_file.blob.service.exist?(invoice.pdf_file.blob.key)
      assert_not_equal blob.id, invoice.pdf_file.blob_id
      assert_not invoice.pdf_stale?
      assert invoice.pdf_current?
      assert invoice.can_send_email?
      assert invoice.pdf_file.download.present?
    end
  end

  test "ensure_invoice_pdfs_uploaded! leaves present invoice PDFs in place" do
    stub_invoice_pdf
    with_demo_tenant do
      invoice = create_other_invoice(amount: 10)
      blob_id = invoice.pdf_file.blob_id

      Demo::Seeder.new.send(:ensure_invoice_pdfs_uploaded!)
      invoice.reload

      assert_equal blob_id, invoice.pdf_file.blob_id
      assert invoice.pdf_file.blob.service.exist?(invoice.pdf_file.blob.key)
      assert invoice.pdf_current?
      assert invoice.can_send_email?
    end
  end

  test "ensure_sepa_mandate_pdfs_uploaded! re-attaches when the blob row exists but the file does not" do
    enable_sepa_mandate_pdf
    with_demo_tenant do
      german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
      mandate = create_sepa_mandate
      blob = mandate.pdf.blob
      blob.service.delete(blob.key)

      assert mandate.pdf.attached?
      assert_not blob.service.exist?(blob.key)

      Demo::Seeder.new.send(:ensure_sepa_mandate_pdfs_uploaded!)
      mandate.reload

      assert mandate.pdf.attached?
      assert mandate.pdf.blob.service.exist?(mandate.pdf.blob.key)
      assert_not_equal blob.id, mandate.pdf.blob_id
      assert mandate.pdf.download.present?
    end
  end

  test "seed_absences! only creates absences in the current fiscal year" do
    travel_to Date.new(2024, 1, 2)
    Current.reset
    with_demo_tenant do
      create_current_year_membership_for_absences
      seeder = Demo::Seeder.new

      assert_difference -> { Absence.count }, Demo::Seeder::ABSENCES_PER_YEAR do
        seeder.stub(:rand, 1) do
          seeder.send(:seed_absences!)
        end
      end

      Absence.find_each do |absence|
        assert Current.fy_range.cover?(absence.started_on)
      end
    end
  end

  test "seed_absences! stays valid on the first day of a non-January fiscal year" do
    travel_to Date.new(2024, 4, 1)
    org(fiscal_year_start_month: 4)
    Current.reset
    with_demo_tenant do
      Demo::Seeder::ABSENCES_PER_YEAR.times do
        create_current_year_membership_for_absences(
          started_on: Date.new(2024, 4, 1),
          ended_on: Date.new(2025, 3, 31))
      end
      seeder = Demo::Seeder.new

      assert_difference -> { Absence.count }, Demo::Seeder::ABSENCES_PER_YEAR do
        seeder.stub(:rand, 1) do
          seeder.send(:seed_absences!)
        end
      end

      Absence.find_each do |absence|
        assert_operator absence.started_on, :>=, Current.fy_range.min,
          "expected #{absence.started_on} to be in #{Current.fy_range}"
      end
    end
  end

  test "create_absence_for! skips memberships with no current-FY deliveries" do
    travel_to Date.new(2024, 1, 2)
    Current.reset
    with_demo_tenant do
      seeder = Demo::Seeder.new

      assert_no_difference -> { Absence.count } do
        seeder.send(:create_absence_for!, memberships(:john_past))
      end
    end
  end

  test "create_absence_for! uses current-FY delivery dates at an April fiscal-year boundary" do
    travel_to Date.new(2024, 4, 1)
    org(fiscal_year_start_month: 4)
    Current.reset
    with_demo_tenant do
      membership = create_current_year_membership_for_absences(
        started_on: Date.new(2024, 4, 1),
        ended_on: Date.new(2025, 3, 31))
      seeder = Demo::Seeder.new

      assert_difference -> { Absence.count }, 1 do
        seeder.stub(:rand, 1) do
          seeder.send(:create_absence_for!, membership)
        end
      end

      absence = Absence.order(:id).last
      assert_operator absence.started_on, :>=, Date.new(2024, 4, 1)
      assert Current.fy_range.cover?(absence.started_on)
      assert_operator absence.ended_on, :>, absence.started_on
    end
  end

  test "seed_bidding_rounds! is a no-op outside demo-de" do
    travel_to Date.new(2024, 8, 15)
    with_demo_tenant do
      assert_no_difference -> { BiddingRound.count } do
        Demo::Seeder.new.send(:seed_bidding_rounds!)
      end
    end
  end

  test "seed_bidding_rounds! fails then completes a current-year round that sets membership prices" do
    travel_to Date.new(2024, 8, 15)
    with_demo_tenant do
      german_org(
        sepa_creditor_identifier: "DE98ZZZ09999999999",
        features: Current.org.features | [ :sepa, :bidding_round ],
        bidding_round_basket_size_price_min_percentage: 50,
        bidding_round_basket_size_price_max_percentage: 50)
      BiddingRound::Pledge.delete_all
      BiddingRound.delete_all

      seeder = Demo::Seeder.new
      seeder.send(:seed_bidding_rounds!)

      failed = BiddingRound.failed.order(:number).first
      completed = BiddingRound.completed.order(:number).first

      assert_equal [ 2024, 2024 ], [ failed.fy_year, completed.fy_year ]
      assert_equal [ 1, 2 ], [ failed.number, completed.number ]
      assert failed.pledges.any?
      assert completed.pledges.count > failed.pledges.count
      assert failed.total_final_value.present?
      assert completed.total_final_value.present?

      completed.pledges.includes(:membership).each do |pledge|
        assert_equal pledge.basket_size_price, pledge.membership.reload.basket_size_price
      end
    end
  end

  test "ensure_sepa_mandate_pdfs_uploaded! leaves present mandate PDFs in place" do
    enable_sepa_mandate_pdf
    with_demo_tenant do
      german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
      mandate = create_sepa_mandate
      blob_id = mandate.pdf.blob_id

      Demo::Seeder.new.send(:ensure_sepa_mandate_pdfs_uploaded!)
      mandate.reload

      assert_equal blob_id, mandate.pdf.blob_id
      assert mandate.pdf.blob.service.exist?(mandate.pdf.blob.key)
    end
  end

  test "create_promotions! seeds a unique gift voucher and an open offer" do
    travel_to Date.new(2026, 3, 1)
    with_demo_tenant do
      seeder = Demo::Seeder.new
      seeder.send(:create_promotions!)

      promotions = Promotion.order(:id).last(2)
      gift = promotions.find { |promotion| promotion.name == "Gift voucher" }
      offer = promotions.find { |promotion| promotion.name == "Spring offer" }

      assert gift
      assert offer

      assert_equal 40, gift.amount
      assert_equal 1, gift.max_uses
      assert_nil gift.ends_on
      assert_equal 20, offer.amount
      assert_nil offer.max_uses
      assert_equal Date.new(2026, 12, 31), offer.ends_on
    end
  end

  test "reset_organization_settings! resets localized basket content titles, notes, and defaults for every demo language" do
    expected = {
      "de" => {
        title: "Dein Anteilsinhalt",
        note: "Keine Garantie, Last-Minute-Änderungen sind möglich",
        extra_title: "Solidaritätspreis",
        extra_public_title: "Solidarität",
        extra_label: "+ {{ extra | ceil }}.00/Anteil",
        invoice_info: "Zahlbar innerhalb von 30 Tagen, herzlichen Dank.",
        email_footer: "Falls Du Fragen oder Anmerkungen hast",
        email_signature: "Bis bald,",
        creditor_name: "Demo Bauernhof",
        sepa_info: "Der Betrag wird per SEPA-Lastschrift eingezogen."
      },
      "fr" => {
        title: "Contenu de votre panier",
        note: "Sans garantie, des changements de dernière minute sont possibles",
        extra_title: "Prix solidaire",
        extra_public_title: "Solidarité",
        extra_label: "+ {{ extra | ceil }}.00/panier",
        invoice_info: "Payable dans les 30 jours, avec nos remerciements.",
        email_footer: "En cas de questions ou remarques",
        email_signature: "Au plaisir,",
        creditor_name: "Ferme Démo",
        sepa_info: nil
      },
      "en" => {
        title: "Your basket contents",
        note: "No guarantee, last-minute changes are possible",
        extra_title: "Solidarity price",
        extra_public_title: "Solidarity",
        extra_label: "+ {{ extra | ceil }}.00/basket",
        invoice_info: "Payable within 30 days, with our thanks.",
        email_footer: "If you have any questions or comments",
        email_signature: "Best regards,",
        creditor_name: "Demo Farm",
        sepa_info: nil
      },
      "it" => {
        title: "Contenuto della tua cesta",
        note: "Nessuna garanzia, sono possibili cambiamenti dell'ultimo minuto",
        extra_title: "Prezzo solidale",
        extra_public_title: "Solidarietà",
        extra_label: "+ {{ extra | ceil }}.00/cesta",
        invoice_info: "Pagabile entro 30 giorni, con le nostre ringraziamenti.",
        email_footer: "Se hai domande o commenti",
        email_signature: "Saluti,",
        creditor_name: "Fattoria Demo",
        sepa_info: nil
      },
      "nl" => {
        title: "Inhoud van je pakket",
        note: "Geen garantie, last-minute wijzigingen zijn mogelijk",
        extra_title: "Solidariteitsprijs",
        extra_public_title: "Solidariteit",
        extra_label: "+ {{ extra | ceil }}.00/pakket",
        invoice_info: "Betaalbaar binnen 30 dagen, met dank.",
        email_footer: "Als je vragen of opmerkingen hebt",
        email_signature: "Met vriendelijke groet,",
        creditor_name: "Demo Boerderij",
        sepa_info: nil
      }
    }

    expected.each do |locale, values|
      org(
        languages: [ "en" ],
        basket_i18n_scopes: { "en" => "bag", locale => "bag" },
        basket_content_member_visible: false,
        basket_content_member_visible_hours_before: 12,
        basket_content_member_titles: { "en" => "Your pocket contents", locale => "Your pocket contents" },
        basket_content_member_notes: { "en" => "No guarantee, last-minute changes are possible", locale => "No guarantee, last-minute changes are possible" },
        member_form_delivery_cycle_labels: { "en" => "Custom cycle label", locale => "Custom cycle label" },
        new_member_fee_descriptions: { "en" => "Custom fee", locale => "Custom fee" })
      Current.org.update!("member_form_price_reductions_text_#{locale}" => "Custom reduction text")
      Current.org # warm Current.org cache with pre-reset state

      with_demo_tenant do
        Tenant.stub(:demo_language, locale) do
          Demo::Seeder.new.send(:reset_organization_settings!)
        end
      end

      reset_org = Organization.instance
      assert_equal [ locale ], reset_org.languages
      assert reset_org.basket_content_member_visible?
      assert_equal 168, reset_org.basket_content_member_visible_hours_before
      assert reset_org.basket_content_member_display_quantity?
      assert_not reset_org.basket_content_member_display_product_url?
      I18n.with_locale(locale) do
        assert_equal values[:title], reset_org.basket_content_member_title
        assert_equal values[:note], reset_org.basket_content_member_note
        assert_equal values[:extra_title], reset_org.basket_price_extra_title
        assert_equal values[:extra_public_title], reset_org.basket_price_extra_public_title
        assert_includes reset_org.basket_price_extra_label, values[:extra_label]
        assert_equal values[:invoice_info], reset_org.invoice_info
        assert_includes reset_org.email_footer, values[:email_footer]
        assert_includes reset_org.email_footer, values[:creditor_name]
        assert_includes reset_org.email_signature, values[:email_signature]
        if values[:sepa_info]
          assert_equal values[:sepa_info], reset_org.invoice_sepa_info
        else
          assert_nil reset_org.invoice_sepa_info
        end
      end
      assert_equal({}, reset_org[:member_form_delivery_cycle_labels])
      assert_equal({}, reset_org[:new_member_fee_descriptions])
      assert_equal({}, reset_org[:privacy_policy_urls])
      assert_empty reset_org.send("member_form_price_reductions_text_#{locale}")
    end
  ensure
    Faker::Config.locale = :en
  end

  test "reset_organization_settings! succeeds even when basket_content_member_titles is blank before reset" do
    org(languages: [ "en" ], basket_content_member_titles: {}, basket_content_member_notes: {})

    with_demo_tenant do
      Tenant.stub(:demo_language, "de") do
        Demo::Seeder.new.send(:reset_organization_settings!)
      end
    end

    reset_org = Organization.instance
    assert_equal "Dein Anteilsinhalt", reset_org.basket_content_member_title("de")
    assert_equal "Keine Garantie, Last-Minute-Änderungen sind möglich", reset_org.basket_content_member_note("de")
  ensure
    Faker::Config.locale = :en
  end

  private

  COMPACT_SEED_COUNTS = {
    FOUNDING_MEMBERS_COUNT: 2,
    YEAR_MINUS_ONE_JOINERS_COUNT: 1,
    CURRENT_YEAR_JOINERS_COUNT: 1,
    YEAR_MINUS_TWO_CHURNED_COUNT: 1,
    YEAR_MINUS_ONE_CHURNED_COUNT: 1,
    EARLY_EXITS_PER_CHURN_YEAR: 1,
    TRIAL_MEMBERS_COUNT: 1,
    WAITING_MEMBERS_COUNT: 1,
    SUPPORT_MEMBERS_COUNT: 1,
    PENDING_MEMBERS_COUNT: 1,
    NEXT_FY_RENEWAL_CANCELED_COUNT: 1,
    NEXT_FY_RENEWAL_OPENED_COUNT: 1,
    NEXT_FY_RENEWAL_PENDING_COUNT: 1,
    NEXT_FY_NEW_MEMBERS_COUNT: 1,
    PRODUCTS: Demo::Seeder::PRODUCTS.first(1)
  }.freeze

  def with_compact_seed_counts
    originals = COMPACT_SEED_COUNTS.keys.index_with { |const| Demo::Seeder.const_get(const) }
    COMPACT_SEED_COUNTS.each do |const, value|
      Demo::Seeder.send(:remove_const, const)
      Demo::Seeder.const_set(const, value)
    end
    yield
  ensure
    originals&.each do |const, value|
      Demo::Seeder.send(:remove_const, const)
      Demo::Seeder.const_set(const, value)
    end
  end

  def compact_seeder
    seeder = Demo::Seeder.new
    seeder.define_singleton_method(:create_deliveries_for_year!) do |fiscal_year|
      date = fiscal_year.beginning_of_year
      date += (2 - date.wday) % 7
      deliveries = []

      while date <= fiscal_year.end_of_year
        if fiscal_year.fy_month(date).between?(4, 12)
          delivery = Delivery.new(date: date, shop_open: false)
          delivery.save!(validate: date >= Date.current)
          deliveries << delivery
        end
        date += 3.weeks
      end

      attach_complements_to_deliveries!(deliveries)
      deliveries
    end
    seeder
  end

  def create_sepa_mandate
    member = create_member(country_code: "DE", language: "de")
    SEPAMandate.create!(
      member: member,
      iban: "DE21500500009876543210",
      umr: member.id.to_s,
      signed_on: Date.current,
      source: "admin")
  end

  def create_current_year_membership_for_absences(**attrs)
    create_membership({
      member: create_member,
      basket_size: basket_sizes(:medium),
      depot: depots(:farm),
      delivery_cycle: delivery_cycles(:mondays)
    }.merge(attrs))
  end

  def prepare_membership_seeder
    farm = depots(:farm)
    seeder = Demo::Seeder.new
    seeder.instance_variable_set(:@small, basket_sizes(:small))
    seeder.instance_variable_set(:@medium, basket_sizes(:medium))
    seeder.instance_variable_set(:@large, basket_sizes(:large))
    seeder.instance_variable_set(:@farm_depot, farm)
    seeder.instance_variable_set(:@market_depot, farm)
    seeder.instance_variable_set(:@home_depot, farm)
    seeder.instance_variable_set(:@all_depots, [ farm ])
    seeder.instance_variable_set(:@all_complements, [ basket_complements(:eggs) ])
    seeder
  end

  def clear_seed_records_for_membership_test!
    Shop::OrderItem.delete_all
    Shop::Order.delete_all
    Shop::OrderGroup.delete_all
    MailDelivery::Email.delete_all
    MailDelivery.delete_all
    Newsletter::Publication.delete_all
    Newsletter::Block.delete_all
    Newsletter.delete_all
    ActivityParticipation.delete_all
    Activity.delete_all
    BasketsBasketComplement.delete_all
    Basket.delete_all
    BasketShift.delete_all
    Absence.delete_all
    Payment.delete_all
    InvoiceItem.delete_all
    Invoice.delete_all
    SEPAMandate.delete_all
    BiddingRound::Pledge.delete_all
    BiddingRound.delete_all
    MembershipsBasketComplement.delete_all
    MembersBasketComplement.delete_all
    MembershipPriceReduction.delete_all
    PromotionClaim.delete_all
    ForcedDelivery.delete_all
    Membership.delete_all
    Session.where.not(member_id: nil).delete_all
    MemberCard.delete_all
    Member.delete_all
    EmailSuppression.delete_all
    Audit.delete_all
    Shop::ProductVariant.delete_all
    Demo::Seeder.new.send(:delete_reference_records!)
  end
end
