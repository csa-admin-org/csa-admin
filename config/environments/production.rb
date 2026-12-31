# frozen_string_literal: true

require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Kamal injects KAMAL_VERSION into booted web and job containers.
  config.revision = ENV["REVISION"].presence || ENV["KAMAL_VERSION"].presence

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings.
  config.eager_load = true

  # Rails draws routes during boot in production (LazyRouteSet is local-only),
  # and ActiveAdmin.routes loads controllers, models, and Active Storage.
  # Eager-loading rake tasks matches production web/jobs and avoids early-load warnings.
  config.rake_eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache digest stamped assets for far-future expiry.
  # Short cache for others: robots.txt, sitemap.xml, 404.html, etc.
  config.public_file_server.headers = {
    "cache-control" => lambda do |path, _|
      if path.start_with?("/assets/")
        # Files in /assets/ are expected to be fully immutable.
        # If the content change the URL too.
        "public, immutable, max-age=#{1.year.to_i}"
      else
        # For anything else we cache for 1 minute.
        "public, max-age=#{1.minute.to_i}, stale-while-revalidate=#{5.minutes.to_i}"
      end
    end
  }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  config.asset_host = Rails.app.creds.option(:asset_host)

  config.active_storage.service = :tenant_object_store

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = true

  # Skip http-to-https redirect for the default health check endpoint.
  config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")
  config.lograge.enabled = true
  logger = Appsignal::Logger.new("rails", format: Appsignal::Logger::LOGFMT)
  logger.broadcast_to(Logger.new(STDOUT))
  config.lograge.logger = logger
  config.solid_queue.logger = logger

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  config.active_support.deprecation = :notify
  config.active_support.report_deprecations = true

  config.cache_store = :memory_store, {
    namespace: -> { Tenant.current }
  }

  # Replace the default in-process and non-durable queuing backend for Active Job.
  config.active_job.queue_adapter = :solid_queue
  # Use shard instead of database, see config/initializers/solid_queue_shard.rb
  config.solid_queue.connects_to = { shards: { queue: { writing: :queue } } }

  config.action_mailer.raise_delivery_errors = true
  config.action_mailer.delivery_method = :postmark

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Enable DNS rebinding protection and other `Host` header attacks.
  # config.hosts = [
  #   "example.com",     # Allow requests from example.com
  #   /.*\.example\.com/ # Allow requests from subdomains like `www.example.com`
  # ]
  #
  # Skip DNS rebinding protection for the default health check endpoint.
  # config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end
