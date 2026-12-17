# frozen_string_literal: true

class Members::AbsencesController < Members::BaseController
  include AbsencesHelper

  before_action :ensure_absence_access

  def index
    min = Absence.earliest_start_on
    @absence = Absence.new(
      started_on: min,
      ended_on: (min + 1.day).end_of_week)
  end

  def create
    @absence = current_member.absences.new(protected_params)
    @absence.session_id = current_session&.id

    if @absence.save
      flash[:notice] = t(".flash.notice")
      redirect_to members_absences_path
    else
      render :index, status: :unprocessable_entity
    end
  end

  def destroy
    absence = current_member.absences.present_or_future.find(params[:id])
    raise ActiveRecord::RecordNotFound unless absence.can_destroy?

    absence.destroy
    redirect_to members_absences_path, status: :see_other
  end

  private

  def protected_params
    params.require(:absence).permit(:started_on, :ended_on, :note)
  end

  def ensure_absence_access
    redirect_to members_member_path unless display_absence?
  end
end
