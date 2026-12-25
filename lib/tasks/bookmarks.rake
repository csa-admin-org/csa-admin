# frozen_string_literal: true

require "erb"
require "uri"
require "ostruct"

desc "Generate HTML bookmarks file for all tenants using ERB template"
task bookmarks: :environment do
  Tenant.require_match!

  file_path = Rails.app.creds.option(:bookmarks_path, default: Rails.root.join("tmp", "bookmarks.html"))
  template_path = Rails.root.join("lib", "templates", "bookmarks.html.erb")
  template = File.read(template_path)

  # Dev links follow this checkout's proxy URL (DEV_ORIGIN, or WEB_URL from mise),
  # else plain localhost on the dev port.
  dev_origin = ENV["DEV_ORIGIN"].presence || ENV["WEB_URL"].presence
  dev_origin = URI(dev_origin) if dev_origin
  dev_url = lambda do |url|
    if dev_origin
      port = ":#{dev_origin.port}" unless dev_origin.port == dev_origin.default_port
      url.sub(/\Ahttps/, dev_origin.scheme).sub(/\.[a-z]+\z/, ".#{dev_origin.host}#{port}")
    else
      url.sub(/\Ahttps/, "http").sub(/\.[a-z]+\z/, ".localhost:#{ENV.fetch("PORT", "3000")}")
    end
  end

  @organizations = []
  Tenant.switch_each do |tenant|
    @organizations << OpenStruct.new(
      name: Current.org.name,
      tenant: tenant,
      production_admin_url: Current.org.admin_url(mc_login: true),
      production_members_url: Current.org.members_url + "/new",
      development_admin_url: dev_url.call(Current.org.admin_url),
      development_members_url: dev_url.call(Current.org.members_url) + "/new")
  end

  html = ERB.new(template).result(binding)

  File.write(file_path, html)
  puts "Bookmarks file generated at: #{file_path}"
end
