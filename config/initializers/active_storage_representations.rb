# frozen_string_literal: true

# Variant generation raises CSAAdmin::UnprocessableUpload when a blob is labeled
# as an image but the bytes are not a format libvips can load (AppSignal #458).
%i[
  active_storage_representations_redirect_controller
  active_storage_representations_proxy_controller
].each do |hook|
  ActiveSupport.on_load(hook) do
    rescue_from(CSAAdmin::UnprocessableUpload) { head :not_found }
  end
end
