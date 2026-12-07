# frozen_string_literal: true

ActiveAdmin.register MailDelivery do
  menu false
  actions :index, :show

  breadcrumb do
    links = []
    source = params[:action] == "show" ? resource.source : source_record

    case source
    when Newsletter
      links << link_to(Newsletter.model_name.human(count: 2), newsletters_path(scope: :all))
      links << auto_link(source)
    when MailTemplate
      links << link_to(MailTemplate.model_name.human(count: 2), mail_templates_path(scope: :all))
      links << link_to(source.scope_label, mail_templates_path(scope: source.scope_name))
      links << auto_link(source)
    when Member
      links << link_to(Member.model_name.human(count: 2), members_path(scope: :all))
      links << auto_link(source)
    when Invoice
      links << link_to(Member.model_name.human(count: 2), members_path)
      links << auto_link(source.member)
      links << link_to(
        Invoice.model_name.human(count: 2),
        invoices_path(q: { member_id_eq: source.member_id }, scope: :all))
      links << auto_link(source)
    when Absence
      links << link_to(Member.model_name.human(count: 2), members_path)
      links << auto_link(source.member)
      links << link_to(
        Absence.model_name.human(count: 2),
        absences_path(q: { member_id_eq: source.member_id }, scope: :all))
      links << auto_link(source)
    when ActivityParticipation
      links << link_to(Activity.model_name.human(count: 2), activities_path)
      links << auto_link(source.activity, source.activity.name(show_place: false))
      links << link_to(
        ActivityParticipation.model_name.human(count: 2),
        activity_participations_path(q: { activity_id_eq: source.activity_id }, scope: :all))
      links << auto_link(source)
    when Membership
      links << link_to(Member.model_name.human(count: 2), members_path)
      links << auto_link(source.member)
      links << link_to(
        Membership.model_name.human(count: 2),
        memberships_path(q: { member_id_eq: source.member_id }, scope: :all))
      links << auto_link(source)
    when BiddingRound
      links << link_to(BiddingRound.model_name.human(count: 2), bidding_rounds_path(scope: :all))
      links << auto_link(source)
    when Session
      links << link_to(Member.model_name.human(count: 2), members_path(scope: :all))
      links << auto_link(source.member)
    end

    if params[:action] == "show"
      deliveries_params = if resource.newsletter?
        { newsletter_id: source.id }
      elsif resource.session?
        { member_id: resource.member_id }
      else
        { mail_template_id: source.id }
      end
      links << link_to(MailDelivery.model_name.human(count: 2), mail_deliveries_path(**deliveries_params))
    end

    links
  end

  filter :with_subject,
    as: :string,
    label: -> { MailDelivery.human_attribute_name(:subject) },
    if: proc { source_type.in?(%i[member mailable]) }
  filter :member,
    as: :select,
    if: proc { source_type != :member },
    collection: -> { members_collection(member_filter_scope) },
    input_html: -> { searchable_select_input_html }
  filter :member_name_cont,
    label: -> { Member.human_attribute_name(:name) },
    if: proc { source_type != :member }
  filter :with_email,
    as: :string,
    label: -> { MailDelivery::Email.human_attribute_name(:email) },
    if: proc { source_type != :newsletter || !source_record.draft? }

  scope :all,
    default: true,
    if: proc { source_type != :newsletter || !source_record.draft? }
  scope :newsletters, group: :source, if: proc { source_type == :member }
  scope :mail_templates, group: :source, if: proc { source_type == :member }
  MailDelivery::Email::STATES.each do |email_state|
    scope email_state.to_sym,
      group: :email,
      if: proc {
        source_type.in?(%i[newsletter mail_template mailable]) &&
          (source_type != :newsletter || !source_record.draft?)
      }
  end


  class MailDeliveryIndex < ActiveAdmin::Views::IndexAsTable
    def build(page_presenter, collection)
      super
      notice = para(I18n.t("active_admin.resources.mail_delivery.retention_notice"), class: "retention-notice")
      paginated = ancestors.find { |a| a.class == ActiveAdmin::Views::PaginatedCollection }
      # Bypass PaginatedCollection#add_child which redirects to @contents
      Arbre::Element.instance_method(:add_child).bind_call(paginated, notice) if paginated
    end
  end

  includes :member, :emails
  index as: MailDeliveryIndex, download_links: false do
    column :id
    if source_type.in?(%i[member mailable])
      column :subject, ->(d) { auto_link d, d.subject || d.display_name }, sortable: false
    end
    column :member, sortable: "members.name" if source_type != :member
    column :created_at, ->(d) { l(d.created_at, format: :short) }, sortable: true, class: "text-right"
    column :state, ->(d) { aligned_status_tag(d.state) }, class: "text-right"
    actions class: "is-hidden"
  end

  show do |delivery|
    columns do
      column "data-controller" => "iframe" do
        if delivery.processing?
          panel t(".preview"), icon: "eye", data: { controller: "auto-refresh" } do
            div class: "mail-empty" do
              render "shared/spinner"
            end
          end
        else
          panel t(".preview"), icon: "eye" do
            preview =
              if delivery.draft? && delivery.newsletter?
                delivery.source.mail_preview(delivery.member.language)
              else
                delivery.mail_preview
              end
            if preview
              div class: "iframe-wrapper" do
                iframe(
                  srcdoc: mail_preview_srcdoc(preview),
                  sandbox: mail_preview_iframe_sandbox,
                  scrolling: "no",
                  class: "mail_preview",
                  "data-iframe-target" => "iframe")
              end
            else
              div(class: "missing-data") { t("active_admin.empty") }
            end
          end
        end
      end
      column do
        panel t(".details"), icon: "notebook-text" do
          attributes_table do
            row(:id)
            row(:member) { auto_link(delivery.member) }
            unless delivery.newsletter? || delivery.session?
              mailable = delivery.mailables.first
              if mailable
                row(mailable.class.model_name.human) { auto_link(mailable) }
              end
            end
            row(:created_at) { l(delivery.created_at, format: :short) }
          end
        end
        if delivery.newsletter?
          nl = delivery.source
          panel link_to(Newsletter.model_name.human, nl), icon: "megaphone", action: handbook_icon_link("newsletters", anchor: "subscribe") do
            attributes_table do
              row(:from) { nl.from || Current.org.email_default_from }
              row(:audience) { nl.audience_name }
              row(:attachments) { nl.attachments.map { |a| display_attachment(a.file) } }
            end
          end
        elsif !delivery.session?
          mt = delivery.source
          panel link_to(MailTemplate.model_name.human, mt), icon: "mail" do
            div class: "panel-copy" do
              para mt.description, class: "text-base description"
            end
          end
        end
        panel t(".recipients"), icon: "users" do
          if delivery.draft?
            member_emails = delivery.member.emails_array
            if member_emails.empty?
              div(class: "missing-data") { t("active_admin.status_tag.no_email") }
            else
              div(class: "mail-recipient-list") do
                member_emails.each do |email_address|
                  suppressions = EmailSuppression.visible.where(email: email_address)
                  suppressed = suppressions.any?
                  div do
                    div(class: "mail-recipient") do
                      h4 email_address, class: "mail-recipient-title"
                      div(class: "mail-recipient-actions") do
                        status_tag(suppressed ? :suppressed : :active)
                        suppressions.each do |suppression|
                          if authorized?(:destroy, suppression)
                            span { reactivate_email_suppression_button(suppression, btn_class: "btn btn-xs") }
                          end
                        end
                      end
                    end
                    if suppressed
                      attributes_table do
                        row(MailDelivery::Email.human_attribute_name(:email_suppression_reasons)) {
                          suppressions.map(&:reason).uniq.map { |r|
                            capture { status_tag(r.underscore) }
                          }.join(" ").html_safe
                        }
                      end
                    end
                  end
                end
              end
            end
          elsif delivery.emails.none?
            div(class: "missing-data") { t("active_admin.status_tag.no_email") }
          else
            div(class: "mail-recipient-list is-spaced") do
              delivery.emails.order(:created_at).each do |email|
                div do
                  div(class: "mail-recipient") do
                    h4 email.email, class: "mail-recipient-title"
                    div(class: "mail-recipient-actions") do
                      status_tag(email.state)
                      EmailSuppression
                        .visible
                        .unsuppressable
                        .where(email: email.email)
                        .each do |suppression|
                          if authorized?(:destroy, suppression)
                            span { reactivate_email_suppression_button(suppression, btn_class: "btn btn-xs") }
                          end
                        end
                    end
                  end
                  attributes_table_for email do
                    case email.state
                    when "bounced"
                      row(:bounced_at) { l(email.bounced_at, format: :short) }
                      row(:bounce_type) { aligned_status_tag(email.bounce_type.underscore) }
                      row(:bounce_description) { email.bounce_description }
                    when "delivered"
                      row(:delivered_at) { l(email.delivered_at, format: :short) }
                    when "suppressed"
                      row(:suppressed_at) { l(email.created_at, format: :short) }
                      row(:email_suppression_reasons) {
                        email.email_suppression_reasons.map { |r|
                          capture { status_tag(r.underscore) }
                        }.join(" ").html_safe
                      }
                    else
                      row(:created_at) { l(email.created_at, format: :short) }
                    end
                  end
                end
              end
            end
          end
        end

        if delivery.show_missing_emails?
          panel t(".missing_deliveries"), icon: "triangle-alert" do
            div(class: "mail-recipient-list") do
              delivery.missing_emails.each do |email|
                div(class: "mail-recipient is-start") do
                  h4(class: "mail-recipient-title") { email }
                  if authorized?(:deliver_missing_email, resource)
                    div do
                      panel_button t(".send_email"), deliver_missing_email_mail_delivery_path(resource),
                        params: { email: email },
                        form: { class: "form-inline" },
                        data: { confirm: t(".confirm") }
                    end
                  end
                end
              end
            end
            div class: "panel-copy" do
              para t(".missing_deliveries_description"), class: "is-italic text-sm is-faint"
            end
          end
        end
      end
    end
  end

  member_action :deliver_missing_email, method: :post do
    resource.deliver_missing_email!(params.require(:email))
    redirect_to resource_path, notice: t("active_admin.resources.mail_delivery.flash.notice")
  end

  controller do
    helper_method :source_type, :source_record, :member_filter_scope

    def source_type
      @source_type ||= if params[:newsletter_id] then :newsletter
      elsif params[:mail_template_id] then :mail_template
      elsif params[:member_id] then :member
      elsif params[:mailable_type].in?(MailDelivery::MAILABLE_TYPES) && params[:mailable_id] then :mailable
      end
    end

    def source_record
      @source_record ||= case source_type
      when :newsletter then Newsletter.find(params[:newsletter_id])
      when :mail_template then MailTemplate.find(params[:mail_template_id])
      when :member then Member.find(params[:member_id])
      when :mailable then params[:mailable_type].constantize.find(params[:mailable_id])
      end
    end

    def scoped_collection
      scope = end_of_association_chain.all
      case source_type
      when :newsletter then scope.newsletter_id_eq(source_record.id)
      when :mail_template then scope.mail_template_id_eq(source_record.id)
      when :member then scope.where(member: source_record)
      when :mailable then scope.for_mailable(source_record)
      else scope
      end
    end

    # Members with deliveries for the current newsletter/mailable/template.
    # Avoid the index `collection` (includes :emails, left_joins :member,
    # ORDER BY created_at) so the sidebar DISTINCT member_id pluck stays lean.
    def member_filter_scope
      scoped_collection
    end

    def apply_sorting(chain)
      super(chain).left_joins(:member).merge(Member.order_by_name)
    end

    def find_collection(*)
      collection = super
      preload_sources(collection)
      collection
    end

    private

    def preload_sources(collection)
      records = collection.to_a

      if source_type != :mail_template
        nl_deliveries = records.select(&:newsletter?)
        if nl_deliveries.any?
          newsletter_ids = nl_deliveries.flat_map(&:mailable_ids).uniq
          newsletters = Newsletter.where(id: newsletter_ids).index_by(&:id)
          nl_deliveries.each { |d| d.preload_source!(newsletters[d.mailable_ids.first]) }
        end
      end

      if source_type != :newsletter
        tpl_deliveries = records.reject { |d| d.newsletter? || d.session? }
        if tpl_deliveries.any?
          templates = MailTemplate.all.index_by(&:title)
          tpl_deliveries.each { |d| d.preload_source!(templates[d.mail_template_title]) }
        end
      end
    end
  end

  order_by("members.name") do |clause|
    Member
      .order_by_name(clause.order)
      .order_values
      .join(" ")
  end

  config.sort_order = "created_at_desc"
  config.per_page = 50
end
