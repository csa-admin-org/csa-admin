# frozen_string_literal: true

require "test_helper"

class AnnouncementTest < ActiveSupport::TestCase
  test "must be unique per depot and delivery" do
    delivery = deliveries(:monday_1)
    depot = depots(:farm)
    Announcement.create!(
      text: "Bring back the bags!",
      depot_ids: [ depot.id ],
      delivery_ids: [ delivery.id ])

    announcement = Announcement.new(
      text: "No delivery next week",
      depot_ids: [ depot.id ],
      delivery_ids: [ delivery.id ])

    assert_not announcement.valid?
    assert_includes announcement.errors[:base].first,
      "There is already an announcement for the delivery of"
  end

  test "updating an existing announcement does not conflict with itself" do
    announcement = Announcement.create!(
      text: "Bring back the bags!",
      depot_ids: [ depots(:farm).id ],
      delivery_ids: [ deliveries(:monday_1).id ])

    announcement.text = "Updated message"
    assert announcement.valid?
  end

  test "validates depot_ids presence" do
    announcement = Announcement.new(
      text: "Bring back the bags!",
      depot_ids: [],
      delivery_ids: [ deliveries(:monday_1).id ])

    assert_not announcement.valid?
    assert_includes announcement.errors[:depot_ids], "can't be blank"
  end

  test "validates text presence and 140-char maximum for active org languages" do
    blank = Announcement.new(text: "", depot_ids: [ depots(:farm).id ])
    assert_not blank.valid?
    assert blank.errors[:text_en].any?

    too_long = Announcement.new(text: "a" * 141, depot_ids: [ depots(:farm).id ])
    assert_not too_long.valid?
    assert too_long.errors[:text_en].any?

    exact_limit = Announcement.new(text: "a" * 140, depot_ids: [ depots(:farm).id ])
    assert exact_limit.valid?
  end

  test "normalizes and sorts depot_ids and delivery_ids" do
    d1 = deliveries(:monday_1)
    d2 = deliveries(:monday_2)
    f1 = depots(:farm)
    f2 = depots(:bakery)

    announcement = Announcement.new(
      text: "Test",
      depot_ids: [ f2.id.to_s, "", nil, f1.id.to_s ],
      delivery_ids: [ d2.id.to_s, "", nil, d1.id.to_s ])

    assert_equal [ f1.id, f2.id ].sort, announcement.depot_ids
    assert_equal [ d1.id, d2.id ].sort, announcement.delivery_ids
  end

  test "active, past, depots_eq, deliveries_eq, and for scopes" do
    travel_to "2024-01-01"
    farm = depots(:farm)
    bakery = depots(:bakery)
    coming_delivery = deliveries(:monday_1)
    past_delivery = deliveries(:monday_past_1)

    active_announcement = Announcement.create!(
      text: "Coming announcement",
      depot_ids: [ farm.id ],
      delivery_ids: [ coming_delivery.id ])
    past_announcement = Announcement.create!(
      text: "Past announcement",
      depot_ids: [ bakery.id ],
      delivery_ids: [ past_delivery.id ])
    mixed_announcement = Announcement.create!(
      text: "Mixed announcement",
      depot_ids: [ farm.id, bakery.id ],
      delivery_ids: [ deliveries(:monday_past_2).id, deliveries(:monday_2).id ])

    assert_equal [ active_announcement, mixed_announcement ], Announcement.active.order(:id).to_a
    assert_equal [ past_announcement ], Announcement.past.to_a
    assert_equal [ active_announcement, mixed_announcement ], Announcement.depots_eq(farm.id).order(:id).to_a
    assert_equal [ past_announcement, mixed_announcement ], Announcement.depots_eq(bakery.id.to_s).order(:id).to_a
    assert_equal [ active_announcement ], Announcement.deliveries_eq(coming_delivery.id).to_a
    assert_equal [ past_announcement ], Announcement.deliveries_eq(past_delivery.id).to_a

    assert_equal active_announcement, Announcement.for(coming_delivery, farm)
    assert_nil Announcement.for(coming_delivery, bakery)
    assert_equal [ past_delivery ], past_announcement.deliveries.to_a
    assert_empty past_announcement.coming_deliveries
    assert_equal [ coming_delivery ], active_announcement.coming_deliveries
  end
end
