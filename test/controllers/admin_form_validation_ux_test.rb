# frozen_string_literal: true

require "test_helper"

class AdminFormValidationUxTest < ActionDispatch::IntegrationTest
  setup do
    travel_to "2024-05-01"
    host! "admin.acme.test"
    login admins(:ultra)
  end

  test "invalid form inputs expose aria-invalid and unique aria-describedby" do
    post members_path, params: {
      member: {
        name: "",
        street: "",
        zip: "",
        city: ""
      }
    }

    assert_response :unprocessable_entity
    assert_select "li.error input#member_name[aria-invalid='true'][aria-describedby='member_name_error']"
    assert_select "li.error p.inline-errors#member_name_error"
    assert_select "li.error input#member_street[aria-invalid='true'][aria-describedby='member_street_error']"
    assert_select "li.error p.inline-errors#member_street_error"
    assert_select "input#member_emails[aria-invalid]", count: 0
  end

  test "nested has_many errors use unique error IDs and ul.errors has role alert" do
    post invoices_path, params: {
      invoice: {
        member_id: members(:john).id,
        date: "2024-05-01",
        items_attributes: {
          "0" => { description: "", amount: "10" },
          "1" => { description: "", amount: "20" }
        }
      }
    }

    assert_response :unprocessable_entity
    assert_select "ul.errors[role='alert']"
    assert_select "ul.errors a", count: 0
    assert_select "input#invoice_items_attributes_0_description[aria-invalid='true'][aria-describedby='invoice_items_attributes_0_description_error']"
    assert_select "p.inline-errors#invoice_items_attributes_0_description_error"
    assert_select "input#invoice_items_attributes_1_description[aria-invalid='true'][aria-describedby='invoice_items_attributes_1_description_error']"
    assert_select "p.inline-errors#invoice_items_attributes_1_description_error"

    error_ids = css_select("p.inline-errors[id]").map { |el| el["id"] }
    assert_equal error_ids.uniq, error_ids
  end

  test "errored fields inside an inactive tab auto-activate that tab" do
    org(features: %w[activity shares vat], vat_number: "CHE-123.456.789", vat_membership_rate: 8.1, vat_activity_rate: 8.1)

    post invoices_path, params: {
      invoice: {
        member_id: members(:john).id,
        date: "2024-05-01",
        vat_rate: "-5"
      }
    }

    assert_response :unprocessable_entity
    assert_select "a[role='tab'][aria-controls='items'][aria-selected='true']"
    assert_select "a[role='tab'][aria-controls='activity_participation'][aria-selected='false']"
    assert_select "fieldset#items:not(.is-hidden):not([disabled])"
    assert_select "fieldset#activity_participation.is-hidden[disabled]"
    assert_select "fieldset#items li.error input#invoice_vat_rate[aria-invalid='true'][aria-describedby='invoice_vat_rate_error']"
  end

  test "non-text inputs (date, time, check_boxes) wire aria-invalid and aria-describedby" do
    post activities_path, params: {
      activity: {
        bulk_dates_starts_on: "2024-05-20",
        bulk_dates_ends_on: "2024-05-10",
        bulk_dates_weeks_frequency: "",
        bulk_dates_wdays: [ "" ],
        start_time: "",
        end_time: ""
      }
    }

    assert_response :unprocessable_entity
    assert_select "li.error input[type='date']#activity_bulk_dates_starts_on[aria-invalid='true'][aria-describedby='activity_bulk_dates_starts_on_error']"
    assert_select "li.error input[type='time']#activity_start_time[aria-invalid='true'][aria-describedby='activity_start_time_error']"
    assert_select "li.error input[type='checkbox'][aria-invalid='true'][aria-describedby='activity_bulk_dates_wdays_error']"
    assert_select "li.error p.inline-errors#activity_bulk_dates_wdays_error"
  end

  test "action_text (Lexxy) input wires aria-invalid and aria-describedby on error" do
    org(features: %w[member_information])

    patch organization_path, params: {
      organization: {
        settings_section: "member_information",
        member_information_text_en: ""
      }
    }

    assert_response :unprocessable_entity
    assert_select "li.error lexxy-editor#organization_member_information_text_en[aria-invalid='true'][aria-describedby='organization_member_information_text_en_error']"
    assert_select "li.error p.inline-errors#organization_member_information_text_en_error"
  end

  test "mail template lexxy input wires aria-invalid and aria-describedby on error" do
    mail_template = mail_templates(:member_validated)

    patch mail_template_path(mail_template), params: {
      mail_template: {
        subject_en: "Hello",
        content_en: "{% if broken"
      }
    }

    assert_response :unprocessable_entity
    assert_select "li.error lexxy-editor#mail_template_content_en[aria-invalid='true'][aria-describedby='mail_template_content_en_error']"
    assert_select "li.error p.inline-errors#mail_template_content_en_error"
  end

  test "code editor textarea wires aria-invalid and aria-describedby on error" do
    org(features: %w[activity])

    patch organization_path, params: {
      organization: {
        settings_section: "activity",
        activity_participations_demanded_logic: "{% if broken"
      }
    }

    assert_response :unprocessable_entity
    assert_select "li.error textarea#organization_activity_participations_demanded_logic[aria-invalid='true'][aria-describedby='organization_activity_participations_demanded_logic_error']"
    assert_select "li.error p.inline-errors#organization_activity_participations_demanded_logic_error"
  end
end
