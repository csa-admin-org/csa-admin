# frozen_string_literal: true

module SqlHelper
  SQL_TRANSACTION_RE = /\A(?:BEGIN|COMMIT|SAVEPOINT|RELEASE)/i

  def capture_sql(raw: true, &block)
    queries = []
    callback = ->(*, payload) {
      sql = payload[:sql]
      unless raw
        next if payload[:name] == "SCHEMA" || payload[:cached] || sql.match?(SQL_TRANSACTION_RE)
      end
      queries << sql
    }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record", &block)
    queries
  end

  def collect_sql_queries(&block)
    capture_sql(raw: false, &block)
  end
end
