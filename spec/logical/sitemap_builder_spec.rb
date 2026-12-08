# frozen_string_literal: true

require "rails_helper"

RSpec.describe SitemapBuilder do
  include_context "as member"

  # Dev and test share Redis DB 0; keep the cache in memory
  let(:redis_store) { {} }
  let(:public_category) { create(:forum_category, can_view: UserLevel::ANONYMOUS) }
  let(:member_category) { create(:forum_category, can_view: UserLevel::MEMBER) }

  before do
    allow(Cache.redis).to receive(:get) { |key| redis_store[key] }
    allow(Cache.redis).to receive(:set) { |key, value, **| redis_store[key] = value }
    stub_const("SitemapBuilder::CHUNK_SIZE", 2)
  end

  def topic(category = public_category, **)
    create(:forum_topic, category_id: category.id, **)
  end

  def gunzip(data)
    ActiveSupport::Gzip.decompress(data)
  end

  def locs(xml)
    xml.scan(%r{<loc>([^<]+)</loc>}).flatten
  end

  def topic_url(topic)
    "https://#{Danbooru.config.hostname}/forum_topics/#{topic.id}"
  end

  def chunk_url(chunk)
    "https://#{Danbooru.config.hostname}/sitemaps/forum_topics/#{chunk}.xml.gz"
  end

  describe "#index" do
    it "lists the static sitemap and one entry per non-empty chunk" do
      topics = Array.new(3) { topic }
      chunks = topics.map { |t| t.id / 2 }.uniq.sort

      xml = gunzip(described_class.new.index)
      expect(xml).to include("<sitemapindex")
      expect(locs(xml)).to eq(["https://#{Danbooru.config.hostname}/sitemaps/static.xml.gz", *chunks.map { |c| chunk_url(c) }])
    end

    it "uses the latest bump in each chunk as its lastmod" do
      stub_const("SitemapBuilder::CHUNK_SIZE", 1_000_000)
      topic.update_columns(last_bumped_at: Time.utc(2019, 1, 1))
      topic.update_columns(last_bumped_at: Time.utc(2020, 1, 1))

      xml = gunzip(described_class.new.index)
      expect(xml).to include("<loc>#{chunk_url(0)}</loc><lastmod>2020-01-01T00:00:00Z</lastmod>")
    end

    it "omits chunks with no visible topics" do
      hidden = topic(member_category)

      expect(locs(gunzip(described_class.new.index))).not_to include(chunk_url(hidden.id / 2))
    end
  end

  describe "#forum_topics" do
    it "lists exactly the visible topics in the chunk's id range" do
      topics = Array.new(4) { topic }
      chunk = topics.first.id / 2
      expected = topics.select { |t| t.id / 2 == chunk }

      xml = gunzip(described_class.new.forum_topics(chunk))
      expect(xml).to include("<urlset")
      expect(locs(xml)).to eq(expected.map { |t| topic_url(t) })
    end

    it "excludes hidden topics and categories anonymous users can't view" do
      stub_const("SitemapBuilder::CHUNK_SIZE", 1_000_000)
      visible = topic
      hidden = topic.tap { |t| t.update_columns(is_hidden: true) }
      restricted = topic(member_category)

      listed = locs(gunzip(described_class.new.forum_topics(0)))
      expect(listed).to eq([topic_url(visible)])
      expect(listed).not_to include(topic_url(hidden), topic_url(restricted))
    end

    it "uses last_bumped_at as lastmod" do
      t = topic
      t.update_columns(last_bumped_at: Time.utc(2012, 3, 4, 5, 6, 7))

      xml = gunzip(described_class.new.forum_topics(t.id / 2))
      expect(xml).to include("<loc>#{topic_url(t)}</loc><lastmod>2012-03-04T05:06:07Z</lastmod>")
    end

    it "returns nil for an empty chunk" do
      expect(described_class.new.forum_topics(999_999)).to be_nil
    end

    it "caches the result in Redis with a TTL" do
      t = topic
      described_class.new.forum_topics(t.id / 2)

      key = described_class.redis_key("forum_topics/#{t.id / 2}.xml.gz", Danbooru.config.hostname)
      expect(Cache.redis).to have_received(:set).with(key, anything, ex: SitemapBuilder::TTL.to_i)
    end

    it "serves from the cache without querying" do
      t = topic
      described_class.new.forum_topics(t.id / 2)
      t.update_columns(is_hidden: true)

      expect(locs(gunzip(described_class.new.forum_topics(t.id / 2)))).to include(topic_url(t))
    end
  end

  context "with an e926 profile" do
    include_context "with e926 site profile"

    it "lists no forum topics on other sites" do
      t = topic

      CurrentSite.with("e926") do
        builder = described_class.new
        expect(locs(gunzip(builder.index))).to eq(["https://e926.net/sitemaps/static.xml.gz"])
        expect(builder.forum_topics(t.id / 2)).to be_nil
      end
    end

    it "caches each site separately" do
      topic
      described_class.new.index
      CurrentSite.with("e926") { described_class.new.index }

      expect(redis_store.keys).to contain_exactly(
        described_class.redis_key("index.xml.gz", Danbooru.config.hostname),
        described_class.redis_key("index.xml.gz", "e926.net"),
      )
    end
  end
end
