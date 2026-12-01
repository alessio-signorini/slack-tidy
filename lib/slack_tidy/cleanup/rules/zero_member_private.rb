# frozen_string_literal: true

module SlackTidy
  module Cleanup
    module Rules
      # A private channel with no members, or none besides slack-tidy's own bot.
      class ZeroMemberPrivate
        def id = "zero_member_private"
        def description = "Private channels with zero members"

        # Bots only see private channels they are in, so finding empty ones needs the admin token.
        def required_capabilities = [:admin]

        def candidates(snapshot)
          snapshot.channels.filter_map do |channel|
            next unless channel.private? && !channel.member_count.nil?

            real_members = channel.member_count - (channel.is_member ? 1 : 0)
            next unless real_members <= 0

            Candidate.new(channel: channel, rule_id: id, reason: "private channel with 0 members",
                          evidence: { member_count: channel.member_count, bot_is_member: channel.is_member ? true : false })
          end
        end
      end
    end
  end
end
