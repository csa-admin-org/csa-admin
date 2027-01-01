# frozen_string_literal: true

require "test_helper"
require "open3"
require "yaml"

class RepoHygieneTest < ActiveSupport::TestCase
  FORBIDDEN_TRACKED_PATTERNS = [
    /\At3\.json\z/,
    /\Amise\.local\.toml\z/,
    /\A\.workbench\//,
    /\A\.delta\//,
    /\Atmp\/(?!\.keep\z|pids\/\.keep\z|storage\/\.keep\z)/,
    /\.sqlite3(?:-journal|-wal|-shm)?\z/,
    /\A\.env(?:\.|\z)/,
    /\Aconfig\/master\.key\z/,
    /\Aconfig\/credentials\/test\.key\z/
  ].freeze

  # Short slugs that collide with common natural-language or code words are
  # still checked in tenant-context patterns (TENANT=, --tenant, /:slug/...).
  MIN_BARE_SLUG_LENGTH = 7

  test "does not track local-only agent, env, or temp artifacts" do
    violations = tracked_files.select do |path|
      FORBIDDEN_TRACKED_PATTERNS.any? { |pattern| path.match?(pattern) }
    end

    assert_empty violations, "Forbidden local artifacts tracked in git:\n  #{violations.join("\n  ")}"
  end

  test "does not leak configured production tenant hosts or slugs outside config/tenant.yml" do
    hosts, long_slugs, short_slugs = production_tenant_identifiers
    host_re = Regexp.union(hosts)
    long_slug_re = /\b(?:#{long_slugs.map { |s| Regexp.escape(s) }.join("|")})\b/
    short_slug_group = short_slugs.map { |s| Regexp.escape(s) }.join("|")
    short_context_re = /(?:\bTENANT=(?:[^\s,]*,)*(?:#{short_slug_group})(?:,|\s|"|'|$)|--tenant\s+(?:[^\s,]*,)*(?:#{short_slug_group})(?:,|\s|"|'|$)|\/(?:#{short_slug_group})\/(?:sql|explain|schema|models|blobs)\b)/

    violations = []

    candidate_tracked_files(hosts + long_slugs, include_short_context: short_slugs.any?).each do |relative_path|
      full_path = Rails.root.join(relative_path)
      next unless full_path.file?

      raw = File.binread(full_path)
      next if raw.include?("\x00")

      raw.force_encoding("UTF-8").scrub.each_line.with_index(1) do |line, line_number|
        if line.match?(host_re)
          violations << "#{relative_path}:#{line_number}: production tenant host"
        elsif line.match?(long_slug_re)
          violations << "#{relative_path}:#{line_number}: production tenant slug"
        elsif short_slugs.any? && line.match?(short_context_re)
          violations << "#{relative_path}:#{line_number}: production tenant slug in CLI/tenant context"
        end
      end
    end

    assert_empty violations,
      "Found production tenant identifiers outside config/tenant.yml:\n  #{violations.join("\n  ")}"
  end

  test "docker-entrypoint does not run db:prepare" do
    entrypoint = Rails.root.join("bin/docker-entrypoint").read

    assert_no_match(/\bdb:prepare\b/, entrypoint)
  end

  test "agent docs reference existing repo paths" do
    doc_files = [ "AGENTS.md", "DESIGN.md" ] + Dir[Rails.root.join(".agents/skills/*/SKILL.md")].map { |p|
      Pathname.new(p).relative_path_from(Rails.root).to_s
    }.sort
    path_prefix = /\A(?:\.github\/|\.kamal\/|\.workbench\/|app\/|bin\/|config\/|db\/|docs\/|hotcell\/|lib\/|test\/|(?:AGENTS|DESIGN|GLOSSARY|TRANSLATIONS|README)\.md\z|Gemfile\z)/

    violations = doc_files.flat_map do |relative_doc|
      content = Rails.root.join(relative_doc).read
      content.scan(/`([^`\n]+)`/).flatten.uniq.filter_map do |token|
        next unless token.match?(path_prefix)
        next if token.match?(/[\s*{<>:]|\.\.\./)
        next if Rails.root.join(token).exist?

        "#{relative_doc}: missing referenced path `#{token}`"
      end
    end

    assert_empty violations, violations.join("\n")
  end

  private

  def candidate_tracked_files(fixed_terms, include_short_context:)
    candidates = []
    if fixed_terms.any?
      stdout, status = Open3.capture2(
        "git", "-C", Rails.root.to_s, "grep", "-I", "-l", "-F", "-f", "-", "--", ".", ":!config/tenant.yml",
        stdin_data: fixed_terms.join("\n"))
      raise "git grep failed" unless [ 0, 1 ].include?(status.exitstatus)
      candidates.concat(stdout.lines.map(&:chomp))
    end
    if include_short_context
      stdout, status = Open3.capture2(
        "git", "-C", Rails.root.to_s, "grep", "-I", "-l", "-E",
        "TENANT=|--tenant[[:space:]]+|/[^/]+/(sql|explain|schema|models|blobs)",
        "--", ".", ":!config/tenant.yml")
      raise "git grep failed" unless [ 0, 1 ].include?(status.exitstatus)
      candidates.concat(stdout.lines.map(&:chomp))
    end
    candidates.uniq
  end

  def tracked_files
    @tracked_files ||= begin
      stdout, status = Open3.capture2("git", "-C", Rails.root.to_s, "ls-files")
      raise "git ls-files failed" unless status.success?

      stdout.lines.map(&:chomp)
    end
  end

  def production_tenant_identifiers
    config = YAML.load_file(Rails.root.join("config/tenant.yml"), aliases: true)
    hosts = []
    slugs = []

    config.each_value do |tenants|
      next unless tenants.is_a?(Hash)

      tenants.each do |slug, attrs|
        name = slug.to_s
        next if %w[acme beta].include?(name) || name.start_with?("demo-")

        slugs << name
        next unless attrs.is_a?(Hash)

        hosts << attrs["admin_host"].to_s if attrs["admin_host"]
        hosts << attrs["members_host"].to_s if attrs["members_host"]
        Array(attrs["aliases"]).each { |a| slugs << a.to_s }
      end
    end

    slugs = slugs.uniq.sort_by { |s| -s.length }
    long_slugs, short_slugs = slugs.partition { |s| s.length >= MIN_BARE_SLUG_LENGTH }
    [ hosts.uniq.sort_by { |h| -h.length }, long_slugs, short_slugs ]
  end
end
