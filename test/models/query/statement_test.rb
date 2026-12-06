# frozen_string_literal: true

require "test_helper"

class Query::StatementTest < ActiveSupport::TestCase
  test "accepts select" do
    assert_equal "select", Query::Statement.new("SELECT id FROM members").tap(&:validate!).head
  end

  test "accepts with" do
    sql = "WITH x AS (SELECT 1 AS n) SELECT n FROM x"
    assert_equal "with", Query::Statement.new(sql).tap(&:validate!).head
  end

  test "rejects insert" do
    error = assert_raises(Query::Error) { Query::Statement.new("INSERT INTO members (name) VALUES ('x')").validate! }
    assert_match(/forbidden/, error.message)
  end

  test "rejects attach" do
    error = assert_raises(Query::Error) { Query::Statement.new("ATTACH 'other.sqlite3' AS o").validate! }
    assert_match(/forbidden attach/, error.message)
  end

  test "rejects pragma" do
    error = assert_raises(Query::Error) { Query::Statement.new("PRAGMA table_info(members)").validate! }
    assert_match(/forbidden pragma/, error.message)
  end

  test "rejects stacked statements" do
    error = assert_raises(Query::Error) { Query::Statement.new("SELECT 1; SELECT 2").validate! }
    assert_equal "multiple statements", error.message
  end

  test "rejects stacked after comments" do
    error = assert_raises(Query::Error) { Query::Statement.new("SELECT 1; -- ok\nATTACH 'x'").validate! }
    assert_equal "multiple statements", error.message
  end

  test "allows semicolon inside string" do
    assert Query::Statement.new("SELECT 'a;b' AS x").validate!
  end

  test "rejects empty" do
    error = assert_raises(Query::Error) { Query::Statement.new("  -- only comment").validate! }
    assert_equal "empty query", error.message
  end

  test "rejects explain as sql head" do
    error = assert_raises(Query::Error) { Query::Statement.new("EXPLAIN SELECT 1").validate! }
    assert_match(/forbidden explain/, error.message)
  end

  test "allows created_at column names" do
    assert Query::Statement.new("SELECT id, created_at, updated_at FROM members").validate!
  end

  test "allows trailing semicolon" do
    assert Query::Statement.new("SELECT 1;").validate!
  end

  test "allows replace function" do
    assert Query::Statement.new("SELECT REPLACE(email, '@', '') FROM members").validate!
  end

  test "rejects replace into" do
    error = assert_raises(Query::Error) { Query::Statement.new("REPLACE INTO members (name) VALUES ('x')").validate! }
    assert_match(/forbidden/, error.message)
  end

  test "allows verb inside a string" do
    assert Query::Statement.new("SELECT note FROM members WHERE note LIKE '%delete%'").validate!
  end

  test "strips comments inside strings as content not comments" do
    assert Query::Statement.new("SELECT '-- not a comment' AS x").validate!
  end

  test "strips block comments while preserving token boundaries" do
    statement = Query::Statement.new("/* lead */ SELECT/*mid*/id FROM members /* trail */").validate!
    assert_equal "select", statement.head
    assert_equal "SELECT id FROM members", statement.stripped.squish

    unterminated = Query::Statement.new("SELECT 1 /* unterminated").validate!
    assert_equal "SELECT 1", unterminated.stripped

    assert Query::Statement.new("SELECT /* ; */ 1").validate!
  end

  test "handles line comments before and after query" do
    statement = Query::Statement.new("-- leading\nSELECT 1 -- trailing").validate!
    assert_equal "select", statement.head
    assert_equal "SELECT 1", statement.stripped
  end

  test "handles doubled single quotes inside string literals" do
    assert Query::Statement.new("SELECT 'it''s; DELETE FROM members' AS x").validate!
    assert Query::Statement.new("SELECT 'a''' AS x").validate!

    error = assert_raises(Query::Error) do
      Query::Statement.new("SELECT 'a'''; DELETE FROM members").validate!
    end
    assert_equal "multiple statements", error.message
  end

  test "allows forbidden keywords inside quoted identifiers" do
    assert Query::Statement.new('SELECT "delete", "update""col" FROM members').validate!
    assert Query::Statement.new("SELECT `insert`, `create``col` FROM members").validate!
    assert Query::Statement.new("SELECT [drop], [pragma] FROM members").validate!
  end

  test "rejects writable CTEs" do
    [
      "WITH x AS (SELECT 1) DELETE FROM members",
      "WITH x AS (SELECT 1) INSERT INTO members (name) VALUES ('x')",
      "WITH x AS (SELECT 1) UPDATE members SET name = 'x'",
      "WITH x AS (SELECT 1) REPLACE INTO members (id, name) VALUES (1, 'x')"
    ].each do |sql|
      error = assert_raises(Query::Error) { Query::Statement.new(sql).validate! }
      assert_match(/forbidden/, error.message)
    end
  end

  test "rejects writes hidden after comments or inline block comments" do
    [
      "-- SELECT 1\nDELETE FROM members",
      "/* SELECT 1 */ UPDATE members SET name = 'x'",
      "WITH x AS (SELECT 1) DELETE/*bypass*/FROM members"
    ].each do |sql|
      error = assert_raises(Query::Error) { Query::Statement.new(sql).validate! }
      assert_match(/forbidden/, error.message)
    end
  end
end
