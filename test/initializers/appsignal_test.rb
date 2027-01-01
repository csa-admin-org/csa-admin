# frozen_string_literal: true

require "test_helper"

class AppsignalTest < ActiveSupport::TestCase
  test "does not send session data or job arguments" do
    config = Appsignal.config

    refute config[:send_session_data]
    refute config[:send_function_parameters]
  end

  test "request samples omit path headers that can carry tokens" do
    headers = Appsignal.config[:request_headers]

    assert_not_includes headers, "PATH_INFO"
    assert_not_includes headers, "REQUEST_PATH"
    assert_includes headers, "REQUEST_METHOD"
  end

  test "filters personal data keys with an exact match" do
    keys = Appsignal.config[:filter_parameters]

    assert_includes keys, "iban"
    assert_includes keys, "From"
    assert_includes keys, "HtmlBody"
  end

  test "ignores missing-record job deserialization errors without ignoring transient ones" do
    ignored = Appsignal.config[:ignore_errors]

    assert_includes ignored, "ActiveJob::DeserializationError::RecordNotFound"
    assert_not_includes ignored, "ActiveJob::DeserializationError"
  end

  test "sets revision from Rails.app.revision in production" do
    with_env("APP_REVISION" => nil, "KAMAL_VERSION" => nil) do
      Rails.app.stub(:revision, "abc123def456") do
        config = load_appsignal_config(env: "production")

        assert_equal "abc123def456", config[:revision]
      end
    end
  end

  test "leaves revision nil in production when Rails.app.revision is absent" do
    with_env("APP_REVISION" => nil, "KAMAL_VERSION" => nil) do
      Rails.app.stub(:revision, nil) do
        config = load_appsignal_config(env: "production")

        assert_nil config[:revision]
      end
    end
  end

  test "does not read Rails.app.revision outside production" do
    with_env("APP_REVISION" => nil, "KAMAL_VERSION" => nil) do
      %w[development test].each do |env|
        Rails.app.stub(:revision, -> { flunk "Rails.app.revision should not be called in #{env}" }) do
          config = load_appsignal_config(env: env)

          refute config[:active]
          assert_nil config[:revision]
        end
      end
    end
  end

  private

  def load_appsignal_config(env:)
    config = Appsignal::Config.new(Rails.root, env, load_yaml_file: false)
    dsl = Appsignal::Config::ConfigDSL.new(config)

    with_rails_env(env) do
      Appsignal.stub(:configure, ->(&block) { block.call(dsl) }) do
        load Rails.root.join("config/appsignal.rb")
      end
    end

    config.merge_dsl_options(dsl.dsl_options)
    config
  end
end
