# frozen_string_literal: true

require "test_helper"

class UpdateTest < ActiveSupport::TestCase
  test "name does not include locale" do
    updates = Update.all
    assert_not_includes updates.first.name, ".#{I18n.locale}"
  end

  test "all instantiates fresh updates from cached metadata" do
    first_update = Update.all.first
    second_update = Update.all.first

    assert_equal first_update.name, second_update.name
    assert_not_same first_update, second_update
  end

  test "unread_count" do
    updates = Update.all

    admin = Admin.new(latest_update_read: nil)
    assert_equal updates.size, Update.unread_count(admin)

    admin.latest_update_read = updates.first(2).last.name
    assert_equal 1, Update.unread_count(admin)
  end

  test "mark_as_read!" do
    updates = Update.all
    admin = admins(:ultra)
    admin.update!(latest_update_read: nil)

    assert_changes -> { admin.reload.latest_update_read }, from: nil, to: updates.first.name do
      Update.mark_as_read!(admin)
    end
  end

  test "body demotes markdown headings so updates do not emit h1" do
    body = Update.all.first.body(binding)

    assert_not_includes body, "<h1"
    assert_includes body, "<h2"
  end

  test "years returns distinct published years newest first" do
    years = Update.years

    assert_equal years.uniq, years
    assert_equal years.sort.reverse, years
    assert_includes years, 2026
    assert_includes years, 2025
    assert_includes years, 2024
  end

  test "for_year returns updates for that calendar year newest first" do
    expected_2026 = Update.all.select { |u| u.date.year == 2026 }
    updates_2026 = Update.for_year(2026)

    assert_not_empty updates_2026
    assert_equal expected_2026.map(&:name), updates_2026.map(&:name)
    assert_equal updates_2026.map { |u| [ u.date, u.name ] }.sort.reverse,
      updates_2026.map { |u| [ u.date, u.name ] }
    assert_equal updates_2026.map(&:name), Update.for_year("2026").map(&:name)
    assert_empty Update.for_year(1999)
    assert_empty Update.for_year("invalid")
    assert_empty Update.for_year(nil)
  end

  test "unread_names returns the names of unread updates" do
    updates = Update.all
    admin = Admin.new(latest_update_read: updates[2].name)

    assert_equal Set[updates[0].name, updates[1].name], Update.unread_names(admin)
  end
end
