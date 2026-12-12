# frozen_string_literal: true

ActiveAdmin.register Absence do
  menu parent: :other, priority: 1

  breadcrumb do
    if params[:action] == "new"
      [ link_to(Absence.model_name.human(count: 2), absences_path) ]
    elsif params["action"] != "index"
      links = [
        link_to(Member.model_name.human(count: 2), members_path),
        auto_link(resource.member),
        link_to(
          Absence.model_name.human(count: 2),
          absences_path(q: { member_id_eq: resource.member_id }, scope: :all))
      ]
      if params["action"].in? %W[edit]
        links << auto_link(resource)
      end
      links
    end
  end

  scope :all, default: true
  scope :past, group: :period
  scope :current, group: :period
  scope :future, group: :period

  filter :during_year,
    as: :select,
    collection: -> { fiscal_years_collection }
  filter :including_date,
    as: :select,
    collection: -> {
      absence_ids = @collection_before_scope.distinct.pluck(:id)
      delivery_ids = Basket.where(absence_id: absence_ids).distinct.pluck(:delivery_id)
      Delivery.where(id: delivery_ids).reorder(date: :desc).map { |d|
        [ d.to_label, d.date ]
      }
    },
    label: -> { Delivery.model_name.human }
  filter :member,
    as: :select,
    collection: -> { members_collection(collection) },
    input_html: -> { searchable_select_input_html }
  filter :with_note, as: :boolean

  includes :member, :session, { baskets: :membership }
  index download_links: [ :csv, :xlsx ] do
    column :id, class: "col-secondary"
    column :member, ->(absence) {
      with_note_icon absence.note, reply: absence.note_reply_args do
        link_with_session absence.member, absence.session
      end
    }, sortable: "members.name"
    column :period, ->(absence) {
      created_at = content_tag(
        :span,
        class: "period-created-at cluster is-end is-snug text-sm is-muted",
        title: Absence.human_attribute_name(:created_at)) do
        safe_join([
          icon("clock-plus", class: "icon-3"),
          l(absence.created_at, format: :short)
        ])
      end
      safe_join([ display_period(absence.date_range, format: :short), created_at ])
    }, sortable: :started_on, class: "text-right is-nowrap"
    column :deliveries, ->(absence) {
      absence.baskets.size
    }, class: "text-right"
    column :memberships, ->(absence) {
      absence.baskets.map(&:membership).uniq.map { |m| auto_link m, m.id }.join(", ").html_safe
    }, class: "text-right col-secondary"
    actions class: "col-secondary"
  end

  csv do
    column(:id)
    column(:member_id) { |a| a.member&.display_id }
    column(:name) { |a| a.member.name }
    column(:created_by) { |a| a.created_by&.name }
    column(:created_at)
    column(:started_on)
    column(:ended_on)
    column(:note)
  end

  sidebar_handbook_link("absence")

  show do |absence|
    columns do
      column do
        panel Basket.model_name.human(count: 2), icon: "shopping-bag", count: absence.baskets.count do
          table_for absence.baskets.includes(:membership, :delivery), class: "table-auto" do
            column(:delivery) { |b| auto_link b.delivery }
            column(:membership, class: "text-right") { |b|
              auto_link b.membership, b.membership.id, data: { "table-row-action": "show" }
            }
          end
        end
        if absence.note?
          panel Absence.human_attribute_name(:note), icon: "message-square-text" do
            note_panel absence.note, reply: absence.note_reply_args
          end
        end
      end
      column do
        panel t(".details"), icon: "notebook-text" do
          attributes_table do
            row :id
            row :member
            if creator = absence.created_by
              row(:created_by) { absence_creator(creator) }
            end
            row(:created_at) { l absence.created_at, format: :medium }
            row(:email_session) { absence.session&.email }
            row(:started_on) { l absence.started_on, format: :long }
            row(:ended_on) { l absence.ended_on, format: :long }
          end
        end
        render "active_admin/mail_deliveries/panel", mailable: absence
        active_admin_comments_for(absence)
      end
    end
  end

  form do |f|
    f.inputs t(".details"), icon: "notebook-text" do
      f.input :member,
        collection: members_collection(Membership.all, featured: Absence.all),
        prompt: true,
        input_html: searchable_select_input_html(disabled: f.object.persisted?)
      div class: "single-line" do
        locked_start = f.object.started_on_locked?
        f.input :started_on, as: :date_picker, input_html: {
          disabled: locked_start,
          min: (Current.fy_range.min unless locked_start)
        }.compact
        f.input :ended_on, as: :date_picker, input_html: {
          min: locked_start ? Current.fy_range.min - 1.day : Current.fy_range.min
        }
      end
      if f.object.persisted?
        f.input :note, as: :text, input_html: { rows: 4 }
      else
        f.input :comment, as: :text, input_html: { rows: 4 }
      end
    end
    f.actions
  end

  permit_params(*%i[member_id started_on ended_on note comment])

  before_build do |absence|
    absence.started_on ||= Date.current.next_week
    absence.ended_on ||= Date.current.next_week.end_of_week
    absence.member_id ||= smart_referer(:member_id)
    absence.session ||= Current.session
    absence.admin = current_admin
  end

  before_update do |absence|
    absence.admin = current_admin
  end

  after_create do |absence|
    if absence.persisted? && absence.comment.present?
      ActiveAdmin::Comment.create!(
        resource: absence,
        body: absence.comment,
        author: current_admin,
        namespace: "root")
    end
  end

  controller do
    include TranslatedCSVFilename
    include ApplicationHelper
    include UncachedSendData

    def index
      super do |format|
        format.xlsx do
          xlsx = XLSX::Absence.new(collection)
          send_data xlsx.data,
            content_type: xlsx.content_type,
            filename: xlsx.filename
        end
      end
    end

    def apply_pagination(chain)
      return chain if params["format"] == "xlsx"

      super
    end

    def apply_sorting(chain)
      super(chain).joins(:member).merge(Member.order_by_name)
    end
  end

  order_by("members.name") do |clause|
    Member
      .order_by_name(clause.order)
      .order_values
      .join(" ")
  end

  config.sort_order = "started_on_desc"
end
