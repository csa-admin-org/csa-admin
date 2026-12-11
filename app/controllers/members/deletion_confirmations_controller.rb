# frozen_string_literal: true

class Members::DeletionConfirmationsController < Members::BaseController
  before_action :ensure_discardable!, only: :create

  def new
  end

  def create
    if DeletionCode.verify(current_session, params[:code])
      current_member.discard!
      delete_session_cookie

      redirect_to members_public_page_path("goodbye")
    else
      current_session.touch(:updated_at)
      @invalid_code = t(".flash.invalid_code")
      render :new, status: :unprocessable_entity
    end
  end

  private

  def ensure_discardable!
    unless current_member.can_discard?
      redirect_to new_members_account_deletion_request_path, alert: t("members.deletion_requests.new.not_eligible")
    end
  end
end
