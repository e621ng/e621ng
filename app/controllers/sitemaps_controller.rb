# frozen_string_literal: true

class SitemapsController < ApplicationController
  def index
    send_sitemap(SitemapBuilder.new.index)
  end

  def static
    data = SitemapGeneratorJob.read("static.xml.gz")
    if data.nil?
      # Not generated since the key was lost (or first deploy); the job's lock dedupes repeat hits
      # No argument on the primary site, matching the cron run's lock
      SitemapGeneratorJob.perform_async(*[CurrentSite.cache_key].compact)
      return head(404)
    end

    send_sitemap(data)
  end

  def forum_topics
    send_sitemap(SitemapBuilder.new.forum_topics(params[:chunk].to_i))
  end

  private

  def send_sitemap(data)
    return head(404) if data.nil?

    expires_in SitemapBuilder::TTL, public: true
    return unless stale?(etag: data, public: true)

    send_data data, type: "application/gzip", disposition: "inline"
  end
end
