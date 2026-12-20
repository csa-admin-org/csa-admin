# frozen_string_literal: true

# Be sure to restart your server when you modify this file.

# Define an application-wide content security policy.
# See the Securing Rails Applications Guide for more information:
# https://guides.rubyonrails.org/security.html#content-security-policy-header

cap_api_url = Rails.app.creds.option(:cap_api_url, default: "https://cap.csa-admin.org").delete_suffix("/")

Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self, :https, :unsafe_inline, :blob
    policy.font_src    :self, :https, :data
    img_src = [ :self, :https, :data, :blob, "https://csa-admin-storage.ffdfd84ded457e75852ca37f08621d87.r2.cloudflarestorage.com" ]
    img_src << :http if Rails.env.local?
    policy.img_src(*img_src)
    policy.object_src  :none
    policy.script_src  :self, :https, :unsafe_inline, :unsafe_eval, :blob
    policy.style_src   :self, :https, :unsafe_inline
    policy.frame_src   :self, "*.youtube.com", "*.vimeo.com"
    policy.worker_src  :self, :blob
    policy.connect_src :self, cap_api_url, "https://appsignal-endpoint.net", "https://csa-admin-storage.ffdfd84ded457e75852ca37f08621d87.r2.cloudflarestorage.com", "https://tiles.openfreemap.org"
  end
end
