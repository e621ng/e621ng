# frozen_string_literal: true

require "rails_helper"

#              forum_topics GET    /forum_topics(.:format)                          forum_topics#index
#                           POST   /forum_topics(.:format)                          forum_topics#create
#           new_forum_topic GET    /forum_topics/new(.:format)                      forum_topics#new
#          edit_forum_topic GET    /forum_topics/:id/edit(.:format)                 forum_topics#edit
#               forum_topic GET    /forum_topics/:id(.:format)                      forum_topics#show
#          forum_topic_post GET    /forum_topics/:id/posts/:post_id(.:format)       forum_topics#show_post
#        latest_forum_topic GET    /forum_topics/:id/latest(.:format)               forum_topics#latest
#                           PATCH  /forum_topics/:id(.:format)                      forum_topics#update
#                           DELETE /forum_topics/:id(.:format)                      forum_topics#destroy
#          hide_forum_topic POST   /forum_topics/:id/hide(.:format)                 forum_topics#hide
#        unhide_forum_topic POST   /forum_topics/:id/unhide(.:format)               forum_topics#unhide
#     subscribe_forum_topic POST   /forum_topics/:id/subscribe(.:format)            forum_topics#subscribe
#   unsubscribe_forum_topic POST   /forum_topics/:id/unsubscribe(.:format)          forum_topics#unsubscribe
# mark_all_as_read_forum_topics POST /forum_topics/mark_all_as_read(.:format)       forum_topics#mark_all_as_read
RSpec.describe ForumTopicsController do
  let(:user) { RSpec::Mocks.with_temporary_scope { create(:user) } }
  let(:mod) { create(:moderator_user) }
  let(:janitor) { create(:janitor_user) }
  let(:admin) { create(:admin_user) }
  let(:forum_topic) do
    CurrentUser.scoped(user) { create(:forum_topic, title: "my forum topic") }
  end

  around { |example| CurrentUser.scoped(user) { example.run } }

  # forum_topics GET /forum_topics(.:format) forum_topics#index
  describe "index action" do
    before { forum_topic }

    it "lists all visible topics (HTML)" do
      sign_in_as user
      get forum_topics_path
      expect(response).to have_http_status(:success)
      assert_select "a.forum-post-link", text: forum_topic.title
    end

    it "batches the hidden post counts for Accept: */* requests" do
      CurrentUser.scoped(user) { create(:forum_topic) }
      sign_in_as user

      queries = []
      callback = ->(*, payload) { queries << payload[:sql] if payload[:sql].include?("COUNT(*)") && payload[:sql].include?("forum_posts") }
      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        get forum_topics_path, headers: { "Accept" => "*/*" }
      end

      expect(response).to have_http_status(:success)
      expect(queries).to contain_exactly(a_string_including("GROUP BY"))
    end

    it "lists all visible topics (JSON)" do
      sign_in_as user
      get forum_topics_path(format: :json)
      expect(response).to have_http_status(:success)
      expect(response.parsed_body.pluck("id")).to include(forum_topic.id)
    end

    it "excludes topics in categories above the user's view level" do
      hidden_category = create(:forum_category, can_view: UserLevel::MODERATOR)
      hidden_topic = CurrentUser.scoped(mod) { create(:forum_topic, category: hidden_category) }

      sign_in_as user
      get forum_topics_path(format: :json)
      expect(response.parsed_body.pluck("id")).not_to include(hidden_topic.id)
    end

    it "filters by title_matches (wildcard)" do
      other_topic = CurrentUser.scoped(user) { create(:forum_topic, title: "completely different") }

      sign_in_as user
      get forum_topics_path(format: :json), params: { search: { title_matches: "my forum*" } }
      ids = response.parsed_body.pluck("id")
      expect(ids).to include(forum_topic.id)
      expect(ids).not_to include(other_topic.id)
    end

    it "filters by exact title via search[title]" do
      other_topic = CurrentUser.scoped(user) { create(:forum_topic, title: "something else") }

      sign_in_as user
      get forum_topics_path(format: :json), params: { search: { title: "my forum topic" } }
      ids = response.parsed_body.pluck("id")
      expect(ids).to include(forum_topic.id)
      expect(ids).not_to include(other_topic.id)
    end

    it "promotes top-level title_matches param into search[title_matches]" do
      sign_in_as user
      get forum_topics_path(format: :json), params: { title_matches: "my forum*" }
      expect(response).to have_http_status(:success)
      expect(response.parsed_body.pluck("id")).to include(forum_topic.id)
    end

    it "applies sticky-first ordering on HTML requests by default" do
      sticky_topic = CurrentUser.scoped(mod) { create(:forum_topic, title: "sticky topic title") }
      CurrentUser.scoped(user) { create(:forum_topic, title: "normal topic title") }
      CurrentUser.scoped(mod) { sticky_topic.update_columns(is_sticky: true) }

      sign_in_as user
      get forum_topics_path
      expect(response).to have_http_status(:success)
      sticky_pos = response.body.index("sticky topic title")
      normal_pos = response.body.index("normal topic title")
      expect(sticky_pos).to be < normal_pos
    end

    it "links to recently updated topics by default" do
      sign_in_as user
      get forum_topics_path
      assert_select "a[href=?]", forum_topics_path(search: { order: "sticky_updated" }), text: "Show all recently updated topics »"
      assert_select "a", text: "Show only recently bumped topics »", count: 0
    end

    it "links to recently updated topics when ordering by bumped" do
      sign_in_as user
      get forum_topics_path, params: { search: { order: "bumped" } }
      assert_select "a[href=?]", forum_topics_path(search: { order: "sticky_updated" }), text: "Show all recently updated topics »"
    end

    it "links to recently bumped topics when ordering by sticky_updated" do
      sign_in_as user
      get forum_topics_path, params: { search: { order: "sticky_updated" } }
      assert_select "a[href=?]", forum_topics_path, text: "Show only recently bumped topics »"
      assert_select "a", text: "Show all recently updated topics »", count: 0
    end

    it "keeps other search params in the links" do
      category = create(:forum_category)
      sign_in_as user
      get forum_topics_path, params: { search: { category_id: category.id } }
      assert_select "a[href=?]", forum_topics_path(search: { category_id: category.id, order: "sticky_updated" })

      get forum_topics_path, params: { search: { category_id: category.id, order: "sticky_updated" } }
      assert_select "a[href=?]", forum_topics_path(search: { category_id: category.id })
    end
  end

  # forum_topic GET /forum_topics/:id(.:format) forum_topics#show
  describe "show action" do
    it "renders HTML successfully and marks the topic as read" do
      # mark_as_read! may prune the visit immediately if no unread topics remain,
      # so we verify the user's last_forum_read_at is updated instead of the count.
      user.update_columns(last_forum_read_at: 1.hour.ago)
      sign_in_as user
      get forum_topic_path(forum_topic)
      expect(response).to have_http_status(:success)
      expect(user.reload.last_forum_read_at).to be > 1.minute.ago
    end

    it "renders JSON successfully without creating a visit" do
      expect do
        sign_in_as user
        get forum_topic_path(forum_topic, format: :json)
      end.not_to change(ForumTopicVisit, :count)
      expect(response).to have_http_status(:success)
    end

    it "returns 403 for a hidden topic when the user is not staff or creator" do
      forum_topic.update_columns(is_hidden: true)
      other_user = create(:user)
      sign_in_as other_user
      get forum_topic_path(forum_topic)
      expect(response).to have_http_status(:forbidden)
    end

    it "allows staff to view a hidden topic" do
      forum_topic.update_columns(is_hidden: true)
      sign_in_as janitor
      get forum_topic_path(forum_topic)
      expect(response).to have_http_status(:success)
    end

    describe "hidden posts" do
      let!(:hidden) { create(:forum_post, topic_id: forum_topic.id, body: "hidden reply") }

      before { hidden.update_columns(is_hidden: true) }

      it "leaves them out of the page for members" do
        sign_in_as create(:user)
        get forum_topic_path(forum_topic)
        expect(response.body).not_to include("forum_post_#{hidden.id}")
      end

      it "shows them to staff" do
        sign_in_as janitor
        get forum_topic_path(forum_topic)
        expect(response.body).to include("id=\"forum_post_#{hidden.id}\"")
      end
    end

    describe "search engine tags" do
      let(:primary) { "https://#{Danbooru.config.primary_value(:hostname)}" }

      def head_tag(selector, attribute)
        response.parsed_body.at_css(selector)&.[](attribute)
      end

      def breadcrumbs
        node = response.parsed_body.css('script[type="application/ld+json"]').find { |n| n.text.include?("BreadcrumbList") }
        JSON.parse(node.text)["itemListElement"].map { |item| [item["name"], item["item"]] }
      end

      it "puts the topic title first" do
        sign_in_as user
        get forum_topic_path(forum_topic)
        expect(response.parsed_body.at_css("title").text).to eq("my forum topic - Forum - #{Danbooru.config.app_name}")
      end

      it "links the forum, category and topic as breadcrumbs" do
        sign_in_as user
        get forum_topic_path(forum_topic)
        expect(breadcrumbs).to eq([
          ["Forum", "#{primary}/forums"],
          [forum_topic.category.name, "#{primary}/forums/#{forum_topic.category_id}"],
          ["my forum topic", "#{primary}/forum_topics/#{forum_topic.id}"],
        ])
      end

      it "skips a leading quote in the description" do
        forum_topic.original_post.update_columns(body: "[quote]someone else[/quote]\nmy own words")
        sign_in_as user
        get forum_topic_path(forum_topic)
        expect(head_tag('meta[name="description"]', "content")).to eq("my own words")
      end

      context "with several pages" do
        let!(:replies) { Array.new(3) { |i| create(:forum_post, topic_id: forum_topic.id, body: "reply #{i}") } }

        before { allow(Danbooru.config.custom_configuration).to receive(:records_per_page).and_return(2) }

        it "uses the first page without a page number" do
          sign_in_as user
          get forum_topic_path(forum_topic)
          expect(head_tag('link[rel="canonical"]', "href")).to eq("#{primary}/forum_topics/#{forum_topic.id}")
        end

        it "gives later pages their own title, description and canonical" do
          sign_in_as user
          get forum_topic_path(forum_topic, page: 2)
          expect(response.parsed_body.at_css("title").text).to start_with("my forum topic - Page 2 - Forum")
          expect(head_tag('meta[name="description"]', "content")).to eq("reply 1")
          expect(head_tag('link[rel="canonical"]', "href")).to eq("#{primary}/forum_topics/#{forum_topic.id}?page=2")
        end

        it "has no canonical on sequential pages" do
          sign_in_as user
          get forum_topic_path(forum_topic, page: "b#{replies.last.id}")
          expect(response).to have_http_status(:success)
          expect(head_tag('link[rel="canonical"]', "href")).to be_nil
        end
      end

      context "on e926" do
        include_context "with e926 site profile"

        it "points the canonical at the primary site but keeps og:url local" do
          sign_in_as user
          get forum_topic_path(forum_topic), headers: { "X-E6-Site" => "e926" }
          expect(head_tag('link[rel="canonical"]', "href")).to eq("#{primary}/forum_topics/#{forum_topic.id}")
          expect(head_tag('meta[property="og:url"]', "content")).to eq("https://e926.net/forum_topics/#{forum_topic.id}")
        end
      end
    end

    describe "meta description" do
      def description
        response.parsed_body.at_css('meta[name="description"]')["content"]
      end

      it "uses the original post" do
        sign_in_as create(:user)
        get forum_topic_path(forum_topic)
        expect(description).to eq(forum_topic.original_post.body)
      end

      # Hiding the original post hides the topic; unhiding the topic leaves the post hidden
      context "when the original post is hidden but the topic is not" do
        before do
          create(:forum_post, topic_id: forum_topic.id, body: "a visible reply")
          forum_topic.original_post.update_columns(is_hidden: true)
        end

        it "uses the first post the viewer can see" do
          sign_in_as create(:user)
          get forum_topic_path(forum_topic)
          expect(description).to eq("a visible reply")
          expect(response.body).not_to include(forum_topic.original_post.body)
        end

        it "keeps the original post for staff" do
          sign_in_as janitor
          get forum_topic_path(forum_topic)
          expect(description).to eq(forum_topic.original_post.body)
        end
      end

      it "is empty when the viewer can see no posts" do
        forum_topic.original_post.update_columns(is_hidden: true)
        sign_in_as create(:user)
        get forum_topic_path(forum_topic)
        expect(description).to eq("")
      end
    end

    describe "post links" do
      # Page 1: original post + first; page 2: second + target
      let!(:first)  { create(:forum_post, topic_id: forum_topic.id) }
      let!(:second) { create(:forum_post, topic_id: forum_topic.id) }
      let!(:target) { create(:forum_post, topic_id: forum_topic.id) }

      before { allow(Danbooru.config.custom_configuration).to receive(:records_per_page).and_return(2) }

      it "links posts to the current page" do
        sign_in_as user
        get forum_topic_path(forum_topic, page: 2)
        expect(response.body).to include("href=\"#{forum_topic_path(forum_topic, page: 2, anchor: "forum_post_#{target.id}")}\"")
      end

      it "ignores the user's per_page setting" do
        user.update_columns(per_page: 3)
        sign_in_as user
        get forum_topic_path(forum_topic, page: 2)
        expect(response.body.scan(/id="forum_post_(\d+)"/).flatten.map(&:to_i)).to eq([second.id, target.id])
      end

      it "only lists posts the user can see" do
        first.update_columns(is_hidden: true)
        second.update_columns(is_hidden: true)
        sign_in_as create(:user)
        get forum_topic_path(forum_topic, page: 1)
        expect(response.body.scan(/id="forum_post_(\d+)"/).flatten.map(&:to_i)).to eq([forum_topic.original_post.id, target.id])
      end
    end
  end

  # forum_topic_post GET /forum_topics/:id/posts/:post_id(.:format) forum_topics#show_post
  describe "show_post action" do
    # Page 1: original post + first; page 2: second + target
    let!(:first)  { create(:forum_post, topic_id: forum_topic.id) }
    let!(:second) { create(:forum_post, topic_id: forum_topic.id) }
    let!(:target) { create(:forum_post, topic_id: forum_topic.id) }

    before { allow(Danbooru.config.custom_configuration).to receive(:records_per_page).and_return(2) }

    it "redirects to the page containing the post" do
      sign_in_as user
      get forum_topic_post_path(forum_topic.id, target.id)
      expect(response).to have_http_status(:found)
      expect(response).to redirect_to(forum_topic_path(forum_topic, page: 2, anchor: "forum_post_#{target.id}"))
    end

    it "redirects relative to the posts the user can see" do
      first.update_columns(is_hidden: true)
      second.update_columns(is_hidden: true)
      sign_in_as create(:user)
      get forum_topic_post_path(forum_topic.id, target.id)
      expect(response).to redirect_to(forum_topic_path(forum_topic, page: 1, anchor: "forum_post_#{target.id}"))
    end

    it "counts hidden posts for staff" do
      first.update_columns(is_hidden: true)
      second.update_columns(is_hidden: true)
      sign_in_as janitor
      get forum_topic_post_path(forum_topic.id, target.id)
      expect(response).to redirect_to(forum_topic_path(forum_topic, page: 2, anchor: "forum_post_#{target.id}"))
    end

    it "redirects to the page a hidden post would be on" do
      first.update_columns(is_hidden: true)
      target.update_columns(is_hidden: true)
      sign_in_as create(:user)
      get forum_topic_post_path(forum_topic.id, target.id)
      expect(response).to redirect_to(forum_topic_path(forum_topic, page: 1, anchor: "forum_post_#{target.id}"))
    end

    it "redirects to the right topic when the post belongs to another one" do
      other_topic = create(:forum_topic)
      sign_in_as user
      get forum_topic_post_path(other_topic.id, target.id)
      expect(response).to redirect_to(forum_topic_post_path(forum_topic.id, target.id))
    end

    it "works for anonymous users in a public category" do
      forum_topic.category.update_columns(can_view: UserLevel::ANONYMOUS)
      get forum_topic_post_path(forum_topic.id, target.id)
      expect(response).to redirect_to(forum_topic_path(forum_topic, page: 2, anchor: "forum_post_#{target.id}"))
    end

    it "returns 404 for an unknown post" do
      sign_in_as user
      get forum_topic_post_path(forum_topic.id, 0)
      expect(response).to have_http_status(:not_found)
    end

    it "returns 403 when the user cannot access the topic" do
      forum_topic.update_columns(is_hidden: true)
      sign_in_as create(:user)
      get forum_topic_post_path(forum_topic.id, target.id)
      expect(response).to have_http_status(:forbidden)
    end
  end

  # latest_forum_topic GET /forum_topics/:id/latest(.:format) forum_topics#latest
  describe "latest action" do
    # Page 1: original post + first; page 2: second + third
    let!(:first)  { create(:forum_post, topic_id: forum_topic.id) }
    let!(:second) { create(:forum_post, topic_id: forum_topic.id) }
    let!(:third)  { create(:forum_post, topic_id: forum_topic.id) }

    before do
      allow(Danbooru.config.custom_configuration).to receive(:records_per_page).and_return(2)
      [forum_topic.original_post, first, second, third].each_with_index do |post, i|
        post.update_columns(created_at: (10 - i).hours.ago)
      end
    end

    def expect_redirect_to(post, page)
      expect(response).to have_http_status(:found)
      expect(response).to redirect_to(forum_topic_path(forum_topic, page: page, anchor: "forum_post_#{post.id}"))
    end

    it "redirects to the first post created since the user's last visit" do
      ForumTopicVisit.create!(user: user, forum_topic: forum_topic, last_read_at: 8.5.hours.ago)
      sign_in_as user
      get latest_forum_topic_path(forum_topic)
      expect_redirect_to(second, 2)
    end

    it "falls back to last_forum_read_at when the visit was pruned" do
      user.update_columns(last_forum_read_at: 9.5.hours.ago)
      sign_in_as user
      get latest_forum_topic_path(forum_topic)
      expect_redirect_to(first, 1)
    end

    it "uses the later of the visit and last_forum_read_at" do
      ForumTopicVisit.create!(user: user, forum_topic: forum_topic, last_read_at: 9.5.hours.ago)
      user.update_columns(last_forum_read_at: 8.5.hours.ago)
      sign_in_as user
      get latest_forum_topic_path(forum_topic)
      expect_redirect_to(second, 2)
    end

    it "redirects to the original post if the user has never read the forum" do
      user.update_columns(last_forum_read_at: nil)
      sign_in_as user
      get latest_forum_topic_path(forum_topic)
      expect_redirect_to(forum_topic.original_post, 1)
    end

    it "redirects to the last post when everything has been read" do
      user.update_columns(last_forum_read_at: 1.minute.ago)
      sign_in_as user
      get latest_forum_topic_path(forum_topic)
      expect_redirect_to(third, 2)
    end

    it "skips posts hidden from the user" do
      viewer = create(:user) # not the author, who could still see their hidden post
      ForumTopicVisit.create!(user: viewer, forum_topic: forum_topic, last_read_at: 9.5.hours.ago)
      first.update_columns(is_hidden: true)
      sign_in_as viewer
      get latest_forum_topic_path(forum_topic)
      # first is hidden, so second moves up to page 1
      expect_redirect_to(second, 1)
    end

    it "redirects anonymous users to the last post" do
      forum_topic.category.update_columns(can_view: UserLevel::ANONYMOUS)
      get latest_forum_topic_path(forum_topic)
      expect_redirect_to(third, 2)
    end

    it "returns 403 when the user cannot access the topic" do
      forum_topic.update_columns(is_hidden: true)
      sign_in_as create(:user)
      get latest_forum_topic_path(forum_topic)
      expect(response).to have_http_status(:forbidden)
    end
  end

  # new_forum_topic GET /forum_topics/new(.:format) forum_topics#new
  describe "new action" do
    it "renders for a logged-in member" do
      sign_in_as user
      get new_forum_topic_path
      expect(response).to have_http_status(:success)
    end

    it "redirects anonymous users to login" do
      get new_forum_topic_path
      expect(response).to redirect_to(new_session_path(url: new_forum_topic_path))
    end
  end

  # forum_topics POST /forum_topics(.:format) forum_topics#create
  describe "create action" do
    let(:category) { create(:forum_category) }
    let(:valid_params) do
      { forum_topic: { title: "new topic", category_id: category.id, original_post_attributes: { body: "hello world" } } }
    end

    it "creates a forum topic with valid params" do
      expect do
        sign_in_as user
        post forum_topics_path, params: valid_params
      end.to change(ForumTopic, :count).by(1)
    end

    it "returns 422 for invalid params (empty title) via JSON" do
      sign_in_as user
      post forum_topics_path(format: :json), params: { forum_topic: { title: "", category_id: category.id, original_post_attributes: { body: "body" } } }
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "redirects anonymous users to login" do
      post forum_topics_path, params: valid_params
      expect(response).to redirect_to(new_session_path)
    end

    it "sets last_bumped_at" do
      sign_in_as user
      post forum_topics_path, params: valid_params
      expect(ForumTopic.last.last_bumped_at).to be_within(5.seconds).of(Time.current)
    end
  end

  # edit_forum_topic GET /forum_topics/:id/edit(.:format) forum_topics#edit
  describe "edit action" do
    it "renders for the creator" do
      sign_in_as user
      get edit_forum_topic_path(forum_topic)
      expect(response).to have_http_status(:success)
    end

    it "renders for a moderator (non-creator)" do
      sign_in_as mod
      get edit_forum_topic_path(forum_topic)
      expect(response).to have_http_status(:success)
    end

    it "returns 403 for an unrelated member" do
      sign_in_as create(:user)
      get edit_forum_topic_path(forum_topic)
      expect(response).to have_http_status(:forbidden)
    end
  end

  # forum_topic PATCH /forum_topics/:id(.:format) forum_topics#update
  describe "update action" do
    it "updates the title when the editor is the creator" do
      sign_in_as user
      put forum_topic_path(forum_topic), params: { forum_topic: { title: "updated title" } }
      expect(forum_topic.reload.title).to eq("updated title")
    end

    it "updates the title when the editor is a moderator" do
      sign_in_as mod
      put forum_topic_path(forum_topic), params: { forum_topic: { title: "mod updated" } }
      expect(forum_topic.reload.title).to eq("mod updated")
    end

    it "returns 403 for an unrelated member" do
      sign_in_as create(:user)
      put forum_topic_path(forum_topic), params: { forum_topic: { title: "nope" } }
      expect(response).to have_http_status(:forbidden)
    end

    it "allows a moderator to set is_sticky" do
      sign_in_as mod
      put forum_topic_path(forum_topic), params: { forum_topic: { is_sticky: true } }
      expect(forum_topic.reload.is_sticky).to be(true)
    end

    it "ignores is_sticky from a non-moderator (unpermitted param)" do
      sign_in_as user
      put forum_topic_path(forum_topic), params: { forum_topic: { title: "same", is_sticky: true } }
      expect(forum_topic.reload.is_sticky).to be(false)
    end

    it "updates updated_at when the creator edits the topic" do
      forum_topic.update_columns(updated_at: 1.hour.ago)
      old_updated_at = forum_topic.updated_at
      sign_in_as user
      put forum_topic_path(forum_topic), params: { forum_topic: { title: "new title" } }
      expect(forum_topic.reload.updated_at).to be > old_updated_at
    end

    it "updates updated_at when a moderator edits the topic" do
      forum_topic.update_columns(updated_at: 1.hour.ago)
      old_updated_at = forum_topic.updated_at
      sign_in_as mod
      put forum_topic_path(forum_topic), params: { forum_topic: { title: "mod title" } }
      expect(forum_topic.reload.updated_at).to be > old_updated_at
    end

    it "bumps the topic by default" do
      forum_topic.update_columns(last_bumped_at: 1.hour.ago)
      sign_in_as user
      put forum_topic_path(forum_topic), params: { forum_topic: { title: "new title" } }
      expect(forum_topic.reload.last_bumped_at).to be_within(5.seconds).of(Time.current)
    end

    it "bumps the topic when do_not_bump is 0" do
      forum_topic.update_columns(last_bumped_at: 1.hour.ago)
      sign_in_as user
      put forum_topic_path(forum_topic), params: { forum_topic: { title: "new title", do_not_bump: "0" } }
      expect(forum_topic.reload.last_bumped_at).to be_within(5.seconds).of(Time.current)
    end

    it "does not bump the topic when do_not_bump is 1" do
      forum_topic.update_columns(last_bumped_at: 1.hour.ago)
      sign_in_as user
      expect do
        put forum_topic_path(forum_topic), params: { forum_topic: { title: "new title", do_not_bump: "1" } }
      end.not_to(change { forum_topic.reload.last_bumped_at })
      expect(forum_topic.title).to eq("new title")
    end

    it "does not bump the topic when an admin edits only the original post" do
      forum_topic.update_columns(last_bumped_at: 1.hour.ago)
      sign_in_as admin
      expect do
        put forum_topic_path(forum_topic), params: { forum_topic: { original_post_attributes: { id: forum_topic.original_post.id, body: "admin edit" } } }
      end.not_to(change { forum_topic.reload.last_bumped_at })
      expect(forum_topic.original_post.body).to eq("admin edit")
    end

    it "bumps the topic when a moderator edits the title and original post" do
      forum_topic.update_columns(last_bumped_at: 1.hour.ago)
      sign_in_as mod
      put forum_topic_path(forum_topic), params: { forum_topic: { title: "mod title", original_post_attributes: { id: forum_topic.original_post.id, body: "mod edit" } } }
      expect(forum_topic.reload.last_bumped_at).to be_within(5.seconds).of(Time.current)
      expect(forum_topic.original_post.body).to eq("mod edit")
    end

    it "does not bump the topic when a moderator edits the title and original post with do_not_bump" do
      forum_topic.update_columns(last_bumped_at: 1.hour.ago)
      sign_in_as mod
      expect do
        put forum_topic_path(forum_topic), params: { forum_topic: { title: "mod title", do_not_bump: "1", original_post_attributes: { id: forum_topic.original_post.id, body: "mod edit" } } }
      end.not_to(change { forum_topic.reload.last_bumped_at })
      expect(forum_topic.title).to eq("mod title")
      expect(forum_topic.original_post.body).to eq("mod edit")
    end
  end

  # forum_topic DELETE /forum_topics/:id(.:format) forum_topics#destroy
  describe "destroy action" do
    it "allows an admin to destroy the topic" do
      forum_topic
      expect do
        sign_in_as admin
        delete forum_topic_path(forum_topic)
      end.to change(ForumTopic, :count).by(-1)
      expect(response).to redirect_to(forum_topics_path)
    end

    it "sets a flash notice on successful destruction" do
      sign_in_as admin
      delete forum_topic_path(forum_topic)
      expect(flash[:notice]).to eq("Topic destroyed")
    end

    it "returns 403 for a moderator (admin_only)" do
      sign_in_as mod
      delete forum_topic_path(forum_topic)
      expect(response).to have_http_status(:forbidden)
    end
  end

  # hide_forum_topic POST /forum_topics/:id/hide(.:format) forum_topics#hide
  describe "hide action" do
    it "allows the creator to hide their own topic" do
      sign_in_as user
      post hide_forum_topic_path(forum_topic)
      expect(forum_topic.reload.is_hidden).to be(true)
    end

    it "allows a moderator to hide any topic" do
      sign_in_as mod
      post hide_forum_topic_path(forum_topic)
      expect(forum_topic.reload.is_hidden).to be(true)
    end

    it "returns 403 for an unrelated member" do
      sign_in_as create(:user)
      post hide_forum_topic_path(forum_topic)
      expect(response).to have_http_status(:forbidden)
    end

    it "sets a flash notice" do
      sign_in_as user
      post hide_forum_topic_path(forum_topic)
      expect(flash[:notice]).to eq("Topic hidden")
    end
  end

  # unhide_forum_topic POST /forum_topics/:id/unhide(.:format) forum_topics#unhide
  describe "unhide action" do
    before { forum_topic.update_columns(is_hidden: true) }

    it "allows a moderator to unhide a topic" do
      sign_in_as mod
      post unhide_forum_topic_path(forum_topic)
      expect(forum_topic.reload.is_hidden).to be(false)
    end

    it "returns 403 for a regular member (moderator_only)" do
      sign_in_as user
      post unhide_forum_topic_path(forum_topic)
      expect(response).to have_http_status(:forbidden)
    end

    it "sets a flash notice" do
      sign_in_as mod
      post unhide_forum_topic_path(forum_topic)
      expect(flash[:notice]).to eq("Topic unhidden")
    end
  end

  # mark_all_as_read_forum_topics POST /forum_topics/mark_all_as_read(.:format) forum_topics#mark_all_as_read
  describe "mark_all_as_read action" do
    it "redirects to the forum index with a notice" do
      sign_in_as user
      post mark_all_as_read_forum_topics_path
      expect(response).to redirect_to(forums_path)
      expect(flash[:notice]).to eq("All topics marked as read")
    end

    it "updates the user's last_forum_read_at" do
      old_time = 1.hour.ago
      user.update_columns(last_forum_read_at: old_time)
      sign_in_as user
      post mark_all_as_read_forum_topics_path
      expect(user.reload.last_forum_read_at).to be > old_time
    end

    it "redirects anonymous users to login" do
      post mark_all_as_read_forum_topics_path
      expect(response).to redirect_to(new_session_path)
    end
  end

  # subscribe_forum_topic POST /forum_topics/:id/subscribe(.:format) forum_topics#subscribe
  describe "subscribe action" do
    it "creates a ForumSubscription" do
      expect do
        sign_in_as user
        post subscribe_forum_topic_path(forum_topic)
      end.to change(ForumSubscription, :count).by(1)
    end

    it "is idempotent: does not create a duplicate subscription" do
      create(:forum_subscription, forum_topic: forum_topic, user: user)
      expect do
        sign_in_as user
        post subscribe_forum_topic_path(forum_topic)
      end.not_to change(ForumSubscription, :count)
    end
  end

  # unsubscribe_forum_topic POST /forum_topics/:id/unsubscribe(.:format) forum_topics#unsubscribe
  describe "unsubscribe action" do
    it "destroys an existing subscription" do
      create(:forum_subscription, forum_topic: forum_topic, user: user)
      expect do
        sign_in_as user
        post unsubscribe_forum_topic_path(forum_topic)
      end.to change(ForumSubscription, :count).by(-1)
    end

    it "is a no-op when no subscription exists" do
      expect do
        sign_in_as user
        post unsubscribe_forum_topic_path(forum_topic)
      end.not_to change(ForumSubscription, :count)
    end
  end
end
