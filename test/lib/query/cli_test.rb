# frozen_string_literal: true

require "test_helper"
require "query/cli"

class Query::CLITest < ActiveSupport::TestCase
  class FakeClient
    attr_reader :gets, :posts

    def initialize(body = { "ok" => true })
      @body = body
      @gets = []
      @posts = []
    end

    def get(path, params = {})
      @gets << [ path, params ]
      @body
    end

    def post(path, params = {})
      @posts << [ path, params ]
      @body
    end

    def download(path)
      @gets << [ path, {} ]
      "%PDF-1.4"
    end
  end

  test "catalog hits GET /" do
    client = FakeClient.new("routes" => [])
    out = StringIO.new

    Query::CLI.new([ "/" ], client: client, out: out).run

    assert_equal [ [ "/", {} ] ], client.gets
    assert_includes out.string, "routes"
  end

  test "organizations get query params" do
    client = FakeClient.new
    Query::CLI.new(
      [ "/organizations", "--attributes", "features", "--absences_included_mode", "provisional_absence" ],
      client: client,
      out: StringIO.new).run

    assert_equal [ [ "/organizations", {
      "attributes" => "features",
      "absences_included_mode" => "provisional_absence"
    } ] ], client.gets
  end

  test "sql posts body" do
    client = FakeClient.new
    Query::CLI.new(
      [ "/acme/sql", "--sql", "SELECT 1" ],
      client: client,
      out: StringIO.new).run

    assert_equal [ [ "/acme/sql", { "sql" => "SELECT 1" } ] ], client.posts
  end

  test "sql refuses SELECT * on PII tables unless --allow-pii is passed" do
    client = FakeClient.new
    error = assert_raises(Query::CLI::Error) {
      Query::CLI.new(
        [ "/acme/sql", "--sql", "SELECT * FROM members LIMIT 1" ],
        client: client,
        out: StringIO.new).run
    }

    assert_includes error.message, "Refusing SELECT * on PII table members"
    assert_empty client.posts

    Query::CLI.new(
      [ "/acme/sql", "--sql", "SELECT * FROM members LIMIT 1", "--allow-pii" ],
      client: client,
      out: StringIO.new).run

    assert_equal [ [ "/acme/sql", { "sql" => "SELECT * FROM members LIMIT 1" } ] ], client.posts
  end

  test "explain allows SELECT * on PII tables" do
    client = FakeClient.new
    Query::CLI.new(
      [ "/acme/explain", "--sql", "SELECT * FROM members WHERE id = 1" ],
      client: client,
      out: StringIO.new).run

    assert_equal [ [ "/acme/explain", { "sql" => "SELECT * FROM members WHERE id = 1" } ] ], client.posts
  end

  test "explain posts" do
    client = FakeClient.new
    Query::CLI.new(
      [ "/acme/explain", "--sql", "SELECT 1" ],
      client: client,
      out: StringIO.new).run

    assert_equal [ [ "/acme/explain", { "sql" => "SELECT 1" } ] ], client.posts
  end

  test "tickets search posts" do
    client = FakeClient.new
    Query::CLI.new(
      [ "/tickets/search", "--q", "absences", "--per", "20" ],
      client: client,
      out: StringIO.new).run

    assert_equal [ [ "/tickets/search", { "q" => "absences", "per" => "20" } ] ], client.posts
  end

  test "tickets search posts tenant filter" do
    client = FakeClient.new
    Query::CLI.new(
      [ "/tickets/search", "--q", "EBICS", "--tenant", "acme,beta" ],
      client: client,
      out: StringIO.new).run

    assert_equal [
      [ "/tickets/search", { "q" => "EBICS", "tenant" => "acme,beta" } ]
    ], client.posts
  end

  test "blob writes raw bytes" do
    client = FakeClient.new
    out = StringIO.new

    Query::CLI.new([ "/acme/blobs/42" ], client: client, out: out).run

    assert_equal [ [ "/acme/blobs/42", {} ] ], client.gets
    assert_equal "%PDF-1.4", out.string
  end

  test "path is required" do
    error = assert_raises(Query::CLI::Error) {
      Query::CLI.new([ "schema" ], client: FakeClient.new, out: StringIO.new).run
    }
    assert_equal Query::CLI::USAGE, error.message
  end

  test "-h prints the configured host without a client" do
    out = StringIO.new
    with_env("CSA_ADMIN_API_URL" => "https://query.csa-admin.test", "CSA_ADMIN_API_TOKEN" => nil) do
      Query::CLI.new([ "-h" ], out: out).run
    end

    assert_includes out.string, "https://query.csa-admin.test"
    assert_includes out.string, "Auth: CSA_ADMIN_API_TOKEN (missing)"
    assert_includes out.string, "bin/query /organizations"
    assert_includes out.string, "bin/query /tickets/search"
    assert_includes out.string, "bin/query /acme/sql"
  end

  test "no args prints help" do
    out = StringIO.new
    with_env("CSA_ADMIN_API_URL" => Query::Client::DEFAULT_URL) do
      Query::CLI.new([], out: out).run
    end

    assert_includes out.string, Query::Client::DEFAULT_URL
    assert_includes out.string, "Fleet"
  end
end
