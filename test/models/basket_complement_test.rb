# frozen_string_literal: true

require "test_helper"

class BasketComplementTest < ActiveSupport::TestCase
  def member_ordered_names
    BasketComplement.member_ordered.map(&:name)
  end

  test "member_ordered" do
    travel_to "2024-01-01"
    basket_complements(:eggs)
      .update!(price: 5, delivery_ids: [ deliveries(:monday_1).id ])
    basket_complements(:cheese)
      .update!(price: 6, delivery_ids: deliveries(:monday_1, :monday_2, :monday_3).pluck(:id))
    basket_complements(:bread)
      .update!(price: 7, delivery_ids: deliveries(:monday_1, :monday_2).pluck(:id))

    # deliveries_count_desc is the default
    assert_equal %w[ Cheese Bread Eggs ], member_ordered_names

    org(basket_complements_member_order_mode: "price_asc")
    assert_equal %w[ Eggs Cheese Bread ], member_ordered_names

    org(basket_complements_member_order_mode: "price_desc")
    assert_equal %w[ Bread Cheese Eggs ], member_ordered_names

    org(basket_complements_member_order_mode: "deliveries_count_asc")
    assert_equal %w[ Eggs Bread Cheese ], member_ordered_names

    org(basket_complements_member_order_mode: "name_asc")
    assert_equal %w[ Bread Cheese Eggs ], member_ordered_names

    basket_complements(:eggs).update!(member_order_priority: 0)
    assert_equal %w[ Eggs Bread Cheese ], member_ordered_names
  end

  test "notify_days_before_delivery defaults to one" do
    assert_equal 1, BasketComplement.new.notify_days_before_delivery
  end

  test "display_in_delivery_sheets defaults to true and scopes displayed complements" do
    assert BasketComplement.new.display_in_delivery_sheets

    bread = basket_complements(:bread)
    cheese = basket_complements(:cheese)
    bread.update!(display_in_delivery_sheets: false)

    assert_not_includes BasketComplement.displayed_in_delivery_sheets, bread
    assert_includes BasketComplement.displayed_in_delivery_sheets, cheese
  end

  test "notify_days_before_delivery must be a non-negative integer" do
    complement = basket_complements(:bread)

    assert complement.update(notify_days_before_delivery: 0)
    assert_not complement.update(notify_days_before_delivery: -1)
    assert_not complement.update(notify_days_before_delivery: 1.5)
    assert_not complement.update(notify_days_before_delivery: nil)
  end

  test "deliveries_count counts future deliveries when exists" do
    travel_to "2024-01-01"
    c = basket_complements(:cheese)

    deliveries(:monday_1, :monday_2).each do |delivery|
      delivery.update!(basket_complement_ids: [ c.id ])
    end

    assert_changes -> { BasketComplement.find(c.id).deliveries_count }, from: 2, to: 1 do
      deliveries(:monday_future_1).update!(basket_complement_ids: [ c.id ])
    end
  end

  test "deliveries_count supports preloaded deliveries" do
    travel_to "2024-01-01"
    complement = BasketComplement.preload(:future_deliveries, :current_deliveries).find(bread_id)

    assert_predicate complement.association(:future_deliveries), :loaded?
    assert_predicate complement.association(:current_deliveries), :loaded?
    assert_equal 10, complement.deliveries_count
  end

  test "delivery_ids uses preloaded deliveries without plucking" do
    travel_to "2024-01-01"
    complement = BasketComplement.preload(:future_deliveries, :current_deliveries).find(bread_id)
    expected = BasketComplement.find(bread_id).delivery_ids

    queries = collect_sql_queries { complement.delivery_ids }

    assert_equal expected.sort, complement.delivery_ids.sort
    assert_empty queries.select { |sql|
      sql.match?(/FROM ["`](?:deliveries|basket_complements_deliveries)["`]/i)
    }
  end

  test "can_delete? is false when memberships_basket_complements exist" do
    assert_not basket_complements(:bread).can_delete?
  end

  test "can_delete? is false when only baskets_basket_complements exist" do
    travel_to "2024-01-01"
    complement = basket_complements(:eggs)
    BasketsBasketComplement.insert_all([ {
      basket_id: baskets(:john_1).id,
      basket_complement_id: complement.id,
      quantity: 1,
      price: complement.price,
      created_at: Time.current,
      updated_at: Time.current
    } ])

    assert_not complement.can_delete?
  end

  test "can_delete? uses EXISTS even when join rows are preloaded" do
    travel_to "2024-01-01"
    complement = BasketComplement
      .preload(:baskets_basket_complement, :memberships_basket_complements)
      .find(bread_id)

    queries = collect_sql_queries { complement.can_delete? }

    assert_not complement.can_delete?
    assert queries.any? { |sql|
      sql.match?(/FROM ["`]memberships_basket_complements["`]/i) &&
        (sql.match?(/SELECT 1 AS one/i) || sql.match?(/LIMIT 1/i))
    }
  end

  test "adds/removes basket_complement on subscribed baskets" do
    travel_to "2024-01-01"
    eggs = basket_complements(:eggs)
    cheese = basket_complements(:cheese)

    memberships(:john).update!(subscribed_basket_complement_ids: [ eggs.id, cheese.id ])

    assert_changes -> { baskets(:john_1).reload.complement_ids }, from: [], to: [ eggs.id ] do
      perform_enqueued_jobs do
        eggs.update!(current_delivery_ids: [ deliveries(:monday_1).id ])
      end
    end
    assert_equal 6, baskets(:john_1).complements_price

    # Cheese comes before Eggs alphabetically
    assert_changes -> { baskets(:john_1).reload.complement_ids }, from: [ eggs.id ], to: [ cheese.id, eggs.id ] do
      perform_enqueued_jobs do
        cheese.update!(current_delivery_ids: [ deliveries(:monday_1).id ])
      end
    end
    assert_equal 6 + 5, baskets(:john_1).complements_price

    assert_changes -> { baskets(:john_1).reload.complement_ids }, from: [ cheese.id, eggs.id ], to: [ cheese.id ] do
      perform_enqueued_jobs do
        eggs.update!(current_delivery_ids: [])
      end
    end
    assert_equal 5, baskets(:john_1).complements_price
  end

  test "does not modify basket_complement on subscribed baskets for past deliveries" do
    travel_to "2024-01-01"
    c = basket_complements(:eggs)
    memberships(:john).update!(subscribed_basket_complement_ids: [ c.id ])
    perform_enqueued_jobs do
      c.update!(current_delivery_ids: [ deliveries(:monday_1).id ])
    end

    travel_to "2025-01-01"
    Current.reset # clear memoized fiscal_year after travel_to
    c.reload
    assert_no_changes -> { baskets(:john_1).reload.complement_ids }, from: [ c.id ] do
      perform_enqueued_jobs do
        c.update!(current_delivery_ids: [])
      end
    end
  end

  private

  def collect_sql_queries
    queries = []
    callback = ->(_name, _start, _finish, _id, payload) {
      sql = payload[:sql]
      queries << sql unless payload[:name] == "SCHEMA" || sql.match?(/\A(?:BEGIN|COMMIT|SAVEPOINT|RELEASE)/i)
    }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    queries
  end
end
