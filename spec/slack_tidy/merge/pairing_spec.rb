# frozen_string_literal: true

RSpec.describe SlackTidy::Merge::Pairing do
  let(:config) { SlackTidy::Config.load(env: {}) }

  def channel(id, name, count = 3) = SlackTidy::Channel.new(id: id, name: name, member_count: count)

  describe ".name_similarity" do
    it "rewards a shared prefix and compares stems" do
      expect(described_class.name_similarity("proj-apollo", "proj-apollo-dev")).to be > 0.6
      expect(described_class.name_similarity("proj-apollo", "team-lunch")).to be < 0.3
      expect(described_class.name_similarity("same", "same")).to eq(1.0)
    end

    it "computes the Levenshtein distance" do
      expect(described_class.levenshtein("kitten", "sitting")).to eq(3)
      expect(described_class.levenshtein("", "abc")).to eq(3)
    end
  end

  describe "#pairs" do
    let(:channels) { [channel("A", "proj-apollo", 4), channel("B", "proj-apollo-dev", 3), channel("C", "team-lunch", 2)] }
    let(:members) { { "A" => %w[u1 u2 u3 u4], "B" => %w[u1 u2 u3], "C" => %w[u8 u9] } }

    it "computes jaccard and containment and keeps pairs above the threshold" do
      pairs = described_class.new(config, channels: channels, members: members).pairs
      expect(pairs.size).to eq(1)
      expect(pairs.first.metrics).to include("member_jaccard" => 0.75, "member_containment" => 1.0)
      expect(pairs.first.key).to eq(%w[A B])
    end

    it "uses tags only when asked, and marks unknown metrics nil instead of zero" do
      tags = { "A" => %w[apollo launch], "C" => %w[lunch] }
      with = described_class.new(config, channels: channels, members: {}, tags: tags).metrics_for("A", "B")
      expect(with["member_jaccard"]).to be_nil
      expect(with["tag_jaccard"]).to be_nil
      with_tags = described_class.new(config, channels: channels, members: members, tags: { "A" => %w[x y], "B" => %w[y] }).metrics_for("A", "B")
      expect(with_tags["tag_jaccard"]).to eq(0.5)
      scorer = described_class.new(config, channels: channels, members: members, tags: { "A" => %w[x], "B" => %w[y] }, use_tags: false)
      expect(scorer.score(scorer.metrics_for("A", "B"))).to be > 0.5
    end

    it "falls back to names when members are unknown" do
      pairs = described_class.new(config, channels: channels, members: {}).pairs
      expect(pairs.map(&:key)).to eq([%w[A B]])
    end

    it "finds high-overlap pairs with unrelated names through the member index" do
      chans = [channel("A", "alpha", 3), channel("B", "omega", 3)]
      pairs = described_class.new(config, channels: chans, members: { "A" => %w[u1 u2 u3], "B" => %w[u1 u2 u3] }).pairs
      expect(pairs.size).to eq(1)
    end
  end

  describe SlackTidy::Merge::Clustering do
    def pair(a, b, score) = SlackTidy::Merge::Pair.new(a: a, b: b, metrics: {}, score: score)

    it "groups connected pairs" do
      clusters = described_class.build([pair("A", "B", 0.9), pair("B", "C", 0.8), pair("X", "Y", 0.5)], 6)
      expect(clusters.map(&:ids)).to contain_exactly(%w[A B C], %w[X Y])
    end

    it "splits oversized clusters by dropping the weakest edges" do
      pairs = [pair("A", "B", 0.9), pair("B", "C", 0.2), pair("C", "D", 0.9), pair("D", "E", 0.85)]
      clusters = described_class.build(pairs, 3)
      expect(clusters.map(&:ids)).to contain_exactly(%w[A B], %w[C D E])
    end
  end
end
