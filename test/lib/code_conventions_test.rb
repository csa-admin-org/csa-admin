# frozen_string_literal: true

require "test_helper"

class CodeConventionsTest < ActiveSupport::TestCase
  CALENDAR_YEAR_ALLOWLIST = %w[
    app/mailer_previews/bidding_round_mailer_preview.rb
    app/models/demo/seeder/promotions.rb
    app/models/organization/billing.rb
  ].freeze

  CROSS_TENANT_ORCHESTRATOR_JOBS = %w[
    app/jobs/application_job.rb
    app/jobs/demo/reset_job.rb
    app/jobs/support/inbound_job.rb
    app/jobs/tenant_switch_each_job.rb
  ].freeze

  test "app code uses fiscal year helpers instead of calendar current year" do
    pattern = /\b(?:Date\.current|Date\.today|Time\.current|Time\.zone\.now)\.year\b/
    violations = Dir[Rails.root.join("app/**/*.{rb,erb}")].sort.flat_map do |file|
      relative = Pathname.new(file).relative_path_from(Rails.root).to_s
      next [] if CALENDAR_YEAR_ALLOWLIST.include?(relative)

      File.readlines(file).each_with_index.filter_map do |line, index|
        next if line.lstrip.start_with?("#")

        "#{relative}:#{index + 1}: use Current.fiscal_year or Current.org.fiscal_year_for" if line.match?(pattern)
      end
    end

    assert_empty violations, violations.join("\n")
  end

  test "ActiveAdmin custom actions authorize via Ability or explicit authorize!" do
    ability_source = Rails.root.join("app/models/ability.rb").read
    violations = Dir[Rails.root.join("app/admin/**/*.rb")].sort.flat_map do |file|
      relative = Pathname.new(file).relative_path_from(Rails.root).to_s
      source = File.read(file)
      resource_class = registered_resource_class(source)
      lines = source.lines
      issues = []

      lines.each_with_index do |line, index|
        next unless line =~ /\A(\s*)(member_action|collection_action|page_action)\s+:(\w+)/

        indent = $1.length
        kind = $2
        action = $3
        body = []
        cursor = index + 1
        while cursor < lines.length
          break if lines[cursor] =~ /\A\s{#{indent}}end\b/

          body << lines[cursor]
          cursor += 1
        end

        body_text = body.reject { |body_line| body_line.lstrip.start_with?("#") }.join
        explicit_auth = body_text.match?(/\bauthorize!(?=\s|\()/)
        if kind == "collection_action"
          unless explicit_auth
            issues << "#{relative}:#{index + 1}: collection_action :#{action} has no explicit authorize! call"
          end
        elsif kind == "member_action"
          loads_resource = body_text.match?(/(?<![.@\w])resource\b/) && !body_text.match?(/^\s*@\w+\s*=/)
          ability_rule = ability_rule_for?(ability_source, action, resource_class)
          unless explicit_auth || (loads_resource && ability_rule)
            issues << "#{relative}:#{index + 1}: member_action :#{action} has no authorize! call or matching Ability rule"
          end
        else
          ability_rule = ability_source.match?(/^\s*can\s+:#{Regexp.escape(action)}\b/)
          unless explicit_auth || ability_rule
            issues << "#{relative}:#{index + 1}: #{kind} :#{action} has no authorize! call or matching Ability rule"
          end
        end
      end

      issues
    end

    assert_empty violations, violations.join("\n")
  end

  test "tenant jobs inherit from ApplicationJob except allowlisted orchestrators" do
    allowed_superclasses = %w[ApplicationJob BaseJob Scheduled::BaseJob]
    violations = Dir[Rails.root.join("app/jobs/**/*.rb")].sort.filter_map do |file|
      relative = Pathname.new(file).relative_path_from(Rails.root).to_s
      next if CROSS_TENANT_ORCHESTRATOR_JOBS.include?(relative)

      source = File.read(file)
      match = source.match(/class\s+\S+\s*<\s*(\S+)/)
      next unless match
      next if allowed_superclasses.include?(match[1])

      "#{relative}: inherits #{match[1]} instead of ApplicationJob"
    end

    assert_empty violations, violations.join("\n")
  end

  private

  def registered_resource_class(source)
    resource = source[/ActiveAdmin\.register\s+([\w:]+)/, 1]
    return unless resource

    namespace = source[/\A(?:#.*\n|\s)*(?:class|module)\s+([\w:]+)/, 1]
    if namespace && !resource.include?("::")
      "#{namespace}::#{resource}"
    else
      resource
    end
  end

  def ability_rule_for?(ability_source, action, resource_class)
    if resource_class
      ability_source.match?(/^\s*can\s+:#{Regexp.escape(action)}\b[^\n]*\b#{Regexp.escape(resource_class)}\b/)
    else
      ability_source.match?(/^\s*can\s+:#{Regexp.escape(action)}\b/)
    end
  end
end
