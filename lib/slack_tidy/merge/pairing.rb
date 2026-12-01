# frozen_string_literal: true

module SlackTidy
  module Merge
    Pair = Struct.new(:a, :b, :metrics, :score, keyword_init: true) do
      def key = [a, b].sort
      def other(id) = id == a ? b : a
    end

    # Candidate pairs from code only: member overlap, tag overlap and name similarity (§9.2 step 2).
    class Pairing
      MAX_GROUP = 400
      MAX_USER_CHANNELS = 300

      # channels: [Channel]; members: {id => [user ids]}; tags: {id => [tags]}
      def initialize(config, channels:, members:, tags: {}, use_tags: true)
        @config = config
        @channels = channels.to_h { |c| [c.id, c] }
        @members = members.transform_values(&:to_set)
        @tags = use_tags ? tags : {}
        @weights = config["merge.weights"].dup
        @weights["tag_jaccard"] = 0.0 unless use_tags
      end

      def pairs
        threshold = @config["merge.pair_threshold"]
        candidate_keys.filter_map do |a, b|
          metrics = metrics_for(a, b)
          score = score(metrics)
          Pair.new(a: a, b: b, metrics: metrics, score: score) if score >= threshold
        end.sort_by { |p| -p.score }
      end

      def metrics_for(a_id, b_id)
        set_a = @members[a_id]
        set_b = @members[b_id]
        inter = set_a && set_b ? (set_a & set_b).size : nil
        union = set_a && set_b ? (set_a | set_b).size : nil
        {
          "member_jaccard" => inter && (union.zero? ? 0.0 : inter.fdiv(union)),
          "member_containment" => inter && ([set_a.size, set_b.size].min.zero? ? 0.0 : inter.fdiv([set_a.size, set_b.size].min)),
          "tag_jaccard" => tag_jaccard(a_id, b_id),
          "name_similarity" => self.class.name_similarity(@channels[a_id].name, @channels[b_id].name)
        }
      end

      # Weighted sum over the metrics we know, renormalized so unknown ones do not drag the score down.
      def score(metrics)
        known = metrics.compact.select { |k, _| @weights[k].to_f.positive? }
        total = known.keys.sum { |k| @weights[k] }
        return 0.0 if total.zero?

        known.sum { |k, v| @weights[k] * v } / total
      end

      def self.name_similarity(name_a, name_b)
        pa = prefix(name_a)
        pb = prefix(name_b)
        shared = pa && pa == pb
        stem_a = shared ? name_a.sub(/\A#{Regexp.escape(pa)}[-_]/, "") : name_a
        stem_b = shared ? name_b.sub(/\A#{Regexp.escape(pb)}[-_]/, "") : name_b
        longest = [stem_a.length, stem_b.length].max
        lev = longest.zero? ? 1.0 : 1.0 - levenshtein(stem_a, stem_b).fdiv(longest)
        shared ? [0.4 + (0.6 * lev), 1.0].min : lev
      end

      def self.prefix(name)
        segments = name.to_s.split(/[-_]/)
        segments.size > 1 ? segments.first : nil
      end

      def self.levenshtein(str_a, str_b)
        return str_b.length if str_a.empty?
        return str_a.length if str_b.empty?

        prev = (0..str_b.length).to_a
        str_a.each_char.with_index(1) do |ca, i|
          cur = [i]
          str_b.each_char.with_index(1) do |cb, j|
            cur << [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca == cb ? 0 : 1)].min
          end
          prev = cur
        end
        prev.last
      end

      private

      def tag_jaccard(a_id, b_id)
        ta = @tags[a_id]
        tb = @tags[b_id]
        return nil if ta.nil? || tb.nil? || (ta.empty? && tb.empty?)

        (ta & tb).size.fdiv((ta | tb).size)
      end

      # Avoids O(n^2): group by shared tag or name prefix, then add the top-K channels by member overlap.
      def candidate_keys
        keys = Set.new
        group_by_tag.each_value { |ids| add_group(keys, ids) }
        group_by_prefix.each_value { |ids| add_group(keys, ids) }
        overlap_candidates(keys)
        keys
      end

      def add_group(keys, ids)
        return if ids.size > MAX_GROUP

        ids.sort.combination(2) { |a, b| keys << [a, b] }
      end

      def group_by_tag
        @tags.each_with_object(Hash.new { |h, k| h[k] = [] }) { |(id, tags), acc| tags.each { |t| acc[t] << id } }
      end

      def group_by_prefix
        @channels.each_with_object(Hash.new { |h, k| h[k] = [] }) do |(id, c), acc|
          prefix = self.class.prefix(c.name)
          acc[prefix] << id if prefix
        end
      end

      def overlap_candidates(keys)
        index = Hash.new { |h, k| h[k] = [] }
        @members.each { |id, set| set.each { |u| index[u] << id } }
        top_k = @config["merge.top_k_overlap"]
        @members.each do |id, set|
          counts = Hash.new(0)
          set.each do |user|
            others = index[user]
            next if others.size > MAX_USER_CHANNELS

            others.each { |other| counts[other] += 1 unless other == id }
          end
          best = counts.max_by(top_k) { |other, n| n.fdiv([set.size, @members[other].size].min) }
          best.map(&:first).each { |other| keys << [id, other].sort }
        end
      end
    end
  end
end
