# frozen_string_literal: true

ActiveAdmin.register Activity do
  menu parent: :activities_human_name, priority: 2
  actions :all, except: [ :show ]

  breadcrumb do
    links = [ activities_human_name ]
    unless params["action"] == "index"
      links << link_to(Activity.model_name.human(count: 2), activities_path)
      if params["action"].in? %W[edit]
        links << resource.name
      end
    end
    links
  end

  scope :all
  scope :coming, group: :period, default: true
  scope :past, group: :period

  filter :during_year,
    as: :select,
    collection: -> { fiscal_years_collection }
  filter :title, as: :select, collection: -> { Activity.select(:titles).distinct.map(&:title).compact.sort }
  filter :place, as: :select, collection: -> { Activity.select(:places).distinct.map(&:place).compact.sort }
  filter :date
  filter :wday, as: :select, collection: -> { wdays_collection }
  filter :month, as: :select, collection: -> { months_collection }
  filter :visible, as: :boolean

  includes :participations
  index do
    column resource_selection_toggle_cell, class: "col-selectable w-px", sortable: false do |a|
      resource_selection_cell(a) if a.can_destroy?
    end
    column :date, ->(a) { l a.date, format: :medium }, sortable: :date, class: "text-right is-nowrap"
    column :period, ->(a) { a.period }, class: "text-right tabular-nums col-secondary"
    column :title, ->(a) { a.title }
    column :place, ->(a) { display_place(a) }, class: "col-secondary"
    column :participants_short, ->(a) {
      text = [ a.participations.sum(&:participants_count), a.participants_limit || "∞" ].join("&nbsp;/&nbsp;").html_safe
      link_to text, activity_participations_path(q: { activity_id_eq: a.id }, scope: :all)
    }, class: "text-right"
    column :visible, ->(a) { aligned_status_tag(a.visible?) }, class: "text-right col-secondary"
    actions
  end

  action_item :activity_presets, only: :index do
    action_link ActivityPreset.model_name.human(count: 2), activity_presets_path, icon: "notepad-text"
  end

  order_by(:date) do |order_clause|
    [ order_clause.to_sql, "activities.start_time #{order_clause.order}" ].join(", ")
  end

  csv do
    column(:date)
    column(:period)
    column(:place)
    column(:place_url)
    column(:title)
    column(:description)
    column(:participants) { |a| a.participations.sum(&:participants_count) }
    column(:participants_limit)
    column(:visible)
  end

  sidebar_handbook_link("activity#activities")

  form do |f|
    render partial: "bulk_dates", locals: { f: f, resource: resource, context: self }

    f.inputs t("formtastic.inputs.period"), icon: "calendar-days" do
      div class: "single-line" do
        f.input :start_time,
          as: :time_picker,
          input_html: { value: f.object.start_time&.strftime("%H:%M") || "08:00" }
        f.input :end_time,
          as: :time_picker,
          input_html: { value: f.object.end_time&.strftime("%H:%M") || "12:00" }
      end
    end
    f.inputs t("formtastic.inputs.place_and_title"), icon: "map", "data-controller" => "preset" do
      if f.object.new_record? && ActivityPreset.any?
        activity_preset_collection = ActivityPreset.all.map { |preset|
          [
            preset.name,
            preset.id,
            {
              data: {
                places: preset.places.to_json,
                place_urls: preset.place_urls.to_json,
                titles: preset.titles.to_json
              }
            }
          ]
        } + [ [ ActivityPreset.human_attribute_name(:other), 0 ] ]

        f.input :preset_id,
          collection: activity_preset_collection,
          include_blank: false,
          input_html: { data: { action: "preset#change", preset_target: "select" } }
      end
      preset_present = f.object.preset.present?
      translated_input(f, :titles,
        placeholder: ->(locale) { I18n.t("formtastic.placeholders.activity.title", locale: locale) },
        input_html: { disabled: preset_present, data: { preset_target: "input", preset_attribute: "titles" } })
      translated_input(f, :places,
        placeholder: ->(locale) { I18n.t("formtastic.placeholders.activity.place", locale: locale) },
        input_html: { disabled: preset_present, data: { preset_target: "input", preset_attribute: "places" } })
      translated_input(f, :place_urls,
        hint: t("formtastic.hints.activity.place_url"),
        placeholder: ->(locale) { I18n.t("formtastic.placeholders.activity.place_url", locale: locale) },
        input_html: { disabled: preset_present, data: { preset_target: "input", preset_attribute: "place_urls" } })
    end
    f.inputs t(".details"), icon: "notebook-text" do
      f.input :participants_limit, as: :number
      f.input :visible, as: :select, include_blank: false
      translated_input(f, :descriptions, as: :text, required: false, input_html: { rows: 4 })
    end
    f.actions
  end

  permit_params(
    :date, :start_time, :end_time,
    :preset_id, :participants_limit, :visible,
    :bulk_dates_starts_on, :bulk_dates_ends_on,
    :bulk_dates_weeks_frequency,
    *I18n.available_locales.map { |l| "place_#{l}" },
    *I18n.available_locales.map { |l| "place_url_#{l}" },
    *I18n.available_locales.map { |l| "title_#{l}" },
    *I18n.available_locales.map { |l| "description_#{l}" },
    bulk_dates_wdays: [])

  before_build do |activity|
    activity.preset_id ||= ActivityPreset.first&.id
  end

  before_action only: :index do
    if params.dig(:q, :during_year).present? && params.dig(:q, :during_year).to_i != Current.fy_year && params[:scope].nil?
      redirect_to url_for(params.to_unsafe_h.merge(scope: :all))
    end
  end

  controller do
    include TranslatedCSVFilename

    def apply_sorting(chain)
      if params[:scope] == "past" && !params[:order]
        params[:order] = "date_desc"
      end
      super(chain)
    end
  end

  config.sort_order = "date_asc"
  config.batch_actions = true
end
