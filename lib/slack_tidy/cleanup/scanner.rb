# frozen_string_literal: true

require "json"

module SlackTidy
  module Cleanup
    # `cleanup scan`: the channel inventory with member counts. Rules run over the cached snapshot.
    class Scanner
      SCAN = "cleanup"

      def initialize(context)
        @ctx = context
      end

      def run
        inventory = Slack::Inventory.new(@ctx.client, @ctx.capabilities).fetch
        @ctx.store.prune_channels(inventory.channels.map(&:id))
        inventory.channels.each { |c| @ctx.store.save_channel(c) }
        @ctx.store.finish_scan(SCAN)
        @ctx.cache.set_meta("scan.#{SCAN}.notes", JSON.generate(inventory.notes))
        inventory
      end
    end
  end
end
