# frozen_string_literal: true

require "test_helper"

class API::V1::MembersControllerTest < ActionDispatch::IntegrationTest
  def request(params: {}, api_token: nil)
    api_token ||= Current.org.api_token
    authorization = ActionController::HttpAuthentication::Token.encode_credentials(api_token)
    headers = {
      "ACCEPT" => "application/json",
      "AUTHORIZATION" => authorization
    }
    host! "admin.acme.test"
    post "/api/v1/members", headers: headers, params: params
  end

  def valid_params
    {
      name: "John Woo",
      street: "123 Main St",
      zip: "12345",
      city: "Anytown",
      country_code: "CH",
      emails: "john@woo.com",
      phones: "+41 12 345 67 89",
      waiting_basket_size_id: small_id,
      waiting_basket_price_extra: 0,
      waiting_depot_id: depots(:bakery).id,
      members_basket_complements_attributes: [
        { basket_complement_id: bread_id, quantity: 1 },
        { basket_complement_id: eggs_id, quantity: 2 }
      ]
    }
  end

  test "requires valid api_token" do
    request(api_token: "not-the-good-one")
    assert_response :unauthorized
  end

  test "creates a new member" do
    admins(:ultra).update_column(:notifications, %w[ new_registration ])

    assert_difference("Member.count") do
      request(params: valid_params)
      perform_enqueued_jobs
    end

    assert_response :created

    member = Member.last
    assert_equal "John Woo", member.name
    assert_equal "123 Main St", member.street
    assert_equal "12345", member.zip
    assert_equal "Anytown", member.city
    assert_equal "CH", member.country_code
    assert_equal "john@woo.com", member.emails
    assert_equal "+41123456789", member.phones
    assert member.pending?
    assert_equal basket_sizes(:small), member.waiting_basket_size
    assert_equal depots(:bakery), member.waiting_depot
    assert_equal 2, member.members_basket_complements.size
    assert_empty member.memberships

    assert_equal 1, AdminMailer.deliveries.size
    mail = AdminMailer.deliveries.last
    assert_equal "New registration", mail.subject
    assert_equal [ admins(:ultra).email ], mail.to
    assert_includes mail.html_part.body.to_s, "John Woo"
  end

  test "defaults desired shares number when omitted" do
    org(features: Current.org.features | [ :shares ], share_price: 100, shares_number: 1)

    assert_difference("Member.count") do
      request(params: valid_params)
    end

    assert_response :created
    assert_equal 1, Member.last.desired_shares_number
  end

  test "defaults desired shares number from basket size when omitted" do
    org(features: Current.org.features | [ :shares ], share_price: 100, shares_number: 1)
    basket_sizes(:small).update!(shares_number: 3)

    assert_difference("Member.count") do
      request(params: valid_params)
    end

    assert_response :created
    assert_equal 3, Member.last.desired_shares_number
  end

  test "does not override explicit desired shares number" do
    org(features: Current.org.features | [ :shares ], share_price: 100, shares_number: 1)

    assert_no_difference("Member.count") do
      request(params: valid_params.merge(desired_shares_number: 0))
    end

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_includes json["errors"]["desired_shares_number"], "must be greater than or equal to 1"
  end

  test "returns unprocessable entity for invalid member" do
    params = { name: "" }

    assert_no_difference("Member.count") do
      request(params: params)
    end

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_includes json["errors"]["name"], "can't be blank"
  end

  test "validation errors use the org language when locale is omitted" do
    org(languages: %w[fr])

    request(params: { name: "" })

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_includes json["errors"]["name"], "doit être rempli(e)"
  end

  test "validation errors prefer a valid locale param over the org language" do
    org(languages: %w[fr])

    request(params: { name: "", locale: "de" })

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_includes json["errors"]["name"], "muss ausgefüllt werden"
  end

  test "validation errors ignore an invalid locale param" do
    org(languages: %w[fr])

    request(params: { name: "", locale: "xx" })

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_includes json["errors"]["name"], "doit être rempli(e)"
  end

  test "does not inherit a leftover locale from a previous request" do
    org(languages: %w[fr])

    request(params: { name: "", locale: "it" })
    assert_response :unprocessable_entity
    assert_includes JSON.parse(response.body)["errors"]["name"], "deve essere riempito/a"

    request(params: { name: "" })
    assert_response :unprocessable_entity
    assert_includes JSON.parse(response.body)["errors"]["name"], "doit être rempli(e)"
  end

  test "returns unprocessable entity when waiting_delivery_cycle_id does not belong to waiting_depot_id" do
    depots(:bakery).update!(delivery_cycles: [ delivery_cycles(:mondays) ])

    assert_no_difference("Member.count") do
      request(params: valid_params.merge(waiting_delivery_cycle_id: delivery_cycles(:thursdays).id))
    end

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_includes json["errors"]["waiting_delivery_cycle_id"],
      "is not available for the selected depot"
  end

  test "ignores waiting_basket_quantity when setting is off and validates 1..9 when enabled" do
    org(member_form_basket_quantity: false)
    assert_difference("Member.count") do
      request(params: valid_params.merge(waiting_basket_quantity: 4))
    end
    assert_response :created
    assert_nil Member.last.waiting_basket_quantity

    org(member_form_basket_quantity: true)
    assert_no_difference("Member.count") do
      request(params: valid_params.merge(emails: "api-qty-bad@woo.com", waiting_basket_quantity: 10))
    end
    assert_response :unprocessable_entity
    assert_includes JSON.parse(response.body)["errors"]["waiting_basket_quantity"],
      "must be less than or equal to 9"

    assert_difference("Member.count") do
      request(params: valid_params.merge(emails: "api-qty-ok@woo.com", waiting_basket_quantity: 3))
    end
    assert_response :created
    assert_equal 3, Member.last.waiting_basket_quantity

    assert_difference("Member.count") do
      request(params: valid_params.merge(emails: "api-qty-default@woo.com"))
    end
    assert_response :created
    assert_equal 1, Member.last.waiting_basket_quantity
  end

  test "rejects complement quantity above 9 or fractional below 1" do
    [ 10, "0.5" ].each do |invalid_qty|
      assert_no_difference("Member.count") do
        request(params: valid_params.merge(
          emails: "api-comp-bad@woo.com",
          members_basket_complements_attributes: [
            { basket_complement_id: bread_id, quantity: invalid_qty }
          ]))
      end
      assert_response :unprocessable_entity
      assert JSON.parse(response.body)["errors"].keys.any? { |k| k.include?("quantity") }
    end
  end
end
