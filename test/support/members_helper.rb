# frozen_string_literal: true

module MembersHelper
  @member_seq = 0

  def self.next_seq
    @member_seq += 1
  end

  def build_member(attributes = {})
    n = MembersHelper.next_seq
    Member.new({
      name: "Member #{n}",
      emails: "member-#{n}a@example.test, member-#{n}b@example.test",
      phones: format("+41 79 %03d %02d %02d", 100 + ((n / 100) % 900), 10 + ((n / 10) % 90), 10 + (n % 90)),
      street: "Street #{n}",
      city: "City #{n}",
      zip: format("%04d", 1000 + (n % 8999)),
      annual_fee: Current.org.annual_fee
    }.merge(attributes))
  end

  def create_member(attributes = {})
    build_member(attributes).tap(&:save!)
  end

  # Creates an inactive member with a session, ready to be discarded.
  # Useful for testing discard and anonymization flows.
  def discardable_member
    member = create_member
    member.update_columns(state: "inactive")
    member.sessions.create!(
      email: member.emails_array.first,
      remote_addr: "127.0.0.1",
      user_agent: "Test Agent")
    member
  end
end
