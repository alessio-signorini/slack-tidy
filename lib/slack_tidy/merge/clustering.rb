# frozen_string_literal: true

module SlackTidy
  module Merge
    Cluster = Struct.new(:ids, :pairs, keyword_init: true)

    # Union-find over the kept pairs; clusters above max_size are split by dropping their weakest edges.
    module Clustering
      module_function

      def build(pairs, max_size)
        queue = components(pairs)
        result = []
        until queue.empty?
          cluster = queue.shift
          if cluster.ids.size <= max_size
            result << cluster
          else
            weakest = cluster.pairs.min_by(&:score)
            queue.concat(components(cluster.pairs - [weakest]))
          end
        end
        result
      end

      def components(pairs)
        parent = {}
        find = lambda do |x|
          parent[x] ||= x
          parent[x] = find.call(parent[x]) unless parent[x] == x
          parent[x]
        end
        pairs.each { |p| parent[find.call(p.a)] = find.call(p.b) }
        pairs.group_by { |p| find.call(p.a) }.values.map do |ps|
          Cluster.new(ids: ps.flat_map { |p| [p.a, p.b] }.uniq.sort, pairs: ps)
        end
      end
    end
  end
end
