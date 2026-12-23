# frozen_string_literal: true

class BillingSnapshotsController < ApplicationController
  before_action :authenticate_admin!

  def show
    @snapshot = Billing::Snapshot.find(params[:id])
    return head :not_found unless @snapshot.file.attached?

    redirect_to url_for(@snapshot.file)
  end
end
