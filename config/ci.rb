# frozen_string_literal: true

# Run using bin/ci
#
# Full-project checks only (no path filter, no autofix). Individual tools still
# support their own fix flags when needed.
#
# Examples:
#
#   bin/ci -g style
#   bin/ci -s "Style: RuboCop"
#   bin/ci -g security -f

CI.run do
  step "Setup", "bin/setup", "--dependencies-only"
  step "Kamal lockfile", "bin/kamal-lockfile"

  group "Style", parallel: 12 do
    step "Style: Prism", "bin/prism", "check"
    step "Style: Locales", "bin/locales", "check"
    step "Style: Herb format", "bin/herb", "format", ".", "--check"
    step "Style: Oxfmt", "bin/oxfmt", "--check"
    step "Style: RuboCop", "bin/rubocop", "--parallel", "--format", "simple"
    step "Style: Oxlint", "bin/oxlint", "app/javascript"
    step "Style: Stylelint", "bin/stylelint", "app/assets/stylesheets/**/*.css"
    step "Style: Herb lint", "bin/herb", "lint", ".", "--no-custom-rules"
    step "Style: Arbitre", "bin/arbitre"
    step "Style: Shellcheck", "bin/shellcheck",
      ".kamal/hooks/pre-deploy",
      "bin/docker-entrypoint",
      "bin/hotcell-image-tag",
      "bin/hotcell-release"
    step "Style: Solid Queue", "bin/jobs", "check"
    step "Style: Archspec", "bin/archspec", "check"
  end

  group "Security", parallel: 4 do
    step "Security: Bundler audit", "sh", "-c",
      "bin/bundler-audit check --update && bin/bundler-audit check hotcell --no-update && bin/bundler-audit check .kamal --no-update"
    step "Security: Importmap", "bin/importmap", "audit"
    step "Security: Brakeman", "bin/brakeman", "--quiet", "--no-pager", "--exit-on-warn", "--exit-on-error"
  end

  group "Tests" do
    step "Tests: Rails", "bin/rails", "test:all"
    group "Tests: Checks", parallel: 2 do
      step "Tests: Herb", "env", "-u", "TENANT", "RAILS_ENV=test", "bin/rails", "herb:check"
      step "Tests: Seeds", "sh", "-c",
        "env -u TENANT RAILS_ENV=test bin/rails db:seed:replant && env -u TENANT RAILS_ENV=test bin/rails db:truncate_all"
    end
  end

  # Optional: set a green GitHub commit status to unblock PR merge.
  # Requires the `gh` CLI and `gh extension install basecamp/gh-signoff`.
  # if success?
  #   step "Signoff: All systems go. Ready for merge and deploy.", "gh signoff"
  # else
  #   failure "Signoff: CI failed. Do not merge or deploy.", "Fix the issues and try again."
  # end
end
