# frozen_string_literal: true

require "json"
require_relative "client"

module Query
  class CLI
    USAGE = "Usage: bin/query PATH [flags]   or   bin/query -h"
    PII_TABLES = %w[
      admins
      bank_connections
      home_delivery_addresses
      invoices
      members
      payments
      sepa_mandates
      support_messages
    ].freeze
    SELECT_STAR_PATTERN = /\bselect\s+(?:distinct\s+)?(?:[\w"`]+\.)?\*/i
    BOOLEAN_FLAGS = %w[allow_pii].freeze

    def self.start(argv)
      new(argv).run
    rescue Client::Error, Error => e
      warn e.message
      exit 1
    end

    def initialize(argv, client: nil, out: $stdout)
      @argv = argv.dup
      @client = client
      @out = out
    end

    def run
      if help?
        @out.puts help_text
        return
      end

      path = @argv.shift
      raise Error, USAGE unless path&.start_with?("/")

      body = client_params
      allow_pii = body.delete("allow_pii")
      guard_pii_select_star!(path, body["sql"]) unless allow_pii
      if blob?(path)
        @out.binmode if @out.respond_to?(:binmode)
        @out.write(client.download(path))
      else
        result = post?(path) ? client.post(path, body) : client.get(path, body)
        @out.puts JSON.pretty_generate(result)
      end
    end

    private

    class Error < StandardError; end

    def client
      @client ||= Client.new
    end

    def help?
      @argv.empty? || %w[-h --help].include?(@argv.first)
    end

    def api_url
      ENV.fetch("CSA_ADMIN_API_URL", Client::DEFAULT_URL)
    end

    def help_text
      <<~HELP
        Query API
          #{api_url}
          Auth: CSA_ADMIN_API_TOKEN (#{token_state})
          Override host: CSA_ADMIN_API_URL

        #{USAGE}

        Fleet (no /:tenant in the path). Skip demo/custom.
        Optional --tenant SLUG[,SLUG] intersects the token allowlist (query
        string on GET, JSON body on POST). Not a path param.

          bin/query /
          bin/query /organizations --attributes absences_included_mode,features
          bin/query /organizations --absences_included_mode provisional_absence
          bin/query /bank_connections --provider ebics --state ready
          bin/query /tickets/search --q absences --per 20
          bin/query /tickets/search --q EBICS --tenant acme,beta

        One tenant (path /:tenant). Webhook already has the slug.
        Never GET ?sql= / GET ?q=.

          bin/query /acme/schema
          bin/query /acme/schema/invoices
          bin/query /acme/models
          bin/query /acme/sql --sql 'SELECT id, state FROM invoices WHERE id = 310'
          bin/query /acme/explain --sql 'SELECT * FROM baskets WHERE membership_id = 12'
          bin/query /acme/blobs/42 > invoice.pdf

        Flags: --sql --q --tenant --attributes --provider --state --active
               --page --per --allow-pii  (and other GET query / POST JSON keys)
      HELP
    end

    def token_state
      ENV["CSA_ADMIN_API_TOKEN"].to_s.empty? ? "missing" : "set"
    end

    def post?(path)
      path.end_with?("/sql") || path.end_with?("/explain") || path == "/tickets/search"
    end

    def blob?(path)
      path.match?(%r{/blobs/\d+\z})
    end

    def guard_pii_select_star!(path, sql)
      return unless path.end_with?("/sql") && sql.is_a?(String)
      return unless sql.match?(SELECT_STAR_PATTERN)

      table = PII_TABLES.find { |name| sql.match?(/\b(?:from|join)\s+["`]?#{Regexp.escape(name)}["`]?\b/i) }
      return unless table

      raise Error, "Refusing SELECT * on PII table #{table}; select explicit columns or pass --allow-pii"
    end

    def client_params
      params = {}
      until @argv.empty?
        flag = @argv.shift
        raise Error, USAGE unless flag.start_with?("--")

        key = flag.delete_prefix("--").tr("-", "_")
        params[key] = BOOLEAN_FLAGS.include?(key) ? true : @argv.shift
      end
      params.compact
    end
  end
end
