# frozen_string_literal: true

class Demo::PageVisit < ApplicationRecord
  self.table_name = "demo_page_visits"

  MEANINGLESS_PAGE_KEYS = %w[dashboard#index].freeze

  belongs_to :admin
  belongs_to :session

  validates :path, :controller_name, :action_name, :page_key, :status, presence: true

  scope :recent, -> { where(created_at: 30.days.ago..) }
  scope :meaningful, -> { where.not(page_key: MEANINGLESS_PAGE_KEYS) }

  def self.page_key_for(controller_path, action_name)
    "#{controller_path}##{action_name}"
  end
end
