# frozen_string_literal: true

require "test_helper"

class NumbersHelperTest < ActionView::TestCase
  test "currency_symbol returns euro sign for EUR and code otherwise" do
    assert_equal "CHF", currency_symbol
    assert_equal "€", currency_symbol("EUR")
    assert_equal "CHF", currency_symbol("CHF")
    assert_equal "RAD", currency_symbol("RAD")
  end

  test "cur formats CHF as prefix in all locales" do
    %i[en fr de it nl].each do |locale|
      I18n.with_locale(locale) do
        assert_equal "CHF\u00A0748.00", cur(748)
        assert_equal "CHF\u00A01'500.00", cur(1500)
        assert_equal "CHF\u00A0-73.20", cur(-73.2)
        assert_equal "CHF\u00A00.00", cur(0)
        assert_equal "CHF\u00A00.00", cur(nil)
      end
    end
  end

  test "cur formats RAD as prefix even inside an EUR organization" do
    org(currency_code: "EUR")

    %i[en fr de it nl].each do |locale|
      I18n.with_locale(locale) do
        assert_equal "RAD\u00A0748.00", cur(748, currency_code: "RAD")
        assert_equal "RAD\u00A0-73.20", cur(-73.2, currency_code: "RAD")
      end
    end
  end

  test "cur formats EUR as suffix in de, fr, and it" do
    org(currency_code: "EUR")

    %i[de fr it].each do |locale|
      I18n.with_locale(locale) do
        assert_equal "748.00\u00A0€", cur(748)
        assert_equal "1'500.00\u00A0€", cur(1500)
        assert_equal "-73.20\u00A0€", cur(-73.2)
        assert_equal "0.00\u00A0€", cur(0)
        assert_equal "748\u00A0€", cur(748, precision: 0)
      end
    end
  end

  test "cur formats EUR as prefix with Dutch negative sign in nl" do
    org(currency_code: "EUR")

    I18n.with_locale(:nl) do
      assert_equal "€\u00A0748.00", cur(748)
      assert_equal "€\u00A01'500.00", cur(1500)
      assert_equal "€\u00A0-73.20", cur(-73.2)
      assert_equal "€\u00A00.00", cur(0)
    end
  end

  test "cur formats EUR as prefix with leading minus in en" do
    org(currency_code: "EUR")

    I18n.with_locale(:en) do
      assert_equal "€\u00A0748.00", cur(748)
      assert_equal "€\u00A01'500.00", cur(1500)
      assert_equal "-€\u00A073.20", cur(-73.2)
      assert_equal "€\u00A00.00", cur(0)
    end
  end

  test "cur omits unit when unit is false or nil" do
    org(currency_code: "EUR")

    I18n.with_locale(:de) do
      assert_equal "748.00", cur(748, unit: false)
      assert_equal "-73.20", cur(-73.2, unit: false)
      assert_equal "748.00", cur(748, unit: nil)
    end
  end

  test "cur forces prefix placement when unit is :prefix" do
    org(currency_code: "EUR")

    %i[de fr it nl].each do |locale|
      I18n.with_locale(locale) do
        assert_equal "€\u00A0138'955.60", cur(138_955.6, unit: :prefix)
        assert_equal "€\u00A0-73.20", cur(-73.2, unit: :prefix)
      end
    end

    I18n.with_locale(:en) do
      assert_equal "€\u00A0138'955.60", cur(138_955.6, unit: :prefix)
      assert_equal "-€\u00A073.20", cur(-73.2, unit: :prefix)
    end
  end

  test "ccur uses the object currency_code rather than Current.org.currency_code" do
    record = Struct.new(:amount, :currency_code).new(73.2, "EUR")

    I18n.with_locale(:de) do
      assert_equal "73.20\u00A0€", ccur(record, :amount)
    end

    rad_record = Struct.new(:amount, :currency_code).new(-73.2, "RAD")
    org(currency_code: "EUR")

    I18n.with_locale(:de) do
      assert_equal "RAD\u00A0-73.20", ccur(rad_record, :amount)
    end
  end

  test "cur_range places currency unit according to currency and locale" do
    I18n.with_locale(:de) do
      assert_equal "CHF\u00A0748.00-1'500.00", cur_range(748, 1500)
      assert_equal "CHF\u00A0748-1'500", cur_range("748", "1'500")
    end

    org(currency_code: "EUR")

    %i[de fr it].each do |locale|
      I18n.with_locale(locale) do
        assert_equal "748.00-1'500.00\u00A0€", cur_range(748, 1500)
        assert_equal "748-1'500\u00A0€", cur_range("748", "1'500")
        assert_equal "€\u00A0748.00-1'500.00", cur_range(748, 1500, unit: :prefix)
        assert_equal "748.00-1'500.00", cur_range(748, 1500, unit: false)
      end
    end

    %i[nl en].each do |locale|
      I18n.with_locale(locale) do
        assert_equal "€\u00A0748.00-1'500.00", cur_range(748, 1500)
      end
    end
  end

  test "shop_unit_price follows currency placement" do
    variant = Struct.new(:unit).new("kg")
    org(currency_code: "EUR")

    I18n.with_locale(:de) do
      assert_equal "4.50\u00A0€/kg", shop_unit_price(4.5, variant)
    end

    I18n.with_locale(:nl) do
      assert_equal "€\u00A04.50/kg", shop_unit_price(4.5, variant)
    end
  end
end
