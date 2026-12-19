# frozen_string_literal: true

require "test_helper"

class BasketPriceExtraFeatureTest < ActiveSupport::TestCase
  test "default_basket_price_extra_label_details returns details for all languages" do
    org = organizations(:acme)
    details = org.default_basket_price_extra_label_details

    assert_equal Organization::LANGUAGES, details.keys
  end

  test "default_basket_price_extra_label_details returns expected Liquid template" do
    org = organizations(:acme)
    details = org.default_basket_price_extra_label_details

    details.each_value do |detail|
      assert_equal "{% if extra != 0 %}{{ full_year_price }}{% endif %}", detail
    end
  end

  test "set_basket_price_extra_defaults sets label_details and leaves labels empty on create" do
    org = Organization.new
    org.send(:set_basket_price_extra_defaults)

    assert_equal({}, org[:basket_price_extra_labels])
    assert_equal org.default_basket_price_extra_label_details, org.basket_price_extra_label_details
  end

  test "structured label and detail detection across legacy, case, and custom templates" do
    org = organizations(:acme)

    org[:basket_price_extra_labels] = { "en" => "" }
    org[:basket_price_extra_label_details] = { "en" => "{% if extra != 0 %}{{ full_year_price }}{% endif %}" }
    org.basket_price_extra_dynamic_pricing = "\r\n"
    state = org.basket_price_extra_editor_state
    assert state[:label_structured]["en"]
    assert_equal({}, state[:label_overrides]["en"])
    assert state[:detail_structured]["en"]
    assert state[:show_yearly_total]
    assert_not state[:custom_liquid]
    assert_not state[:advanced_open]

    # Legacy template with dead 1.5 branch and custom base price wording
    org[:basket_price_extra_labels] = {
      "en" => "{% if extra == 0 %}\r\nMinimum price\r\n{% elsif extra == 1.5 %}\r\n+ {{ extra }}/basket\r\n{% else %}\r\n+ {{ extra | ceil }}.-/basket\r\n{% endif %}"
    }
    state = org.basket_price_extra_editor_state
    assert state[:label_structured]["en"]
    assert_equal({ 0.0 => "Minimum price" }, state[:label_overrides]["en"])
    assert_not state[:custom_liquid]

    # Legacy template with customized multi-word suffix stays custom
    org[:basket_price_extra_labels] = {
      "en" => "{% if extra == 0 %}Base price{% else %}+ {{ extra | ceil }}.00/basket solidarity{% endif %}"
    }
    assert_not org.basket_price_extra_editor_state[:label_structured]["en"]

    # Structured case template for labels and details
    org[:basket_price_extras] = [ 0.0, 2.0, 4.0 ]
    org[:basket_price_extra_labels] = {
      "en" => "{% case extra %}\n{% when 0 %}Standard\n{% when 4 %}Solidarity\n{% endcase %}"
    }
    org[:basket_price_extra_label_details] = {
      "en" => "{% case extra %}\n{% when 4 %}{% if full_year_price != blank %}{{ full_year_price }}, {% endif %}Helps farmers\n{% else %}{% if extra != 0 %}{{ full_year_price }}{% endif %}\n{% endcase %}"
    }
    state = org.basket_price_extra_editor_state
    assert_equal({ 0.0 => "Standard", 4.0 => "Solidarity" }, state[:label_overrides]["en"])
    assert_equal({ show_yearly_total: true, overrides: { 4.0 => "Helps farmers" } }, state[:detail_parsed]["en"])
    assert_not state[:custom_liquid]

    # Case template with orphan branch outside basket_price_extras stays custom
    org[:basket_price_extra_labels] = {
      "en" => "{% case extra %}\n{% when 99 %}Legacy tier\n{% endcase %}"
    }
    state = org.basket_price_extra_editor_state
    assert_not state[:label_structured]["en"]
    assert state[:custom_liquid]

    # Duplicate when branch, empty when branch, or non-zero detail omitting yearly prefix stays custom
    org[:basket_price_extra_labels] = {
      "en" => "{% case extra %}\n{% when 4 %}First\n{% when 4 %}Second\n{% endcase %}"
    }
    assert_not org.basket_price_extra_editor_state[:label_structured]["en"]

    org[:basket_price_extra_labels] = {
      "en" => "{% case extra %}\n{% when 4 %}\n{% endcase %}"
    }
    assert_not org.basket_price_extra_editor_state[:label_structured]["en"]

    org[:basket_price_extra_labels] = { "en" => "" }
    org[:basket_price_extra_label_details] = {
      "en" => "{% case extra %}\n{% when 4 %}No yearly total here\n{% else %}{% if extra != 0 %}{{ full_year_price }}{% endif %}\n{% endcase %}"
    }
    assert_not org.basket_price_extra_editor_state[:detail_structured]["en"]

    org[:basket_price_extra_label_details] = {
      "en" => "{% case extra %}\n{% when 4 %}\n{% else %}{% if extra != 0 %}{{ full_year_price }}{% endif %}\n{% endcase %}"
    }
    assert_not org.basket_price_extra_editor_state[:detail_structured]["en"]

    # Custom Liquid label auto-opens Advanced
    org[:basket_price_extra_labels] = { "en" => "{% if extra < 15 %}Class {{ extra | floor }}{% else %}Support{% endif %}" }
    state = org.basket_price_extra_editor_state
    assert_not state[:label_structured]["en"]
    assert_nil state[:label_overrides]["en"]
    assert state[:custom_liquid]
    assert state[:advanced_open]

    # Custom Liquid detail auto-opens Advanced
    org[:basket_price_extra_labels] = { "en" => "" }
    org[:basket_price_extra_label_details] = { "en" => "wage ~{{ extra | plus: 20 }}" }
    state = org.basket_price_extra_editor_state
    assert_not state[:detail_structured]["en"]
    assert state[:custom_liquid]

    # Dynamic pricing auto-opens Advanced
    org[:basket_price_extra_label_details] = { "en" => "" }
    org.basket_price_extra_dynamic_pricing = "{{ extra | times: 2 }}"
    state = org.basket_price_extra_editor_state
    assert state[:custom_liquid]
    assert state[:advanced_open]
  end

  test "basket_price_extras? returns true when extras are configured" do
    org = organizations(:acme)
    org[:basket_price_extras] = [ 0, 1, 2 ]

    assert org.basket_price_extras?
  end

  test "basket_price_extras? returns false when no extras configured" do
    org = organizations(:acme)
    org[:basket_price_extras] = []

    assert_not org.basket_price_extras?
  end

  test "basket_price_extras= parses comma-separated string" do
    org = organizations(:acme)
    org.basket_price_extras = "0, 1.5, 2, 3"

    assert_equal [ 0.0, 1.5, 2.0, 3.0 ], org[:basket_price_extras]
  end

  test "basket_price_extras returns comma-separated string" do
    org = organizations(:acme)
    org[:basket_price_extras] = [ 0, 1.5, 2 ]

    assert_equal "0, 1.5, 2", org.basket_price_extras
  end

  test "calculate_basket_price_extra returns extra when no dynamic pricing" do
    org = organizations(:acme)
    org.basket_price_extra_dynamic_pricing = nil

    assert_equal 2.5, org.calculate_basket_price_extra(2.5, 30, 1, 5, 40)
  end

  test "calculate_basket_price_extra evaluates dynamic pricing formula" do
    org = organizations(:acme)
    org.basket_price_extra_dynamic_pricing = "{{ extra | times: basket_size_price | divided_by: 30 }}"

    result = org.calculate_basket_price_extra(2, 60, 1, 5, 40)
    assert_equal 4.0, result
  end

  test "calculate_basket_price_extra exposes the delivery cycle" do
    travel_to "2024-01-01"
    cycle = delivery_cycles(:mondays)
    cycle.update_column(:deliveries_counts, { "2024" => 17, "2025" => 0 })
    cycle.reload
    Current.reset
    org = organizations(:acme)
    org.basket_price_extra_dynamic_pricing = <<-LIQUID
      {% if delivery_cycle_id == #{cycle.id} %}
        {{ delivery_cycle_deliveries_count }}
      {% else %}
        0
      {% endif %}
    LIQUID

    result = org.calculate_basket_price_extra(
      1, 10, basket_sizes(:small).id, 0, 33,
      delivery_cycle: cycle,
      basket_size: basket_sizes(:small))

    assert_equal 17.0, result
  end

  test "calculate_basket_price_extra keeps deliveries_count unchanged" do
    org = organizations(:acme)
    org.basket_price_extra_dynamic_pricing = "{{ deliveries_count }}"

    result = org.calculate_basket_price_extra(
      1, 10, 1, 0, 40,
      delivery_cycle: delivery_cycles(:thursdays),
      basket_size: basket_sizes(:small))

    assert_equal 40.0, result
  end
end
