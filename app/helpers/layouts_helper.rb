# frozen_string_literal: true

module LayoutsHelper
  def nav_class(controller)
    "active" if params[:controller].include? "members/#{controller}"
  end

  def account_nav?
    params[:controller].in?(%w[
      members/accounts
      members/deletion_requests
      members/deletion_confirmations
    ])
  end

  def nav_current(active)
    "page" if active
  end
end
