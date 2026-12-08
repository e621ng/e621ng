# frozen_string_literal: true

require "rails_helper"

RSpec.describe Wrapped::ReportBuilder do
  include_context "as admin"

  let(:user) { create(:user, time_zone: "UTC") }
  let(:boundary) { Danbooru.config.wrapped_period_boundary }
  let(:period_start) { Time.utc(2025, boundary[:month], boundary[:day]) }
  let(:period_end) { Time.utc(2026, boundary[:month], boundary[:day]) }
  # After the 2026 Wrapped year ended.
  let(:now) { period_end + 5.days }

  def fav(post, at)
    Favorite.create!(user: user, post: post).tap { |f| f.update_columns(created_at: at) }
  end

  def build(year = 2026)
    described_class.new(user.reload, year, now: now).build
  end

  describe ".period_for" do
    it "runs from the configured boundary in the previous year to the one in the given year, UTC" do
      expect(described_class.period_for(2026)).to eq([period_start, period_end])
    end
  end

  describe "period boundaries" do
    it "includes the start instant and excludes the end instant" do
      fav(create(:post), period_start - 1.second)
      fav(create(:post), period_start)
      fav(create(:post), period_end - 1.second)
      fav(create(:post), period_end)

      report = build
      expect(report[:final]).to be true
      expect(report[:favorites][:count]).to eq(2)
      expect(report[:favorites][:previous_count]).to eq(1)
      expect(report[:favorites][:first][:favorited_at]).to eq(period_start.iso8601)
    end

    it "marks a report built before the period ends as a preview and only counts activity so far" do
      fav(create(:post), Time.utc(2026, 3, 1))
      report = described_class.new(user, 2026, now: Time.utc(2026, 6, 1)).build
      expect(report[:final]).to be false
      expect(report[:favorites][:count]).to eq(1)
    end
  end

  describe "time-zone buckets" do
    let(:user) { create(:user, time_zone: "Tokyo") } # UTC+9, no DST

    it "buckets by the user's local time" do
      # 2026-03-01 20:00 UTC is Monday 2026-03-02 05:00 in Tokyo.
      fav(create(:post), Time.utc(2026, 3, 1, 20))
      favorites = build[:favorites]
      expect(favorites[:by_hour][5]).to eq(1)
      expect(favorites[:by_weekday][1]).to eq(1)
      expect(favorites[:by_month][2]).to eq(1)
      expect(favorites[:busiest_day]).to eq(date: "2026-03-02", count: 1)
      expect(build[:time_zone]).to eq("Asia/Tokyo")
    end
  end

  describe "streaks and activity" do
    it "finds the longest run of consecutive days" do
      [1, 2, 3, 10].each { |day| fav(create(:post), Time.utc(2026, 5, day, 12)) }
      favorites = build[:favorites]
      expect(favorites[:longest_streak]).to eq(days: 3, start: "2026-05-01", end: "2026-05-03")
      expect(favorites[:active_days]).to eq(4)
    end

    it "splits ratings" do
      fav(create(:post, rating: "s"), Time.utc(2026, 5, 1))
      fav(create(:post, rating: "e"), Time.utc(2026, 5, 1))
      fav(create(:post, rating: "e"), Time.utc(2026, 5, 2))
      expect(build[:favorites][:rating_split]).to eq(s: 1, q: 0, e: 2)
    end
  end

  describe "imagery" do
    it "never exposes images of posts with blacklisted tags, and leaves those tags out of the lists" do
      bad = create(:post, tag_string: "gore common_tag", score: 100)
      good = create(:post, tag_string: "common_tag", score: 1)
      fav(bad, Time.utc(2026, 5, 1))
      fav(good, Time.utc(2026, 5, 2))

      favorites = build[:favorites]
      expect(favorites[:top_posts].pluck(:id)).to eq([good.id])
      expect(favorites[:first][:post]).to include(id: bad.id, image_allowed: false, preview_url: nil, sample_url: nil)
      general = favorites[:top_tags]["0"].pluck(:name)
      expect(general).to include("common_tag")
      expect(general).not_to include("gore")
      expect(favorites[:top_tags]["0"].find { |t| t[:name] == "common_tag" }[:example_post][:id]).to eq(good.id)
    end

    it "gives deleted posts no image" do
      post = create(:deleted_post)
      fav(post, Time.utc(2026, 5, 1))
      expect(build[:favorites][:first][:post]).to include(is_deleted: true, image_allowed: false, preview_url: nil)
    end

    it "respects the user's own blacklist" do
      user.update_columns(blacklisted_tags: "hidden_tag\nrating:e")
      hidden = create(:post, tag_string: "hidden_tag x", rating: "s")
      explicit = create(:post, tag_string: "x", rating: "e")
      shown = create(:post, tag_string: "x", rating: "s")
      [hidden, explicit, shown].each_with_index { |p, i| fav(p, Time.utc(2026, 5, 1 + i)) }
      expect(build[:favorites][:top_posts].pluck(:id)).to eq([shown.id])
    end

    it "returns absolute image URLs" do
      fav(create(:post), Time.utc(2026, 5, 1))
      expect(build[:favorites][:first][:post][:preview_url]).to start_with("http")
    end
  end

  describe "top tags" do
    it "drops a general tag when a listed tag that implies it covers it" do
      create(:active_tag_implication, antecedent_name: "fox", consequent_name: "canine")
      3.times { |i| fav(create(:post, tag_string: "species:fox species:canine"), Time.utc(2026, 5, 1 + i)) }
      fav(create(:post, tag_string: "species:wolf species:canine"), Time.utc(2026, 5, 9))

      species = build[:favorites][:top_tags]["5"].pluck(:name)
      expect(species).to include("fox")
      expect(species).not_to include("canine")
    end

    it "drops umbrella tags that are spread over several listed children" do
      create(:active_tag_implication, antecedent_name: "fox", consequent_name: "mammal")
      create(:active_tag_implication, antecedent_name: "wolf", consequent_name: "mammal")
      create(:active_tag_implication, antecedent_name: "otter", consequent_name: "mammal")
      %w[fox wolf otter].each_with_index do |species, i|
        3.times { |j| fav(create(:post, tag_string: "species:#{species} species:mammal"), Time.utc(2026, 5, 1 + (i * 3) + j)) }
      end

      species = build[:favorites][:top_tags]["5"].pluck(:name)
      expect(species).to include("fox", "wolf", "otter")
      expect(species).not_to include("mammal")
    end

    it "keeps a parent tag when its only listed child is marginal" do
      create(:active_tag_implication, antecedent_name: "fennec", consequent_name: "fox")
      fav(create(:post, tag_string: "species:fennec species:fox"), Time.utc(2026, 5, 1))
      11.times { |i| fav(create(:post, tag_string: "species:fox"), Time.utc(2026, 6, 1 + i)) }

      expect(build[:favorites][:top_tags]["5"].pluck(:name)).to include("fox")
    end

    it "excludes meta artist tags" do
      fav(create(:post, tag_string: "artist:conditional_dnp artist:real_artist"), Time.utc(2026, 5, 1))
      expect(build[:favorites][:top_tags]["1"].pluck(:name)).to eq(["real_artist"])
    end
  end

  describe "other sections" do
    it "counts votes, uploads and contributions within the period" do
      upload = create(:post, uploader: user, fav_count: 7, score: 5)
      upload.update_columns(created_at: Time.utc(2026, 2, 1))
      create(:post, uploader: user).update_columns(created_at: Time.utc(2024, 2, 1))
      voted = create(:post)
      PostVote.insert_all([
        { post_id: voted.id, user_id: user.id, score: 1, created_at: Time.utc(2026, 4, 1), updated_at: Time.utc(2026, 4, 1) },
        { post_id: upload.id, user_id: user.id, score: -1, created_at: Time.utc(2024, 4, 1), updated_at: Time.utc(2024, 4, 1) },
      ])
      create(:comment, creator: user, creator_ip_addr: "127.0.0.1").update_columns(created_at: Time.utc(2026, 1, 5), score: 3)

      report = build
      expect(report[:votes]).to include(up: 1, down: 0)
      expect(report[:votes][:by_month][3]).to eq(1)
      expect(report[:uploads]).to include(count: 1, fav_total: 7, score_total: 5)
      expect(report[:uploads][:top].pluck(:id)).to eq([upload.id])
      expect(report[:contributions]).to include(comments: 1, comment_score_total: 3)
      expect(report[:categories]).to include("0" => "general", "5" => "species")
    end

    it "counts versions by updated_at and created content by created_at" do
      inside = Time.utc(2026, 3, 1)
      outside = Time.utc(2024, 3, 1)
      create(:wiki_page_version).update_columns(updater_id: user.id, created_at: outside, updated_at: inside)
      create(:wiki_page_version).update_columns(updater_id: user.id, created_at: inside, updated_at: outside)
      # Edited during the period but created before it: not a blip of this year.
      create(:blip).update_columns(creator_id: user.id, created_at: outside, updated_at: inside)
      create(:blip).update_columns(creator_id: user.id, created_at: inside, updated_at: outside)

      expect(build[:contributions]).to include(wiki_edits: 1, blips: 1)
    end
  end
end
