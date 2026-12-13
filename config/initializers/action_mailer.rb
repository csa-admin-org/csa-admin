# frozen_string_literal: true

# ActionMailer::MailDeliveryJob inherits from ActiveJob::Base without loading
# ActionMailer::Base. Trigger :action_mailer on first instantiation if a worker
# or test loads MailDeliveryJob directly while eager_load is off.
ActiveSupport.on_load(:action_mailer) do
  unless ActionMailer::MailDeliveryJob < TenantContext
    ActionMailer::MailDeliveryJob.include TenantContext
    ActionMailer::MailDeliveryJob.retry_on Postmark::TimeoutError
    ActionMailer::MailDeliveryJob.discard_on ActiveJob::DeserializationError::RecordNotFound
  end

  register_interceptor(DemoMailInterceptor)
end

ActiveSupport.on_load(:active_job) do
  singleton_class.prepend(Module.new do
    def inherited(subclass)
      super
      return unless subclass.name == "ActionMailer::MailDeliveryJob"

      subclass.singleton_class.prepend(Module.new do
        def new(...)
          ActionMailer::Base unless self < TenantContext
          super
        end
      end)
    end
  end)
end
