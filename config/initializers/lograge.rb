# frozen_string_literal: true

Rails.application.configure do
  config.lograge.enabled = true

  if Rails.env.production?
    logger = Appsignal::Logger.new(
      "rails",
      format: Appsignal::Logger::LOGFMT
    )
    logger.broadcast_to(Logger.new(STDOUT))
    config.lograge.logger = logger
  end

  config.lograge.custom_payload do |controller|
    payload = {
      host: controller.request.host
    }
    payload[:tenant] = Tenant.current if Tenant.inside?
    if controller.respond_to?(:current_admin, true) && controller.send(:current_admin)
      payload[:admin_id] = controller.send(:current_admin)&.id
    end
    if controller.respond_to?(:current_member, true) && controller.send(:current_member)
      payload[:member_id] = controller.send(:current_member)&.id
    end
    if controller.respond_to?(:query_token, true) && controller.send(:query_token)
      payload[:query_token] = controller.send(:query_token).name
    end
    payload
  end

  config.lograge.custom_options = lambda do |event|
    options = {}
    options[:tenant] = Tenant.current if Tenant.inside?
    options[:params] = event.payload[:params].except(:controller, :action, :format, :id)
    # Merged after lograge's own path. custom_payload does not set path, so this
    # replaces the logged path. Strip the query string the way lograge does;
    # assigning payload[:path] raw would put it back.
    path = event.payload[:path].to_s
    path = path[0, path.index("?") || path.length]
    options[:path] = path
      .gsub(%r{/sessions/[^/?]+}, "/sessions/[FILTERED]")
      .gsub(%r{/newsletters/(un)?subscribe/[^/?]+}, "/newsletters/\\1subscribe/[FILTERED]")
    options
  end

  config.lograge.ignore_actions = [ "Rails::HealthController#show" ]
end

# Lograge.setup constantizes base_controller_class from after_initialize,
# before Rails.application.initialized?. Extend each base when it loads instead.
# ActiveAdmin::BaseController inherits from ActionController::Base.
module LogrageDeferControllerPayload
  def setup_custom_payload
    return unless lograge_config.custom_payload_method.respond_to?(:call)

    ActiveSupport.on_load(:action_controller_base) { Lograge.extend_base_class(self) }
    ActiveSupport.on_load(:action_controller_api) { Lograge.extend_base_class(self) }
  end
end
Lograge.singleton_class.prepend(LogrageDeferControllerPayload)
