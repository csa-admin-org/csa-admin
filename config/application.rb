# frozen_string_literal: true

require_relative "boot"

# Action Cable is unused: there are no channels and no client. Loading the
# engine makes Lograge and AppSignal require ActionCable::Channel::Base while
# the application is still booting. Production rake leaves eager_load off, so
# Rails warns that the framework was loaded before initialization.
require "rails"
%w[
  active_record/railtie
  active_storage/engine
  action_controller/railtie
  action_view/railtie
  action_mailer/railtie
  active_job/railtie
  action_mailbox/engine
  action_text/engine
  rails/test_unit/railtie
].each { |railtie| require railtie }

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module CSAAdmin
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    # Tracking rails/rails main (8.2.0.alpha) until 8.2 ships.
    config.load_defaults 8.2

    # 8.2 default. HTML compiles through Herb; every other format stays Erubi.
    # `bin/rails herb:check` is the compile gate. Unrendered gem templates
    # that Herb cannot compile are skipped in config/initializers/herb_check.rb.
    config.action_view.erb_implementation = :herb

    # 8.2's :json refuses Marshal. Action Text stores attachment SGIDs in the
    # HTML body, signed with whatever serializer was current when the text was
    # saved. Those still include Marshal. New messages stay JSON.
    config.active_support.message_serializer = :json_allow_marshal

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    # query: Net::HTTP CLI under lib/query/{client,cli}.rb. Query already
    # lives in app/models/query/; autoloading both would clash.
    config.autoload_lib(ignore: %w[assets tasks query])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    config.time_zone = "Europe/Zurich"

    config.i18n.available_locales = %w[en fr de it nl]
    config.i18n.default_locale = :en
    config.i18n.fallbacks = true

    # :time must not be included here because of the tod gem
    # https://github.com/JackC/tod#activemodel-serializable-attribute-support
    config.active_record.time_zone_aware_types = [ :datetime ]

    config.action_mailer.preview_paths << "#{Rails.root}/app/mailer_previews"

    # https://github.com/heartcombo/responders?tab=readme-ov-file#configuring-error-and-redirect-statuses
    config.responders.error_status = :unprocessable_entity
    config.responders.redirect_status = :see_other

    # Conflicting Client-IP / X-Forwarded-For is a malformed client request.
    # RemoteIp raises lazily from request.remote_ip (not in the middleware),
    # so ShowExceptions can map it. Keep ip_spoofing_check on.
    config.action_dispatch.rescue_responses.merge!(
      "ActionDispatch::RemoteIp::IpSpoofAttackError" => :bad_request
    )

    # After Lexxy writes its render list. See config/initializers/action_text.rb.
    initializer "action_text.sanitizer", after: "lexxy.sanitization" do |app|
      app.config.after_initialize { ActionTextHighlightColors.install }
    end

    config.active_storage.variant_processor = ActiveStorage::HotCell::Client::Transformers::Image::Vips
    config.active_storage.analyzers = [ ActiveStorage::HotCell::Client::Analyzers::Image::Vips ]
    config.active_storage.previewers = []
  end
end
