# frozen_string_literal: true

require "rails_helper"

RSpec.describe SitemapsController do
  # Dev and test share Redis DB 0; keep the cache in memory
  let(:redis_store) { {} }

  before do
    allow(Cache.redis).to receive(:get) { |key| redis_store[key] }
    allow(Cache.redis).to receive(:set) { |key, value, **| redis_store[key] = value }
  end

  def forum_topic
    category = create(:forum_category, can_view: UserLevel::ANONYMOUS)
    CurrentUser.scoped(create(:user), "127.0.0.1") { create(:forum_topic, category_id: category.id) }
  end

  def body_xml
    ActiveSupport::Gzip.decompress(response.body)
  end

  describe "GET /sitemap.xml.gz" do
    it "serves the gzipped index" do
      get sitemap_path

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/gzip")
      expect(response.headers["Cache-Control"]).to include("public")
      expect(body_xml).to include("<sitemapindex").and include("/sitemaps/static.xml.gz")
    end

    it "lists the chunk holding a visible forum topic" do
      topic = forum_topic

      get sitemap_path
      expect(body_xml).to include("/sitemaps/forum_topics/#{topic.id / SitemapBuilder::CHUNK_SIZE}.xml.gz")
    end

    it "returns 304 for a matching ETag" do
      get sitemap_path
      etag = response.headers["ETag"]

      get sitemap_path, headers: { "If-None-Match" => etag }
      expect(response).to have_http_status(:not_modified)
    end
  end

  describe "GET /sitemaps/forum_topics/:chunk.xml.gz" do
    it "serves the chunk's topics" do
      topic = forum_topic

      get forum_topics_sitemap_path(topic.id / SitemapBuilder::CHUNK_SIZE)
      expect(response).to have_http_status(:ok)
      expect(body_xml).to include("<urlset").and include("/forum_topics/#{topic.id}</loc>")
    end

    it "returns 404 for an empty chunk" do
      get forum_topics_sitemap_path(999_999)
      expect(response).to have_http_status(:not_found)
    end

    it "does not route a non-numeric chunk" do
      get "/sitemaps/forum_topics/abc.xml.gz"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /sitemaps/static.xml.gz" do
    it "serves the stored sitemap" do
      data = ActiveSupport::Gzip.compress("<urlset/>")
      allow(SitemapGeneratorJob).to receive(:read).with("static.xml.gz").and_return(data)

      get static_sitemap_path
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/gzip")
      expect(response.body.b).to eq(data.b)
    end

    it "returns 404 and regenerates when no sitemap is stored" do
      allow(SitemapGeneratorJob).to receive(:read).with("static.xml.gz").and_return(nil)

      expect { get static_sitemap_path }.to enqueue_sidekiq_job(SitemapGeneratorJob)
      expect(response).to have_http_status(:not_found)
    end

    it "does not regenerate when a sitemap is stored" do
      allow(SitemapGeneratorJob).to receive(:read).with("static.xml.gz").and_return("data")

      expect { get static_sitemap_path }.not_to enqueue_sidekiq_job(SitemapGeneratorJob)
    end
  end
end
