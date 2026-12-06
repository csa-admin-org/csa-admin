# frozen_string_literal: true

require "test_helper"

class FrenchPunctuationTest < ActiveSupport::TestCase
  SPACED_DOUBLE_PUNCTUATION = /[ \u00A0\u202F](?:[:;?]|!(?!\[))/

  test "French handbook and update copy follows Swiss punctuation" do
    violations = french_content_files.flat_map { |file| content_violations(file) }

    assert_empty violations, violations.join("\n")
  end

  private

  def french_content_files
    Dir[Rails.root.join("app/views/**/*.fr.md.erb")]
  end

  def content_violations(file)
    in_fence = false

    File.readlines(file).each_with_index.filter_map do |line, index|
      if line.lstrip.match?(/\A(?:```|~~~)/)
        in_fence = !in_fence
        next
      end
      next if in_fence

      text = line.gsub(/<%.*?%>/, "CODE").gsub(/`[^`]*`/, "CODE").gsub("![", "IMAGE[")
      violation(file, index + 1, text) if text.match?(SPACED_DOUBLE_PUNCTUATION)
    end
  end

  def violation(file, location, value)
    "#{Pathname.new(file).relative_path_from(Rails.root)}:#{location}: #{value.strip}"
  end
end
