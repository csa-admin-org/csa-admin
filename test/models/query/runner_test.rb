# frozen_string_literal: true

require "test_helper"

class Query::RunnerTest < ActiveSupport::TestCase
  test "selects rows with envelope" do
    result = Query::Runner.sql("SELECT id, name FROM members WHERE id = #{members(:john).id}")

    assert_equal [ "id", "name" ], result[:columns]
    assert_equal 1, result[:rows].length
    assert_equal members(:john).id, result[:rows].first.first
    refute result[:meta][:has_more]
    assert_match(/LIMIT 101/, result[:meta][:sql])
  end

  test "paginates with has_more" do
    result = Query::Runner.sql("SELECT id FROM members ORDER BY id", per: 1)

    assert_equal 1, result[:rows].length
    assert result[:meta][:has_more]
    assert_equal 1, result[:meta][:per_page]
  end

  test "caps per at 500" do
    result = Query::Runner.sql("SELECT id FROM members", per: 999)

    assert_equal 500, result[:meta][:per_page]
    assert_match(/LIMIT 501/, result[:meta][:sql])
  end

  test "rejects writes" do
    error = assert_raises(Query::Error) { Query::Runner.sql("INSERT INTO members (name) VALUES ('x')") }
    assert_match(/forbidden/, error.message)
  end

  test "group by state is not interrupted" do
    result = Query::Runner.sql("SELECT state, COUNT(*) FROM members GROUP BY state")

    assert_includes result[:columns], "state"
    assert result[:rows].any?
  end

  test "count of inactive members is not interrupted" do
    result = Query::Runner.sql("SELECT COUNT(*) FROM members WHERE state = 'inactive'")

    assert_equal 1, result[:rows].length
    assert result[:rows].first.first >= 1
  end

  test "recursive cte past 2000 opcodes is not interrupted" do
    result = Query::Runner.sql(<<~SQL)
      WITH RECURSIVE t(n) AS (
        SELECT 1
        UNION ALL
        SELECT n + 1 FROM t WHERE n < 5000
      )
      SELECT COUNT(*) FROM t
    SQL

    assert_equal 5000, result[:rows].first.first
  end

  test "explain query plan returns plan rows" do
    result = Query::Runner.explain("SELECT id FROM members WHERE id = 1")

    assert_includes result[:columns], "detail"
    assert result[:rows].any?
    refute_includes result[:columns], "opcode"
  end

  test "schema omits sqlite internals" do
    list = Query::Runner.schema
    names = list[:rows].flatten
    refute names.any? { |name| name.start_with?("sqlite_", "_litestream_") }
    assert_includes names, "sessions"

    org = Query::Runner.schema("organizations")
    column_names = org[:columns].map { |col| col[:name] }
    assert_includes column_names, "api_token"
    assert_includes column_names, "name"
  end

  test "schema of sqlite_master is not_found" do
    error = assert_raises(Query::Error) { Query::Runner.schema("sqlite_master") }
    assert_equal "not_found", error.message
  end

  test "models include sessions" do
    names = Query::Runner.models.map { |row| row[:table_name] }
    assert_includes names, "sessions"
    assert_includes names, "members"
  end

  test "enforces PRAGMA query_only = ON during execution" do
    runner = Query::Runner.new("SELECT 1", page: 1, per: 100)
    connection = ActiveRecord::Base.lease_connection

    runner.send(:with_readonly) do
      assert_equal 1, connection.select_value("PRAGMA query_only")
      assert_raises(ActiveRecord::ReadOnlyError) do
        connection.execute("UPDATE members SET name = 'hacked' WHERE id = #{members(:john).id}")
      end
      assert_raises(SQLite3::ReadOnlyException) do
        connection.raw_connection.execute("UPDATE members SET name = 'hacked' WHERE id = #{members(:john).id}")
      end
    end

    assert_equal 0, connection.select_value("PRAGMA query_only")
  end

  test "restores PRAGMA query_only = OFF even when query raises an error" do
    error = assert_raises(Query::Error) { Query::Runner.sql("SELECT * FROM nonexistent_table") }
    assert_match(/no such table/, error.message)

    assert_equal 0, ActiveRecord::Base.lease_connection.select_value("PRAGMA query_only")
    assert members(:john).update!(note: "writable after query error")
  end

  test "paginates page > 1 without overlapping rows" do
    all_ids = Member.order(:id).pluck(:id)
    assert_operator all_ids.size, :>=, 4

    page1 = Query::Runner.sql("SELECT id FROM members ORDER BY id", page: 1, per: 2)
    page2 = Query::Runner.sql("SELECT id FROM members ORDER BY id", page: 2, per: 2)

    assert_equal 1, page1[:meta][:page]
    assert_equal 2, page2[:meta][:page]
    assert_equal all_ids.first(2), page1[:rows].flatten
    assert_equal all_ids[2, 2], page2[:rows].flatten
    assert_empty(page1[:rows].flatten & page2[:rows].flatten)
  end
end
