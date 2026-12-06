# frozen_string_literal: true

class EmailSuppressionsController < ApplicationController
  before_action :authenticate_admin!

  def destroy
    suppression = EmailSuppression.find(params[:id])
    unless Ability.new(current_admin).can?(:destroy, suppression)
      return redirect_back fallback_location: root_path,
        alert: t("active_admin.access_denied.message")
    end

    suppression.unsuppress!

    redirect_back fallback_location: root_path
  end
end
