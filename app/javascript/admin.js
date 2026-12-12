import "components/appsignal"
import "@hotwired/turbo-rails"
import "admin/lexxy"
import "controllers/admin"

import Rails from "@rails/ujs"
import "admin/batch_actions"

import "active_admin/features/has_many"
import "admin/has_many_focus"
import "active_admin/features/filters"
import "active_admin/features/per_page"

Rails.start()
