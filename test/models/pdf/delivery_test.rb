# frozen_string_literal: true

require "test_helper"
require "tempfile"

class PDF::DeliveryTest < ActiveSupport::TestCase
  def save_pdf_and_return_strings(delivery, depot = nil)
    pdf = PDF::Delivery.new(delivery, depot)
    # pdf.render_file(Rails.root.join("tmp/delivery.pdf"))
    pdf_strings(pdf.render)
  end

  def assert_member_names_in_order(pdf_strings, *names)
    positions = names.map { |name| pdf_strings.index(name) }
    missing = names.zip(positions).select { |_name, position| position.nil? }.map(&:first)
    assert_empty missing, "Missing from PDF: #{missing.join(", ")}"
    ordered = names.zip(positions).sort_by(&:last).map(&:first)
    assert_equal names, ordered
  end

  test "generates invoice with support amount + complements + annual membership" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_1)
    delivery.update!(basket_complements: [
      basket_complements(:cheese),
      basket_complements(:eggs)
    ])
    members(:bob).update!(delivery_note: "Code 1234")
    memberships(:bob).baskets.first.update!(
      baskets_basket_complements_attributes: {
        "0" => { basket_complement_id: cheese_id, quantity: 1 },
        "1" => { basket_complement_id: eggs_id, quantity: 2 }
      })
    create_absence(
      member: members(:anna),
      started_on: delivery.date,
      ended_on: delivery.date + 1.week)

    pdf_strings = save_pdf_and_return_strings(delivery)
    assert_includes pdf_strings, "1 April 2024"
    assert_includes pdf_strings, "W14"
    assert_includes pdf_strings, "#1"

    assert_includes pdf_strings, "Our farm"
    assert_includes pdf_strings, "Medium basket"
    assert_contains pdf_strings, "Member", "1", "Signature"
    assert_contains pdf_strings, "John Doe", "1"

    assert_includes pdf_strings, "Home"
    assert_contains pdf_strings, "Small basket", "Cheese", "Eggs"
    assert_contains pdf_strings, "1", "1", "2"
    assert_contains pdf_strings, "Member", "Address"
    assert_contains pdf_strings, "Bob Doe", "Nowhere 44", "1234 City"
    assert_includes pdf_strings, "Code 1234"

    assert_includes pdf_strings, "Bakery"
    assert_includes pdf_strings, "Large basket"
    assert_contains pdf_strings, "Anna Doe", "1", "ABSENT"

    assert_includes pdf_strings, "If you have any comments or issues, please contact us at +41 76 449 59 38."
    assert_includes pdf_strings, "– 1 Jan 24, 00:00 –"

    assert_not pdf_strings.include?("Jane Doe")
  end

  test "changes page shows ended members on monday_2" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_2) # 2024-04-08, Bob & Anna ended 2024-04-05

    pdf_strings = save_pdf_and_return_strings(delivery)

    # Changes page header
    assert_includes pdf_strings, "Changes"

    # Bob and Anna should appear as ended with basket description
    assert pdf_strings.any? { |s| s.start_with?("Ended (") }, "Expected an 'Ended (...)' entry in PDF"
    assert_contains pdf_strings, "Bob Doe"
    assert_contains pdf_strings, "Anna Doe"
  end

  test "changes page on first delivery of fiscal year shows new members" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_1) # first delivery of FY

    pdf_strings = save_pdf_and_return_strings(delivery)

    assert_includes pdf_strings, "Changes"
    assert_includes pdf_strings, "New"
  end

  test "changes page excluded from per-depot PDF" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_2)

    pdf_strings = save_pdf_and_return_strings(delivery, depots(:farm))

    assert_not_includes pdf_strings, "Changes"
  end

  test "changes page shows depot change" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_2)

    baskets(:john_2).update_columns(depot_id: depots(:bakery).id)

    pdf_strings = save_pdf_and_return_strings(delivery)

    assert_includes pdf_strings, "Changes"

    detail = pdf_strings.find { |s| s.include?("Farm") && s.include?("=>") && s.include?("Bakery") }
    assert detail, "Expected depot change details 'Farm => Bakery' in PDF"
  end

  test "changes page does not show ended members on later deliveries" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_5) # 2024-04-29, well after Bob/Anna ended on 2024-04-05

    pdf_strings = save_pdf_and_return_strings(delivery)
    assert_not_includes pdf_strings, "Ended"
  end

  test "no changes page when there are no changes" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_5)

    memberships(:bob).baskets.destroy_all
    memberships(:bob).destroy
    memberships(:anna).baskets.destroy_all
    memberships(:anna).destroy

    pdf_strings = save_pdf_and_return_strings(delivery)
    assert_not_includes pdf_strings, "Changes"
  end

  test "includes announcement" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_1)

    Announcement.create!(
      text: "Bring back the bags!",
      depot_ids: [ farm_id ],
      delivery_ids: [ delivery.id ]
    )

    pdf_strings = save_pdf_and_return_strings(delivery)
    assert_includes pdf_strings, "Our farm"
    assert_includes pdf_strings, "Bring back the bags!"
  end

  test "summary table fits many shop product columns and a long depot name" do
    travel_to "2024-01-01"
    delivery = deliveries(:thursday_1)
    delivery.update!(shop_open: true)
    depots(:bakery).update!(names: { en: "SupercalifragilisticexpialidociousBakery" })

    items_attributes = 16.times.each_with_object({}) do |i, items|
      product = Shop::Product.create!(
        name: "Extra #{i}",
        display_in_delivery_sheets: true,
        variants_attributes: {
          "0" => { name: "1pc", price: 1 }
        })
      items[i.to_s] = {
        product_id: product.id,
        product_variant_id: product.variants.first.id,
        quantity: 1
      }
    end

    create_shop_order(
      member: members(:jane),
      delivery: delivery,
      depot: depots(:bakery),
      items_attributes: items_attributes)

    pdf_strings = save_pdf_and_return_strings(delivery)
    assert_includes pdf_strings.join, "Supercalifragilistic"
    assert_includes pdf_strings, "Extra 0 (1pc)"
  end

  test "includes shop orders" do
    travel_to "2024-01-01"
    delivery = deliveries(:thursday_1)
    delivery.update!(shop_open: true)

    create_shop_order(
      member: members(:jane),
      delivery: delivery,
      depot: depots(:bakery),
      items_attributes: {
        "0" => {
          product_id: shop_products(:oil).id,
          product_variant_id: shop_product_variants(:oil_1000).id,
          quantity: 2
        },
        "1" => {
          product_id: shop_products(:bread).id,
          product_variant_id: shop_product_variants(:bread_500).id,
          quantity: 3
        }
      })

    pdf_strings = save_pdf_and_return_strings(delivery)
    assert_includes pdf_strings, "Bakery"
    assert_includes pdf_strings, "4 April 2024"
    assert_contains pdf_strings, "Large basket", "Bread", "Farm shop order"
    assert_contains pdf_strings, "1", "4", "1"
    assert_includes pdf_strings, "Signature"
    assert_includes pdf_strings, "Jane Doe"
  end

  test "kilogram shop column header carries the unit and the complement column stays a count" do
    travel_to "2024-01-01"
    delivery = deliveries(:thursday_1)
    delivery.update!(shop_open: true)
    shop_product_variants(:flour_buckwheat).discard!
    shop_products(:flour).update!(display_in_delivery_sheets: true)
    shop_product_variants(:flour_wheat).update!(unit: "kg")

    create_shop_order(
      member: members(:jane),
      delivery: delivery,
      depot: depots(:bakery),
      items_attributes: {
        "0" => {
          product_id: shop_products(:flour).id,
          product_variant_id: shop_product_variants(:flour_wheat).id,
          quantity: "1.25"
        },
        "1" => {
          product_id: shop_products(:bread).id,
          product_variant_id: shop_product_variants(:bread_500).id,
          quantity: 2
        }
      })

    pdf_strings = save_pdf_and_return_strings(delivery)

    assert_includes pdf_strings, shop_products(:flour).reload.delivery_sheet_name
    assert_includes shop_products(:flour).delivery_sheet_name, "kg"
    assert_includes pdf_strings, "1.25"
    assert_includes pdf_strings, "Bread"
    assert_includes pdf_strings, "3"
    assert_not_includes pdf_strings, "3.0"
    assert_not_includes pdf_strings.join, "2 kg"
  end

  test "summary includes depot-group sections when they add information beyond free and paid depots" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_1)

    countryside = DepotGroup.create!(
      names: { en: "Countryside" },
      public_names: { en: "Countryside" },
      member_order_priority: 2)
    city = DepotGroup.create!(
      names: { en: "City" },
      public_names: { en: "City" },
      member_order_priority: 1)

    depots(:farm).update!(group: countryside)
    depots(:home).update!(group: countryside)
    depots(:bakery).update!(group: city)

    pdf_strings = save_pdf_and_return_strings(delivery)

    assert_includes pdf_strings, "City"
    assert_includes pdf_strings, "Countryside"
    assert_includes pdf_strings, "Free depots"
    assert_includes pdf_strings, "Paid depots"
  end

  test "summary includes ungrouped depot subtotals when grouped and ungrouped depots coexist" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_1)

    route = DepotGroup.create!(
      names: { en: "Route" },
      public_names: { en: "Route" })

    depots(:farm).update!(group: route)

    pdf_strings = save_pdf_and_return_strings(delivery)

    assert_includes pdf_strings, "Route"
    assert_includes pdf_strings, "Ungrouped depots"
    refute_includes pdf_strings, "Free depots"
    refute_includes pdf_strings, "Paid depots"
  end

  test "includes basket content on summary and depot pages when enabled" do
    travel_to "2024-01-01"
    Current.org.update!(basket_content_delivery_pdf_visible: true)
    delivery = deliveries(:monday_1)

    # John: medium basket at farm, Anna: large basket at bakery, Bob: small basket at home
    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { medium_id => 4000, large_id => 6000 },
      depots: Depot.all,
      unit: "kg")
    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:cucumbers),
      basket_size_ids_quantities: { small_id => 3, medium_id => 3, large_id => 4 },
      depots: [ depots(:farm), depots(:bakery) ],
      unit: "pc")

    pdf_strings = save_pdf_and_return_strings(delivery)

    # Summary page should show product names
    assert_includes pdf_strings, "Carrots"
    assert_includes pdf_strings, "Cucumbers"

    # Per-depot pages should also show product names
    # Farm depot has John (medium), should show Carrots and Cucumbers
    assert pdf_strings.count { |s| s == "Carrots" } >= 2
  end

  test "does not include basket content when setting is disabled" do
    travel_to "2024-01-01"
    Current.org.update!(basket_content_delivery_pdf_visible: false)
    delivery = deliveries(:monday_1)

    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { medium_id => 5000, large_id => 5000 },
      depots: Depot.all,
      unit: "kg")

    pdf_strings = save_pdf_and_return_strings(delivery)

    # Product names should NOT appear anywhere in the PDF
    refute_includes pdf_strings, "Carrots"
  end

  test "does not include basket content when feature is disabled" do
    travel_to "2024-01-01"
    Current.org.update!(
      basket_content_delivery_pdf_visible: true,
      features: Current.org.features - [ :basket_content ])
    delivery = deliveries(:monday_1)

    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { medium_id => 5000, large_id => 5000 },
      depots: Depot.all,
      unit: "kg")

    pdf_strings = save_pdf_and_return_strings(delivery)

    refute_includes pdf_strings, "Carrots"
  end

  test "basket content per-depot page shows quantities per basket size" do
    travel_to "2024-01-01"
    Current.org.update!(basket_content_delivery_pdf_visible: true)
    delivery = deliveries(:monday_1)

    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { medium_id => 3200, large_id => 4800 },
      depots: Depot.all,
      unit: "kg")

    pdf_strings = save_pdf_and_return_strings(delivery, depots(:farm))

    # Should show product name and quantity formatted with unit
    assert_includes pdf_strings, "Carrots"
    # The quantity for the medium basket (only basket at farm) should be displayed
    assert pdf_strings.any? { |s| s.include?("kg") || s.include?("g") },
      "Expected quantity with kg or g unit in PDF"
  end

  test "abbreviate_last hides surnames on signature sheet" do
    travel_to "2024-01-01"
    Current.org.update!(delivery_pdf_member_name_format: "abbreviate_last")
    delivery = deliveries(:monday_1)

    pdf_strings = save_pdf_and_return_strings(delivery, depots(:farm))

    assert_includes pdf_strings, "John D."
    assert_not_includes pdf_strings, "John Doe"
  end

  test "home delivery depot always shows full name regardless of name format" do
    travel_to "2024-01-01"
    Current.org.update!(delivery_pdf_member_name_format: "abbreviate_last")
    delivery = deliveries(:monday_1)

    pdf_strings = save_pdf_and_return_strings(delivery, depots(:home))

    assert_includes pdf_strings, "Bob Doe"
    assert_not_includes pdf_strings, "Bob D."
  end

  test "home delivery overlay paints host address and overlay note" do
    travel_to "2024-04-01"
    members(:bob).update_column(:delivery_note, "Code 1234")
    HomeDeliveryAddress.create!(
      member: members(:bob),
      name: "Valentine Schneider",
      street: "Chantemerle 16",
      zip: "2000",
      city: "Neuchatel",
      note: "Leave at door",
      deliveries: [ deliveries(:monday_1) ])

    pdf_strings = save_pdf_and_return_strings(deliveries(:monday_1), depots(:home))

    assert_includes pdf_strings, "Bob Doe"
    assert_includes pdf_strings, "Valentine Schneider"
    assert_includes pdf_strings, "Chantemerle 16"
    assert_includes pdf_strings, "2000 Neuchatel"
    assert_includes pdf_strings, "Leave at door"
    assert_not_includes pdf_strings, "Nowhere 44"
    assert_not_includes pdf_strings, "Code 1234"
  end

  test "home delivery overlay keeps member delivery_note when overlay note is blank" do
    travel_to "2024-04-01"
    members(:bob).update_column(:delivery_note, "Code 1234")
    HomeDeliveryAddress.create!(
      member: members(:bob),
      name: "Valentine Schneider",
      street: "Chantemerle 16",
      zip: "2000",
      city: "Neuchatel",
      deliveries: [ deliveries(:monday_1) ])

    pdf_strings = save_pdf_and_return_strings(deliveries(:monday_1), depots(:home))

    assert_includes pdf_strings, "Valentine Schneider"
    assert_includes pdf_strings, "Code 1234"
  end

  test "absent wins over overlay on home delivery sheet" do
    travel_to "2024-04-01"
    HomeDeliveryAddress.create!(
      member: members(:bob),
      name: "Valentine Schneider",
      street: "Chantemerle 16",
      zip: "2000",
      city: "Neuchatel",
      deliveries: [ deliveries(:monday_1) ])
    baskets(:bob_1).update_column(:state, "absent")

    pdf_strings = save_pdf_and_return_strings(deliveries(:monday_1), depots(:home))

    assert_includes pdf_strings, "ABSENT"
    assert_not_includes pdf_strings, "Chantemerle 16"
    assert_not_includes pdf_strings, "Valentine Schneider"
  end

  test "summary and depot totals exclude absent baskets by default" do
    delivery = absent_basket_with_complement

    pdf_strings = save_pdf_and_return_strings(delivery)
    assert_includes pdf_strings, "Total baskets"
    assert_not_includes pdf_strings, "Total (absences included)"
    assert_contains pdf_strings, "Depot", "1", "1", "0", "2", "1", "0"

    bakery = save_pdf_and_return_strings(delivery, depots(:bakery))
    assert_contains bakery, "Member", "0", "0", "Signature"
  end

  test "summary and depot totals include absent baskets when enabled" do
    Current.org.update!(delivery_basket_counts_include_absences: true)
    delivery = absent_basket_with_complement

    pdf_strings = save_pdf_and_return_strings(delivery)
    assert_includes pdf_strings, "Total (absences included)"
    assert_contains pdf_strings, "Depot", "1", "1", "2", "4", "1", "3"

    bakery = save_pdf_and_return_strings(delivery, depots(:bakery))
    assert_contains bakery, "Member", "2", "3", "Signature"
  end

  test "basket content totals stay on active baskets when absences are included" do
    travel_to "2024-01-01"
    Current.org.update!(
      basket_content_delivery_pdf_visible: true,
      delivery_basket_counts_include_absences: true)
    delivery = deliveries(:monday_1)
    baskets(:john_1).update_column(:state, "absent")
    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { medium_id => 3200 },
      depots: [ depots(:farm) ],
      unit: "kg")

    pdf_strings = save_pdf_and_return_strings(delivery, depots(:farm))

    assert_contains pdf_strings, "Member", "1", "Signature"
    assert_equal 1, pdf_strings.count { |string| string.include?("kg") }
    assert_includes pdf_strings, "–"
  end

  test "orders depot members by basket size then name when configured" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_1)
    depot = depots(:farm)
    basket_sizes(:large).update!(price: basket_sizes(:medium).price)
    members(:john).update!(name: "Amy Doe")
    members(:anna).update!(name: "Zoe Doe")
    memberships(:bob).update!(depot: depot)
    memberships(:anna).update!(depot: depot)
    create_shop_order(
      member: members(:jane),
      delivery: delivery,
      depot: depot,
      items_attributes: {
        "0" => {
          product_id: shop_products(:oil).id,
          product_variant_id: shop_product_variants(:oil_1000).id,
          quantity: 2
        }
      })

    assert_equal "name_asc", Current.org.delivery_pdf_member_order_mode
    pdf_strings = save_pdf_and_return_strings(delivery, depot)
    assert_member_names_in_order(pdf_strings, "Amy Doe", "Bob Doe", "Jane Doe", "Zoe Doe")

    Current.org.update!(delivery_pdf_member_order_mode: "basket_size")
    pdf_strings = save_pdf_and_return_strings(delivery, depot)
    # Large and Medium share a price, so BasketSize.ordered puts Large (Zoe) before Medium (Amy).
    # Jane has a shop order and no basket.
    assert_member_names_in_order(pdf_strings, "Bob Doe", "Zoe Doe", "Amy Doe", "Jane Doe")
  end

  test "home delivery keeps manual member order when basket size sorting is on" do
    travel_to "2024-01-01"
    Current.org.update!(delivery_pdf_member_order_mode: "basket_size")
    delivery = deliveries(:monday_1)
    depot = depots(:home)
    memberships(:john).update!(depot: depot)
    memberships(:anna).update!(depot: depot)

    pdf_strings = save_pdf_and_return_strings(delivery, depot)
    assert_member_names_in_order(pdf_strings, "Anna Doe", "Bob Doe", "John Doe")

    depot.update!(member_ids_position: [ members(:john).id, members(:anna).id, members(:bob).id ])
    pdf_strings = save_pdf_and_return_strings(delivery, depot)
    assert_member_names_in_order(pdf_strings, "John Doe", "Anna Doe", "Bob Doe")
  end

  test "escapes markup-like characters in member name and food note" do
    travel_to "2024-01-01"
    Current.org.update!(delivery_pdf_member_info: "food_note")
    delivery = deliveries(:monday_1)
    members(:john).update!(
      name: "John <Doe> & Co",
      food_note: "No <b>peanuts</b> & <eggs>")

    pdf = PDF::Delivery.new(delivery, depots(:farm))
    html = pdf.render_html
    assert_includes html, "John &lt;Doe&gt; &amp; Co"
    assert_includes html, "No &lt;b&gt;peanuts&lt;/b&gt; &amp; &lt;eggs&gt;"

    text = pdf_strings(pdf.render).join("\n")
    assert_includes text, "John <Doe> & Co"
    assert_includes text, "No <b>peanuts</b> & <eggs>"
  end

  test "summary basket content fits 15 products without negative column width" do
    travel_to "2024-01-01"
    Current.org.update!(basket_content_delivery_pdf_visible: true)
    delivery = deliveries(:monday_1)

    15.times do |i|
      product = BasketContent::Product.create!(names: { en: "Crop #{i + 1}" }, unit: "kg")
      create_basket_content(
        delivery: delivery,
        product: product,
        basket_size_ids_quantities: { medium_id => 1000, large_id => 1500 },
        depots: Depot.all,
        unit: "kg")
    end

    pdf = PDF::Delivery.new(delivery)
    text = pdf_strings(pdf.render).join("\n")
    assert_includes text, "Crop 1"
    assert_includes text, "Crop 15"
    assert_includes text, "Farm"
  end

  test "depot basket content overflow includes page numbering and writes PDF file" do
    travel_to "2024-01-01"
    Current.org.update!(basket_content_delivery_pdf_visible: true)
    delivery = deliveries(:monday_1)
    depot = depots(:farm)

    22.times do |i|
      product = BasketContent::Product.create!(names: { en: "Produce #{i + 1}" }, unit: "kg")
      create_basket_content(
        delivery: delivery,
        product: product,
        basket_size_ids_quantities: { medium_id => 500 },
        depots: [ depot ],
        unit: "kg")
    end

    pdf = PDF::Delivery.new(delivery, depot)
    assert_equal "application/pdf", pdf.content_type
    assert_equal "sheets-delivery-#1-20240401.pdf", pdf.filename

    Tempfile.create([ "delivery", ".pdf" ]) do |file|
      pdf.render_file(file.path)
      bytes = File.binread(file.path)
      assert bytes.start_with?("%PDF-")
      pages = pdf_pages(bytes)
      assert_equal 2, pages.size
      text = pages.flatten.join("\n")
      assert_includes text, "1 / 2"
      assert_includes text, "2 / 2"
      assert_includes text, "Produce 1"
      assert_includes text, "Produce 22"
    end
  end

  test "includes delivery date, short ISO week, and number in recap header and depot footer across locales" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_1) # 2024-04-01 -> ISO week 14

    expected_by_locale = {
      en: [ "1 April 2024", "W14" ],
      fr: [ "1 avril 2024", "S14" ],
      de: [ "1. April 2024", "KW 14" ],
      it: [ "1 aprile 2024", "S14" ],
      nl: [ "1 april 2024", "W14" ]
    }

    expected_by_locale.each do |locale, (expected_date, expected_week)|
      I18n.with_locale(locale) do
        pdf = PDF::Delivery.new(delivery)
        html = pdf.render_html
        assert_includes html, 'class="delivery-header-meta"'
        assert_includes html, 'class="delivery-footer-bar"'
        assert_not_includes html, "has-bottom-rule"
        assert_not_includes html, "has-right-rule"

        depot_html = PDF::Delivery.new(delivery, depots(:farm)).render_html
        assert_includes depot_html, 'class="delivery-header-date"'
        assert_not_includes depot_html, 'class="delivery-header-week"'
        assert_not_includes depot_html, 'class="delivery-header-number"'
        assert_includes depot_html, 'class="delivery-footer-bar"'
        assert_includes depot_html, 'class="delivery-footer-week"'
        assert_includes depot_html, 'class="delivery-footer-number"'
        footer_html = depot_html.split('class="delivery-footer-bar"').last
        assert_not_includes footer_html, expected_date
        assert_includes footer_html, expected_week
        assert_includes footer_html, delivery.display_number

        if locale == :en
          pages = pdf_pages(pdf.render)
          assert pages.size >= 3
          pages.each do |page_strings|
            assert_includes page_strings, expected_date
            assert_includes page_strings, expected_week
            assert_includes page_strings, delivery.display_number
          end
        end
      end
    end
  end

  test "summary basket content uses tight responsive layout and vertical headers for many products" do
    travel_to "2024-01-01"
    Current.org.update!(basket_content_delivery_pdf_visible: true)
    delivery = deliveries(:monday_1)

    26.times do |i|
      product = BasketContent::Product.create!(names: { en: "Produce #{i + 1} (Local Farm)" }, unit: "kg")
      create_basket_content(
        delivery: delivery,
        product: product,
        basket_size_ids_quantities: { medium_id => 4000, large_id => 4000 },
        depots: Depot.all,
        unit: "kg")
    end

    pdf = PDF::Delivery.new(delivery)
    html = pdf.render_html
    assert_includes html, "is-cols-tight"
    assert_includes html, "delivery-qty-value"
    assert_includes html, "delivery-qty-unit"
    assert_includes html, "delivery-rotated-label is-vertical"

    assert_includes html, "8.00"
    assert_includes html, "kg"
    assert_includes html, "Farm"
  end

  test "wraps and scales long rotated headers without truncation within page width" do
    travel_to "2024-01-01"
    delivery = deliveries(:monday_1)
    basket_sizes(:medium).update!(
      public_names: { en: "Medium seasonal harvest box (organic certified)" })
    long_complement = BasketComplement.create!(
      names: { en: "Very Long Artisanal Sourdough Bread From Local Mill" },
      public_names: { en: "Very Long Artisanal Sourdough Bread From Local Mill" },
      price: 5,
      delivery_ids: [ delivery.id ])
    baskets(:john_1).update!(
      baskets_basket_complements_attributes: {
        "0" => { basket_complement_id: long_complement.id, quantity: 1 }
      })

    pdf = PDF::Delivery.new(delivery)
    summary_table = pdf.send(:build_summary_table)
    table_left = (PDF::Delivery::PAGE_WIDTH - summary_table.width) / 2.0

    summary_table.rotated_headers.each do |header|
      right_edge = table_left + header.left + header.width * PDF::Delivery::COS_45
      assert_operator right_edge, :<=, PDF::Delivery::PAGE_WIDTH - PDF::Delivery::RIGHT_PAGE_MARGIN + 1.0
    end

    summary_complement = summary_table.rotated_headers.find { |h| h.label == long_complement.public_name }
    assert_equal 2, summary_complement.lines.size
    assert_equal long_complement.public_name, summary_complement.lines.join(" ")
    assert_operator summary_complement.secondary_font_size, :<, summary_complement.font_size

    short_header = summary_table.rotated_headers.find { |h| h.label == "Small basket" }
    assert_equal [ "Small basket" ], short_header.lines
    assert_equal 8.0, short_header.font_size
    assert_nil short_header.secondary_font_size

    depot_table = pdf.send(:build_depot_pages).find { |p| p.depot_name == depots(:farm).public_name }.sheet_table
    depot_basket = depot_table.rotated_headers.find { |h| h.label == basket_sizes(:medium).public_name }
    assert_equal [ "Medium seasonal harvest box", "(organic certified)" ], depot_basket.lines
    assert_equal 8.5, depot_basket.font_size
    assert_operator depot_basket.secondary_font_size, :<, depot_basket.font_size

    html = pdf.render_html
    assert_includes html, "delivery-rotated-label is-multiline"
    assert_includes html, "delivery-rotated-line"
    assert_not_includes html, "text-overflow: ellipsis"

    rendered_text = pdf_strings(pdf.render).join(" ")
    assert_includes rendered_text, "certified)"
    assert_includes rendered_text, "Local Mill"
    assert_not_includes rendered_text, "…"
  end

  test "switches wide summary table headers to vertical so rightmost titles do not truncate" do
    travel_to "2024-01-01"
    delivery = deliveries(:thursday_1)
    delivery.update!(shop_open: true)

    items_attributes = 16.times.each_with_object({}) do |i, items|
      product = Shop::Product.create!(
        name: "Organic Artisanal Specialty #{i} (Local Farm)",
        display_in_delivery_sheets: true,
        variants_attributes: { "0" => { name: "500g", price: 5 } })
      items[i.to_s] = {
        product_id: product.id,
        product_variant_id: product.variants.first.id,
        quantity: 1
      }
    end

    create_shop_order(
      member: members(:jane),
      delivery: delivery,
      depot: depots(:bakery),
      items_attributes: items_attributes)

    pdf = PDF::Delivery.new(delivery)
    summary_table = pdf.send(:build_summary_table)

    assert summary_table.rotated_headers.all? { |h| h.angle == 90 }
    last_header = summary_table.rotated_headers.last
    assert_equal 2, last_header.lines.size
    assert_includes pdf_strings(pdf.render).join(" "), "(500g)"
  end

  test "excludes complements with display_in_delivery_sheets disabled from summary and depot sheets" do
    travel_to "2024-01-01"
    delivery = deliveries(:thursday_1)
    delivery.update!(shop_open: true)
    bread = basket_complements(:bread)
    eggs = basket_complements(:eggs)

    baskets(:jane_1).baskets_basket_complements.create!(basket_complement: eggs, quantity: 2)
    create_shop_order(
      member: members(:jane),
      delivery: delivery,
      depot: depots(:bakery),
      items_attributes: {
        "0" => {
          product_id: shop_products(:bread).id,
          product_variant_id: shop_product_variants(:bread_500).id,
          quantity: 3
        }
      })

    bread.update!(display_in_delivery_sheets: false)

    pdf = PDF::Delivery.new(delivery)
    summary_headers = pdf.send(:build_summary_table).rotated_headers.map(&:label)
    depot_headers = pdf.send(:build_depot_pages).first.sheet_table.rotated_headers.map(&:label)
    rendered_labels = Nokogiri::HTML(pdf.render_html).css(".delivery-rotated-label").map { it.text.strip }

    assert_not_includes summary_headers, "Bread"
    assert_includes summary_headers, "Eggs"
    assert_not_includes depot_headers, "Bread"
    assert_includes depot_headers, "Eggs"
    assert_not_includes rendered_labels, "Bread"
    assert_includes rendered_labels, "Eggs"
    assert_includes baskets(:jane_1).reload.complements, bread

    eggs.update!(display_in_delivery_sheets: false)

    pdf = PDF::Delivery.new(delivery)
    summary_headers = pdf.send(:build_summary_table).rotated_headers.map(&:label)
    depot_headers = pdf.send(:build_depot_pages).first.sheet_table.rotated_headers.map(&:label)
    rendered_labels = Nokogiri::HTML(pdf.render_html).css(".delivery-rotated-label").map { it.text.strip }

    assert_not_includes summary_headers, "Bread"
    assert_not_includes summary_headers, "Eggs"
    assert_not_includes depot_headers, "Bread"
    assert_not_includes depot_headers, "Eggs"
    assert_not_includes rendered_labels, "Bread"
    assert_not_includes rendered_labels, "Eggs"
  end

  private

  def absent_basket_with_complement
    travel_to "2024-04-01"
    delivery = deliveries(:monday_1)
    complement = basket_complements(:cheese)
    delivery.basket_complements << complement
    baskets(:anna_1).update!(
      quantity: 2,
      baskets_basket_complements_attributes: {
        "0" => { basket_complement_id: complement.id, quantity: 3 }
      })
    baskets(:anna_1).update_column(:state, "absent")
    delivery.reload
  end
end
