# frozen_string_literal: true

require "test_helper"

class SupportTicketsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  test "index keeps the selected priority filter" do
    Support::Ticket.create!(
      priority: :medium, subject: "Need help", content: "Opening", admin: admins(:external))
    login admins(:super)

    get support_tickets_path, params: { q: { priority_eq: Support::Ticket.priorities[:medium] } }

    assert_response :success
    assert_select "select[name='q[priority_eq]'] option[selected][value=?]",
      Support::Ticket.priorities[:medium]
  end

  test "waiting scope excludes replied tickets" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Need help", content: "Opening", admin: admins(:external))
    message = ticket.messages.build(author: "support", body: "Done", via: :app)
    message.skip_notify = true
    message.save!
    login admins(:super)

    get support_tickets_path, params: { scope: "waiting" }

    assert_response :success
    assert_select "tbody tr", count: 0
  end

  test "index lists replied tickets by default" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Need help", content: "Opening", admin: admins(:external))
    message = ticket.messages.build(author: "support", body: "Done", via: :app)
    message.skip_notify = true
    message.save!
    login admins(:super)

    get support_tickets_path

    assert_response :success
    assert_select "a[href=?]", support_ticket_path(ticket)
    assert_select ".scopes a.index-button-selected", text: /#{I18n.t("active_admin.resources.support/ticket.scopes.all")}/
    assert_select ".status-tag[data-status=replied]"
  end

  test "/support redirects to the new ticket form" do
    login admins(:super)

    get support_path

    assert_redirected_to new_support_ticket_path
  end

  test "create stores referer as context metadata" do
    member = members(:john)
    login admins(:super)

    get new_support_ticket_path, headers: { "HTTP_REFERER" => member_url(member) }

    assert_response :success
    assert_select "textarea[name='support_ticket[context]']", count: 0

    post support_tickets_path, params: {
      support_ticket: {
        priority: "normal",
        subject: "Broken shop",
        html: "<div>Checkout fails</div>"
      }
    }

    ticket = Support::Ticket.order(:id).last
    assert_equal member_url(member), ticket.context
  end

  test "create redirects to show" do
    login admins(:external)

    assert_difference "Support::Ticket.count", 1 do
      post support_tickets_path, params: {
        support_ticket: {
          priority: "high",
          subject: "Broken shop",
          html: "<div>Checkout fails</div>"
        }
      }
    end

    ticket = Support::Ticket.order(:id).last
    assert_redirected_to support_ticket_path(ticket)
    assert_equal "high", ticket.priority
    assert_equal "Checkout fails", ticket.messages.first.body
  end

  test "create with a numeric priority string re-renders instead of raising" do
    login admins(:external)

    assert_no_difference "Support::Ticket.count" do
      post support_tickets_path, params: {
        support_ticket: {
          priority: "2",
          subject: "Broken shop",
          html: "<div>Checkout fails</div>"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "li#support_ticket_priority_input.error p.inline-errors"
  end

  test "show keeps an email table instead of flattening the cells" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Need help", content: "Opening", admin: admins(:external))
    ticket.messages.create!(
      author: :support,
      html: "<p>Combinations:</p><table><tbody><tr><th></th><th>Wednesday</th></tr><tr><td>Winter only</td><td>Wintershare Wednesday</td></tr></tbody></table>")
    login admins(:super)

    get support_ticket_path(ticket)

    assert_response :success
    assert_select ".support-message-body table" do
      assert_select "th", text: "Wednesday"
      assert_select "td", text: "Wintershare Wednesday"
    end
  end

  test "show compacts current-tenant admin urls in the thread" do
    url = "https://admin.acme.test/shop_orders?scope=pending"
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Need help", content: "See #{url}", admin: admins(:external))
    login admins(:super)

    get support_ticket_path(ticket)

    assert_response :success
    assert_select "a.support-app-link", text: Shop::Order.model_name.human(count: 2)
    assert_select "a.support-app-link[href*='shop_orders']"
    assert_select "a.support-app-link[href*='scope=pending']"
  end

  test "reply posts a support message for ultra" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Need help", content: "Opening", admin: admins(:external))
    login admins(:ultra)

    assert_difference "Support::Message.count", 1 do
      post reply_support_ticket_path(ticket), params: {
        support_message: { html: "<div>Here is the fix</div>" }
      }
    end

    message = ticket.messages.order(:id).last
    assert_equal "support", message.author
    assert_nil message.admin
    assert_redirected_to support_ticket_path(ticket)
  end

  test "reply posts an admin message for org admin" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Need help", content: "Opening", admin: admins(:external))
    login admins(:super)

    post reply_support_ticket_path(ticket), params: {
      support_message: { html: "<div>Jane follows up</div>" }
    }

    message = ticket.messages.order(:id).last
    assert_equal "admin", message.author
    assert_equal admins(:super), message.admin
  end

  test "create is refused in demo" do
    login admins(:super)
    with_demo_tenant do
      assert_no_difference "Support::Ticket.count" do
        post support_tickets_path, params: {
          support_ticket: {
            priority: "normal",
            subject: "Demo",
            content: "Should not send"
          }
        }
      end
    end
    assert_redirected_to new_support_ticket_path
  end

  test "org admin cannot update a ticket" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Need help", content: "Opening", admin: admins(:external))
    login admins(:super)

    patch support_ticket_path(ticket), params: { support_ticket: { subject: "Hacked" } }

    assert_equal "Need help", ticket.reload.subject
  end

  test "ultra sees edit and destroy on show" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Need help", content: "Opening", admin: admins(:external))
    login admins(:ultra)

    get support_ticket_path(ticket)

    assert_response :success
    assert_select "a[href=?]", edit_support_ticket_path(ticket)
    assert_select "form[action=?]", support_ticket_path(ticket)
    assert_select "form[action=?]", mark_as_replied_support_ticket_path(ticket)
  end

  test "ultra can mark a waiting ticket as replied" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Need help", content: "Opening", admin: admins(:external))
    login admins(:ultra)

    with_env("ULTRA_ADMIN_NAME" => "Thibaud") do
      post mark_as_replied_support_ticket_path(ticket)

      assert_redirected_to support_ticket_path(ticket)
      ticket.reload
      assert ticket.marked_as_replied?
      assert_equal "replied", ticket.state
      get support_ticket_path(ticket)
      assert_select ".support-replied-note", text: /Thibaud/
      assert_select ".support-mark-replied", count: 0
    end
  end

  test "org admin cannot mark a ticket as replied" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Need help", content: "Opening", admin: admins(:external))
    login admins(:super)

    post mark_as_replied_support_ticket_path(ticket)

    assert_redirected_to root_path
    assert_nil ticket.reload.replied_at
    assert_equal "waiting", ticket.state
  end

  test "ultra can update ticket metadata without pinging" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Need help", content: "Opening", admin: admins(:external))
    login admins(:ultra)

    assert_no_enqueued_jobs only: ActionMailer::MailDeliveryJob do
      patch support_ticket_path(ticket), params: {
        support_ticket: { subject: "Renamed", priority: "high", context: "https://example.com" }
      }
    end

    assert_redirected_to support_ticket_path(ticket)
    ticket.reload
    assert_equal "Renamed", ticket.subject
    assert_equal "high", ticket.priority
    assert_equal "https://example.com", ticket.context
  end
end
