# frozen_string_literal: true

require "rails_helper"

#                           Prefix Verb   URI Pattern                                   Controller#Action
#                      wiki_pages GET    /wiki_pages(.:format)                         wiki_pages#index
#                                 POST   /wiki_pages(.:format)                         wiki_pages#create
#                   new_wiki_page GET    /wiki_pages/new(.:format)                     wiki_pages#new
#                  edit_wiki_page GET    /wiki_pages/:id/edit(.:format)                wiki_pages#edit
#                       wiki_page GET    /wiki_pages/:id(.:format)                     wiki_pages#show
#                                 PATCH  /wiki_pages/:id(.:format)                     wiki_pages#update
#                                 PUT    /wiki_pages/:id(.:format)                     wiki_pages#update
#                                 DELETE /wiki_pages/:id(.:format)                     wiki_pages#destroy
#                 revert_wiki_page PUT   /wiki_pages/:id/revert(.:format)              wiki_pages#revert
#           search_wiki_pages GET    /wiki_pages/search(.:format)                  wiki_pages#search
#        show_or_new_wiki_pages GET    /wiki_pages/show_or_new(.:format)             wiki_pages#show_or_new
RSpec.describe WikiPagesController do
  include_context "as admin"

  let(:user)       { create(:user,            created_at: 2.weeks.ago) }
  let(:privileged) { create(:privileged_user, created_at: 2.weeks.ago) }
  let(:janitor)    { create(:janitor_user,    created_at: 2.weeks.ago) }
  let(:admin)      { create(:admin_user,      created_at: 2.weeks.ago) }

  let(:wiki_page)        { create(:wiki_page) }
  let(:locked_wiki_page) { create(:locked_wiki_page) }

  # ---------------------------------------------------------------------------
  # GET /wiki_pages — index
  # ---------------------------------------------------------------------------

  describe "GET /wiki_pages" do
    it "returns 200 for anonymous" do
      get wiki_pages_path
      expect(response).to have_http_status(:ok)
    end

    it "returns a JSON array" do
      get wiki_pages_path(format: :json)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to be_an(Array)
    end

    it "redirects to the single matching page when the search has exactly one result" do
      get wiki_pages_path, params: { search: { title: wiki_page.title } }
      expect(response).to redirect_to(wiki_page_path(wiki_page))
    end

    it "redirects with a wildcard when the title search has no results and no wildcard is present" do
      get wiki_pages_path, params: { search: { title: "nonexistent_title_xyz_abc" } }
      expect(response).to redirect_to(wiki_pages_path(search: { title: "*nonexistent_title_xyz_abc*" }))
    end

    it "does not redirect when on page 2 even with a matching title" do
      get wiki_pages_path, params: { search: { title: wiki_page.title }, page: 2 }
      expect(response).to have_http_status(:ok)
    end

    describe "sortable list" do
      let!(:listed_page) { create(:wiki_page, title: "listed_page") }

      # A second page, as the index redirects to a single result
      before { create(:wiki_page, title: "other_listed_page") }

      def sort_link(column)
        response.parsed_body.at_css(".index-list-header a.wl-#{column}")
      end

      def sort_link_order(column)
        uri = URI.parse(sort_link(column)["href"])
        Rack::Utils.parse_nested_query(uri.query).dig("search", "order")
      end

      # The direction the list is sorted by this column, or nil when it is sorted by another one.
      def sorted(column)
        link = sort_link(column)
        return nil unless link["aria-current"] == "true"
        link["aria-label"][/sorted (\w+)\z/, 1]
      end

      it "renders the page's id, title, post count and history link" do
        create(:tag, name: "listed_page", post_count: 1234)
        get wiki_pages_path
        item = response.parsed_body.at_css("li#wiki-page-#{listed_page.id}.wiki-list-item")
        expect(item.at_css(".wl-id").text.strip).to eq("##{listed_page.id}")
        expect(item.at_css(".wl-title a")["href"]).to eq(wiki_page_path(listed_page))
        expect(item.at_css(".wl-posts").text.strip).to eq("1,234 posts")
        expect(item.at_css(".wl-history a")["href"]).to eq(wiki_page_versions_path(search: { wiki_page_id: listed_page.id }))
      end

      it "marks the last edited column as sorted by default, and its link reverses the order" do
        get wiki_pages_path
        expect(sorted(:edited)).to eq("descending")
        expect(sort_link_order(:edited)).to eq("updated_at_asc")
        expect(sorted(:title)).to be_nil
        expect(sort_link_order(:title)).to eq("title")
      end

      it "reverses the order of the sorted column" do
        get wiki_pages_path, params: { search: { order: "title" } }
        expect(sorted(:title)).to eq("ascending")
        expect(sort_link_order(:title)).to eq("title_desc")
        expect(sorted(:edited)).to be_nil
      end

      it "treats the older time order as the last edited column" do
        get wiki_pages_path, params: { search: { order: "time" } }
        expect(sorted(:edited)).to eq("descending")
      end

      it "offers every sort link order in the search form" do
        get wiki_pages_path
        options = response.parsed_body.css("select#search_order option").pluck("value")
        expect(options).to include(*WikiPagesHelper::WIKI_PAGE_INDEX_SORTS.values.flat_map(&:keys))
      end

      it "keeps the other search params and drops the page" do
        get wiki_pages_path, params: { search: { title: "*listed*", order: "post_count" }, page: 2, limit: 10 }
        params = Rack::Utils.parse_nested_query(URI.parse(sort_link(:posts)["href"]).query)
        expect(params).to eq("search" => { "title" => "*listed*", "order" => "post_count_asc" }, "limit" => "10")
      end

      it "keeps the search form closed when the list is only sorted" do
        get wiki_pages_path, params: { search: { order: "title" } }
        expect(response.parsed_body.at_css("#searchform")["style"]).to include("display:none")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /wiki_pages/search — search
  # ---------------------------------------------------------------------------

  describe "GET /wiki_pages/search" do
    it "returns 200 for anonymous" do
      get search_wiki_pages_path
      expect(response).to have_http_status(:ok)
    end
  end

  # ---------------------------------------------------------------------------
  # GET /wiki_pages/show_or_new — show_or_new
  # ---------------------------------------------------------------------------

  describe "GET /wiki_pages/show_or_new" do
    it "redirects to the existing wiki page when a title matches" do
      get show_or_new_wiki_pages_path, params: { title: wiki_page.title }
      expect(response).to redirect_to(wiki_page_path(wiki_page))
    end

    it "returns 200 and renders the new-page form when no title matches" do
      get show_or_new_wiki_pages_path, params: { title: "does_not_exist_xyz_abc" }
      expect(response).to have_http_status(:ok)
    end

    it "does not crash when title param is a hash" do
      get show_or_new_wiki_pages_path, params: { title: { "$eq" => "inject" } }
      expect(response).to have_http_status(:ok)
    end
  end

  # ---------------------------------------------------------------------------
  # GET /wiki_pages/:id — show
  # ---------------------------------------------------------------------------

  describe "GET /wiki_pages/:id" do
    it "returns 200 by numeric ID" do
      get wiki_page_path(wiki_page.id)
      expect(response).to have_http_status(:ok)
    end

    it "returns 200 by title string" do
      get wiki_page_path(id: wiki_page.title)
      expect(response).to have_http_status(:ok)
    end

    it "renders a copy button for the tag name" do
      create(:tag, name: "copy_this_tag")
      page = create(:wiki_page, title: "copy_this_tag")
      get wiki_page_path(page)
      button = Nokogiri::HTML(response.body).at_css("#wiki-page-title button.copy-button")
      expect(button["data-copy-text"]).to eq("copy_this_tag")
    end

    it "returns 200 as JSON" do
      get wiki_page_path(wiki_page, format: :json)
      expect(response).to have_http_status(:ok)
    end

    it "renders 200 when the page has a parent set" do
      parent_page = create(:wiki_page)
      wiki_page.update_columns(parent: parent_page.title)
      get wiki_page_path(wiki_page)
      expect(response).to have_http_status(:ok)
    end

    it "redirects to show_or_new when a title-based ID is not found (HTML)" do
      get wiki_page_path(id: "definitely_nonexistent_xyz")
      expect(response).to redirect_to(show_or_new_wiki_pages_path(title: "definitely_nonexistent_xyz"))
    end

    it "returns 404 when a title-based ID is not found (JSON)" do
      get wiki_page_path(id: "definitely_nonexistent_xyz", format: :json)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /wiki_pages/:id (includes)" do
    let!(:chart) { create(:wiki_page, title: "size_chart", body: "h2. Size Examples\n\nChart content") }
    let(:host)   { create(:wiki_page, body: "Intro\n\n[include=size_chart]") }

    it "renders the included page into the body" do
      get wiki_page_path(host)
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("#wiki-page-body .dtext-include").text).to include("Chart content")
    end

    it "lists the included headings in the outline" do
      get wiki_page_path(host)
      expect(Nokogiri::HTML(response.body).at_css("#wiki-page-body h2#size-examples")).to be_present
    end

    it "does not leak the directive into the embed description" do
      get wiki_page_path(host)
      description = Nokogiri::HTML(response.body).at_css("meta[property='og:description']")&.[]("content")
      expect(description.to_s).not_to include("[include=")
    end

    it "links to the pages that include it" do
      get wiki_page_path(chart)
      link = Nokogiri::HTML(response.body).css("a").find { |a| a.text == "Included in" }
      expect(link["href"]).to include(CGI.escape("[include=size_chart]"))
    end
  end

  describe "subscribe button" do
    let(:tag) { Tag.find_or_create_by_name(wiki_page.title) }

    before { tag }

    it "offers Subscribe to a signed-in member on a tag's page" do
      sign_in_as user
      get wiki_page_path(wiki_page)
      expect(response.body).to include("tag-subscription-toggle")
      expect(response.body).to include(tag_subscriptions_path(tag_name: tag.name))
    end

    it "offers Unsubscribe when already subscribed" do
      sub = create(:tag_subscription, user: user, tag: tag)
      sign_in_as user
      get wiki_page_path(wiki_page)
      expect(response.body).to include(tag_subscription_path(sub))
      expect(response.body).to include(">Unsubscribe<")
    end

    it "shows the subscriber count" do
      create(:tag_subscription, tag: tag)
      sign_in_as user
      get wiki_page_path(wiki_page)
      count = Nokogiri::HTML(response.body).at_css(".tag-subscription .tag-subscriber-count")
      expect(count.text).to eq("1 subscriber")
      expect(count["data-count"]).to eq("1")
    end

    it "rounds large subscriber counts" do
      allow(TagSubscription).to receive(:subscriber_counts).and_return(tag.id => 1426)
      sign_in_as user
      get wiki_page_path(wiki_page)
      count = Nokogiri::HTML(response.body).at_css(".tag-subscriber-count")
      expect(count.text).to eq("1.4k subscribers")
      expect(count["title"]).to eq("1,426 subscribers")
    end

    it "is hidden from anonymous users" do
      get wiki_page_path(wiki_page)
      expect(response.body).not_to include("tag-subscription-toggle")
      expect(response.body).not_to include("tag-subscriber-count")
    end

    it "is hidden on pages that are not tags" do
      page = create(:wiki_page, title: "help:subscribe_test")
      sign_in_as user
      get wiki_page_path(page)
      expect(response.body).not_to include("tag-subscription-toggle")
    end

    context "on an alias antecedent's page" do
      let(:consequent) { Tag.find_or_create_by_name("con_#{SecureRandom.hex(4)}") }

      before { create(:active_tag_alias, antecedent_name: tag.name, consequent_name: consequent.name) }

      it "shows Unsubscribe when subscribed to the consequent" do
        sub = create(:tag_subscription, user: user, tag: consequent)
        sign_in_as user
        get wiki_page_path(wiki_page)
        expect(response.body).to include(tag_subscription_path(sub))
        expect(response.body).to include("is aliased to #{consequent.name}")
      end

      it "shows the consequent's subscriber count" do
        create_list(:tag_subscription, 2, tag: consequent)
        sign_in_as user
        get wiki_page_path(wiki_page)
        expect(Nokogiri::HTML(response.body).at_css(".tag-subscriber-count").text).to eq("2 subscribers")
      end

      it "shows Subscribe when not subscribed to the consequent" do
        sign_in_as user
        get wiki_page_path(wiki_page)
        expect(response.body).to include(tag_subscriptions_path(tag_name: tag.name))
      end
    end

    it "is shown on a tag without a wiki page" do
      bare = Tag.find_or_create_by_name("bare_tag_#{SecureRandom.hex(4)}")
      sign_in_as user
      get show_or_new_wiki_pages_path(title: bare.name)
      expect(response.body).to include(tag_subscriptions_path(tag_name: bare.name))
    end
  end

  # ---------------------------------------------------------------------------
  # GET /wiki_pages/:id — featured posts rendering
  # ---------------------------------------------------------------------------

  describe "GET /wiki_pages/:id (featured posts)" do
    it "renders a hero container for a single featured post" do
      post = create(:post)
      page = create(:wiki_page, featured_posts: [post.id])
      get wiki_page_path(page)
      expect(response.body).to include("wiki-featured-hero")
    end

    it "renders a thumbnail row for multiple featured posts" do
      posts = create_list(:post, 3)
      page = create(:wiki_page, featured_posts: posts.map(&:id))
      get wiki_page_path(page)
      expect(response.body).to include("wiki-featured-row")
    end

    it "still renders a featured post that has been deleted" do
      post = create(:post)
      post.update_column(:is_deleted, true)
      page = create(:wiki_page, featured_posts: [post.id])
      get wiki_page_path(page)
      expect(response.body).to include("wiki-featured-hero")
      expect(response.body).to include("/posts/#{post.id}")
    end
  end

  # ---------------------------------------------------------------------------
  # GET /wiki_pages/new — new
  # ---------------------------------------------------------------------------

  describe "GET /wiki_pages/new" do
    it "redirects anonymous to the login page" do
      get new_wiki_page_path
      expect(response).to redirect_to(new_session_path(url: new_wiki_page_path))
    end

    it "returns 200 for a signed-in member" do
      sign_in_as user
      get new_wiki_page_path
      expect(response).to have_http_status(:ok)
    end

    it "renders the tag category form when the prefilled title matches an existing tag" do
      tag = create(:tag, name: "wikiless_tag")
      sign_in_as user
      get new_wiki_page_path, params: { wiki_page: { title: "wikiless_tag" } }
      expect(response.body).to include(tag_path(tag))
      expect(response.body).to include("tag[from_wiki]")
    end

    it "normalizes the prefilled title before looking up the tag" do
      tag = create(:tag, name: "wikiless_tag")
      sign_in_as user
      get new_wiki_page_path, params: { wiki_page: { title: "Species:Wikiless Tag" } }
      expect(response.body).to include(tag_path(tag))
      expect(response.body).to include("tag[from_wiki]")
    end
  end

  # ---------------------------------------------------------------------------
  # GET /wiki_pages/:id/edit — edit
  # ---------------------------------------------------------------------------

  describe "GET /wiki_pages/:id/edit" do
    it "redirects anonymous to the login page" do
      get edit_wiki_page_path(wiki_page)
      expect(response).to redirect_to(new_session_path(url: edit_wiki_page_path(wiki_page)))
    end

    it "returns 200 for a member on an unlocked page" do
      sign_in_as user
      get edit_wiki_page_path(wiki_page)
      expect(response).to have_http_status(:ok)
    end

    it "redirects to show_or_new when the title-based ID is not found (HTML)" do
      sign_in_as user
      get edit_wiki_page_path(id: "totally_missing_page_xyz")
      expect(response).to redirect_to(show_or_new_wiki_pages_path(title: "totally_missing_page_xyz"))
    end

    it "returns 403 when a member tries to edit a locked page" do
      sign_in_as user
      get edit_wiki_page_path(locked_wiki_page)
      expect(response).to have_http_status(:forbidden)
    end

    it "returns 200 for a janitor on a locked page" do
      sign_in_as janitor
      get edit_wiki_page_path(locked_wiki_page)
      expect(response).to have_http_status(:ok)
    end

    it "renders the tag category form when the wiki's tag exists and is editable" do
      tag = create(:tag, name: wiki_page.title)
      sign_in_as user
      get edit_wiki_page_path(wiki_page)
      expect(response.body).to include(tag_path(tag))
      expect(response.body).to include("tag[from_wiki]")
    end

    it "does not render the tag category form when the wiki has no tag" do
      sign_in_as user
      get edit_wiki_page_path(wiki_page)
      expect(response.body).not_to include("tag[from_wiki]")
    end
  end

  # ---------------------------------------------------------------------------
  # POST /wiki_pages — create
  # ---------------------------------------------------------------------------

  describe "POST /wiki_pages" do
    let(:valid_params) { { wiki_page: { title: "new_test_wiki_page", body: "A valid wiki body." } } }

    context "as anonymous" do
      it "redirects to the login page for HTML" do
        post wiki_pages_path, params: valid_params
        expect(response).to redirect_to(new_session_path)
      end

      it "returns 403 for JSON" do
        post wiki_pages_path(format: :json), params: valid_params
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a member" do
      before { sign_in_as user }

      it "creates a wiki page and redirects to it" do
        expect { post wiki_pages_path, params: valid_params }.to change(WikiPage, :count).by(1)
        expect(response).to redirect_to(wiki_page_path(WikiPage.last))
      end

      it "returns 201 on JSON success" do
        post wiki_pages_path(format: :json), params: valid_params
        expect(response).to have_http_status(:created)
      end

      it "does not create a page with a blank title" do
        expect do
          post wiki_pages_path, params: { wiki_page: { title: "", body: "some body" } }
        end.not_to change(WikiPage, :count)
      end

      it "does not create a page with a blank body" do
        expect do
          post wiki_pages_path, params: { wiki_page: { title: "blank_body_page", body: "" } }
        end.not_to change(WikiPage, :count)
      end

      it "does not create a tag as a side effect" do
        expect do
          post wiki_pages_path, params: { wiki_page: { title: "no_tag_side_effect", body: "body", category_id: 1 } }
        end.not_to change(Tag, :count)
      end

      it "allows setting featured posts" do
        posts = create_list(:post, 2)
        post wiki_pages_path, params: { wiki_page: { title: "featured_member_page", body: "body", featured_posts_string: posts.map(&:id).join(" ") } }
        expect(WikiPage.titled("featured_member_page").featured_posts).to eq(posts.map(&:id))
      end

      # FIXME: Cannot test that members cannot set is_locked or parent by passing
      # those params in the request body, because config/application.rb sets
      # `action_on_unpermitted_parameters = :raise`. Rails raises
      # ActionController::UnpermittedParameters before the model is touched,
      # so the page is never created and the assertion can't be made.
      # The filtering is covered indirectly by the positive tests for janitor
      # (can set is_locked) and privileged (can set parent).
    end

    context "as a privileged user" do
      before { sign_in_as privileged }

      it "allows setting parent to an existing wiki page title" do
        parent_page = create(:wiki_page)
        post wiki_pages_path, params: { wiki_page: { title: "child_page_privileged", body: "body", parent: parent_page.title } }
        expect(WikiPage.titled("child_page_privileged").parent).to eq(parent_page.title)
      end

      it "allows creating a redirect page with a blank body" do
        parent_page = create(:wiki_page)
        expect do
          post wiki_pages_path, params: { wiki_page: { title: "blank_redirect_page", body: "", parent: parent_page.title } }
        end.to change(WikiPage, :count).by(1)
      end
    end

    context "as a janitor" do
      before { sign_in_as janitor }

      it "allows setting is_locked to true" do
        post wiki_pages_path, params: { wiki_page: { title: "locktest_janitor_page", body: "body", is_locked: true } }
        expect(WikiPage.titled("locktest_janitor_page").is_locked).to be true
      end
    end

    context "as an admin" do
      before { sign_in_as admin }

      it "accepts and ignores the deprecated category params" do
        tag = create(:tag, name: "catlock_wiki_page")
        expect do
          post wiki_pages_path, params: { wiki_page: { title: "catlock_wiki_page", body: "body", category_id: 1, category_is_locked: true } }
        end.to change(WikiPage, :count).by(1)
        expect(tag.reload.category).to eq(0)
        expect(tag.is_locked).to be false
      end
    end
  end

  # ---------------------------------------------------------------------------
  # PATCH /wiki_pages/:id — update
  # ---------------------------------------------------------------------------

  describe "PATCH /wiki_pages/:id" do
    let(:update_params) { { wiki_page: { body: "Updated wiki page body." } } }

    context "as anonymous" do
      it "redirects to the login page for HTML" do
        patch wiki_page_path(wiki_page), params: update_params
        expect(response).to redirect_to(new_session_path)
      end

      it "returns 403 for JSON" do
        patch wiki_page_path(wiki_page, format: :json), params: update_params
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a member" do
      before { sign_in_as user }

      it "updates the body of an unlocked page and redirects" do
        patch wiki_page_path(wiki_page), params: update_params
        expect(wiki_page.reload.body).to eq("Updated wiki page body.")
        expect(response).to redirect_to(wiki_page_path(wiki_page))
      end

      it "returns a successful JSON response on success" do
        patch wiki_page_path(wiki_page, format: :json), params: update_params
        expect(response).to be_successful
      end

      it "updates featured posts" do
        posts = create_list(:post, 2)
        patch wiki_page_path(wiki_page), params: { wiki_page: { featured_posts_string: posts.map(&:id).join(" ") } }
        expect(wiki_page.reload.featured_posts).to eq(posts.map(&:id))
      end

      it "returns 403 when trying to update a locked page" do
        patch wiki_page_path(locked_wiki_page), params: update_params
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a janitor" do
      before { sign_in_as janitor }

      it "can update a locked page" do
        patch wiki_page_path(locked_wiki_page), params: update_params
        expect(locked_wiki_page.reload.body).to eq("Updated wiki page body.")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # DELETE /wiki_pages/:id — destroy
  # ---------------------------------------------------------------------------

  describe "DELETE /wiki_pages/:id" do
    it "redirects anonymous to the login page" do
      delete wiki_page_path(wiki_page)
      expect(response).to redirect_to(new_session_path)
    end

    it "returns 403 for a regular member" do
      sign_in_as user
      delete wiki_page_path(wiki_page)
      expect(response).to have_http_status(:forbidden)
    end

    it "returns 403 for a janitor" do
      sign_in_as janitor
      delete wiki_page_path(wiki_page)
      expect(response).to have_http_status(:forbidden)
    end

    context "as an admin" do
      before { sign_in_as admin }

      it "destroys the page and sets a success flash" do
        page_id = wiki_page.id
        expect { delete wiki_page_path(wiki_page) }.to change(WikiPage, :count).by(-1)
        expect(WikiPage.find_by(id: page_id)).to be_nil
        expect(flash[:notice]).to eq("Page destroyed")
      end

      it "redirects to the wiki pages index after destroy" do
        delete wiki_page_path(wiki_page)
        expect(response).to redirect_to(wiki_pages_path)
      end

      # FIXME: The before_destroy :validate_not_used_as_help_page callback prevents
      # deletion of wiki pages used as help pages. When destroy is prevented,
      # @wiki_page.errors is populated but respond_with may still redirect rather
      # than rendering the errors clearly. Verify controller behavior and add a test
      # once the response format for a failed destroy is confirmed.
    end
  end

  # ---------------------------------------------------------------------------
  # PUT /wiki_pages/:id/revert — revert
  # ---------------------------------------------------------------------------

  describe "PUT /wiki_pages/:id/revert" do
    it "redirects anonymous to the login page" do
      version = wiki_page.versions.order(:id).first
      put revert_wiki_page_path(wiki_page), params: { version_id: version.id }
      expect(response).to redirect_to(new_session_path)
    end

    context "as a member on an unlocked page" do
      before { sign_in_as user }

      it "reverts to the specified version and redirects with a flash notice" do
        original_body = wiki_page.body
        version = wiki_page.versions.order(:id).first
        wiki_page.update!(body: "Changed body after original.")
        put revert_wiki_page_path(wiki_page), params: { version_id: version.id }
        expect(wiki_page.reload.body).to eq(original_body)
        expect(response).to redirect_to(wiki_page_path(wiki_page))
        expect(flash[:notice]).to eq("Page was reverted")
      end

      it "returns 404 when the version_id does not belong to this page" do
        other_page = create(:wiki_page)
        other_version = other_page.versions.order(:id).first
        put revert_wiki_page_path(wiki_page), params: { version_id: other_version.id }
        expect(response).to have_http_status(:not_found)
      end
    end

    context "as a member on a locked page" do
      before { sign_in_as user }

      it "returns 403" do
        version = locked_wiki_page.versions.order(:id).first
        put revert_wiki_page_path(locked_wiki_page), params: { version_id: version.id }
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a janitor on a locked page" do
      before { sign_in_as janitor }

      it "successfully reverts the locked page and redirects" do
        original_body = locked_wiki_page.body
        version = locked_wiki_page.versions.order(:id).first
        locked_wiki_page.update_columns(body: "Directly changed without callback.")
        put revert_wiki_page_path(locked_wiki_page), params: { version_id: version.id }
        expect(locked_wiki_page.reload.body).to eq(original_body)
        expect(response).to redirect_to(wiki_page_path(locked_wiki_page))
      end
    end
  end
end
