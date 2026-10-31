# frozen_string_literal: true

require "rails_helper"

RSpec.describe TagsController do
  include_context "as admin"

  # ---------------------------------------------------------------------------
  # GET /tags — index
  # ---------------------------------------------------------------------------

  describe "GET /tags" do
    it "returns 200 for anonymous" do
      get tags_path
      expect(response).to have_http_status(:ok)
    end

    it "returns 200 with JSON format" do
      get tags_path(format: :json)
      expect(response).to have_http_status(:ok)
    end

    describe "sortable list" do
      let!(:listed_tag) { create(:tag, name: "listed_tag", post_count: 1234) }

      def sort_link(column)
        response.parsed_body.at_css(".index-list-header a.tl-#{column}")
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

      it "renders the tag's id, category and post count" do
        get tags_path
        item = response.parsed_body.at_css("li#tag-#{listed_tag.id}.tag-list-item")
        expect(item.at_css(".tl-id").text.strip).to eq("##{listed_tag.id}")
        expect(item.at_css(".tl-name.category-#{listed_tag.category} a:last-child")["href"]).to eq(posts_path(tags: listed_tag.name))
        expect(item.at_css(".tl-category").text.strip).to eq(Tag.category_for_value(listed_tag.category))
        expect(item.at_css(".tl-posts").text.strip).to eq("1,234 posts")
        expect(item.at_css(".tl-actions").text).to include("history")
      end

      it "marks the posts column as sorted by default, and its link reverses the order" do
        get tags_path
        expect(sorted(:posts)).to eq("descending")
        expect(sort_link_order(:posts)).to eq("count_asc")
        expect(sorted(:name)).to be_nil
        expect(sort_link_order(:name)).to eq("name")
      end

      it "reverses the order of the sorted column" do
        get tags_path, params: { search: { order: "name" } }
        expect(sorted(:name)).to eq("ascending")
        expect(sort_link_order(:name)).to eq("name_desc")
        expect(sorted(:posts)).to be_nil
      end

      it "treats the older order names as their columns" do
        get tags_path, params: { search: { order: "date" } }
        expect(sorted(:id)).to eq("descending")
        get tags_path, params: { search: { order: "post_count" } }
        expect(sorted(:posts)).to eq("descending")
      end

      it "marks no column as sorted for the similarity order" do
        get tags_path, params: { search: { order: "similarity", fuzzy_name_matches: "listed" } }
        expect(%i[id name posts].map { |column| sorted(column) }).to all(be_nil)
      end

      it "offers every sort link order in the search form" do
        get tags_path
        options = response.parsed_body.css("select#search_order option").pluck("value")
        expect(options).to include(*TagsHelper::TAG_INDEX_SORTS.values.flat_map(&:keys))
      end

      it "keeps the other search params and drops the page" do
        get tags_path, params: { search: { category: "0", order: "count" }, page: 2, limit: 10 }
        params = Rack::Utils.parse_nested_query(URI.parse(sort_link(:posts)["href"]).query)
        expect(params).to eq("search" => { "category" => "0", "order" => "count_asc" }, "limit" => "10")
      end

      it "keeps the search form closed when the list is only sorted" do
        get tags_path, params: { search: { order: "name" } }
        expect(response.parsed_body.at_css("#searchform")["style"]).to include("display:none")
      end

      it "does not count every tag when the list is only sorted" do
        get tags_path, params: { search: { order: "name" } }
        expect(response).to have_http_status(:ok)
        expect(controller.instance_variable_get(:@tags).total_count).to eq(1_000_000)
      end

      it "counts the tags when a filter narrows the list" do
        get tags_path, params: { search: { name_matches: "listed*", order: "name" } }
        expect(controller.instance_variable_get(:@tags).total_count).to eq(1)
      end
    end

    context "with search params" do
      let!(:matching_tag) { create(:tag, name: "fluffy_tail", post_count: 5) }
      let!(:artist_tag)   { create(:artist_tag, post_count: 5) }

      before do
        create(:tag, name: "sharp_claws", post_count: 5)
        create(:tag, name: "unused_tag",  post_count: 0)
      end

      it "filters by name_matches" do
        get tags_path(format: :json, search: { name_matches: "fluffy_tail", hide_empty: "no" })
        names = response.parsed_body.pluck("name")
        expect(names).to include("fluffy_tail")
        expect(names).not_to include("sharp_claws")
      end

      it "hides empty tags by default" do
        get tags_path(format: :json, search: { name_matches: "unused_tag" })
        names = response.parsed_body.pluck("name")
        expect(names).not_to include("unused_tag")
      end

      it "includes empty tags when hide_empty is no" do
        get tags_path(format: :json, search: { name_matches: "unused_tag", hide_empty: "no" })
        names = response.parsed_body.pluck("name")
        expect(names).to include("unused_tag")
      end

      it "filters by category" do
        get tags_path(format: :json, search: { category: "1", hide_empty: "no" })
        names = response.parsed_body.pluck("name")
        expect(names).to include(artist_tag.name)
        expect(names).not_to include(matching_tag.name)
      end
    end

    context "with order" do
      let!(:tags) do
        [
          ["apple",  20],
          ["banana", 20],
          ["cherry", 20],
          ["mango",  10],
          ["orange", 10],
          ["cat",     5],
          ["dog",     5],
          ["fox",     5],
          ["ant",     1],
        ].map { |k, v| create(:tag, name: k, post_count: v) }
      end

      it "orders secondary by name for post_count" do
        get tags_path(format: :json, search: { order: "post_count", hide_empty: "no" })
        expect(response).to(have_http_status(:ok))
        names = response.parsed_body.pluck("name")
        expect(names).to(eq(tags.map(&:name)))
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /tags/:id — show
  # ---------------------------------------------------------------------------

  describe "GET /tags/:id" do
    let(:tag) { create(:tag) }

    it "returns 200 when looking up by numeric ID" do
      get tag_path(tag.id)
      expect(response).to have_http_status(:ok)
    end

    it "returns 200 when looking up by name" do
      get tag_path(tag.name)
      expect(response).to have_http_status(:ok)
    end

    it "returns tag data as JSON" do
      get tag_path(tag.id, format: :json)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("id" => tag.id, "name" => tag.name)
    end

    it "returns 404 for a non-existent numeric ID" do
      get tag_path(0)
      expect(response).to have_http_status(:not_found)
    end

    it "returns 404 for a non-existent name" do
      get tag_path("this_tag_does_not_exist")
      expect(response).to have_http_status(:not_found)
    end
  end

  # ---------------------------------------------------------------------------
  # GET /tags/:id/edit — edit
  # ---------------------------------------------------------------------------

  describe "GET /tags/:id/edit" do
    let(:tag)            { create(:tag) }
    let(:locked_tag)     { create(:locked_tag) }
    let(:big_tag)        { create(:high_post_count_tag) }
    let(:meta_tag)       { create(:meta_tag) }
    let(:invalid_tag)    { create(:invalid_tag) }
    let(:lore_tag_name)  { "lore_subject_(lore)" }

    context "as anonymous" do
      it "redirects to login for HTML" do
        get edit_tag_path(tag)
        expect(response).to redirect_to(new_session_path(url: edit_tag_path(tag)))
      end

      it "returns 403 for JSON" do
        get edit_tag_path(tag, format: :json)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a member" do
      before { sign_in_as create(:user) }

      it "returns 200 for an editable tag" do
        get edit_tag_path(tag)
        expect(response).to have_http_status(:ok)
      end

      it "returns 403 for a locked tag" do
        get edit_tag_path(locked_tag)
        expect(response).to have_http_status(:forbidden)
      end

      it "returns 403 for a high-post-count tag" do
        get edit_tag_path(big_tag)
        expect(response).to have_http_status(:forbidden)
      end

      it "returns 403 for a meta-category tag" do
        get edit_tag_path(meta_tag)
        expect(response).to have_http_status(:forbidden)
      end

      it "returns 403 for an invalid-category tag" do
        get edit_tag_path(invalid_tag)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as an admin" do
      before { sign_in_as create(:admin_user) }

      it "returns 200 for a locked tag" do
        get edit_tag_path(locked_tag)
        expect(response).to have_http_status(:ok)
      end

      it "returns 200 for a high-post-count tag" do
        get edit_tag_path(big_tag)
        expect(response).to have_http_status(:ok)
      end

      it "returns 200 for a meta-category tag" do
        get edit_tag_path(meta_tag)
        expect(response).to have_http_status(:ok)
      end
    end

    context "when the referer is a wiki page" do
      before { sign_in_as create(:user) }

      it "returns 200 (from_wiki flag is view-layer only)" do
        get edit_tag_path(tag), headers: { "HTTP_REFERER" => "http://example.com/wiki_pages/some_page" }
        expect(response).to have_http_status(:ok)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # PATCH /tags/:id — update
  # ---------------------------------------------------------------------------

  describe "PATCH /tags/:id" do
    let(:tag)        { create(:tag, category: 0) }
    let(:locked_tag) { create(:locked_tag, category: 0) }

    context "as anonymous" do
      it "redirects to login for HTML" do
        patch tag_path(tag), params: { tag: { category: 1 } }
        expect(response).to redirect_to(new_session_path)
      end

      it "returns 403 for JSON" do
        patch tag_path(tag, format: :json), params: { tag: { category: 1 } }
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a member" do
      let(:member) { create(:user) }

      before { sign_in_as member }

      it "updates the category and redirects to the tag search" do
        patch tag_path(tag), params: { tag: { category: 1 } }
        expect(tag.reload.category).to eq(1)
        expect(response).to redirect_to(tags_path(search: { name_matches: tag.name, hide_empty: "no" }))
      end

      it "redirects to the wiki page when from_wiki is set" do
        patch tag_path(tag), params: { tag: { category: 1, from_wiki: "1" } }
        expect(response).to redirect_to(show_or_new_wiki_pages_path(title: WikiPage.normalize_name(tag.name)))
      end

      it "returns 403 when updating a locked tag" do
        patch tag_path(locked_tag), params: { tag: { category: 1 } }
        expect(response).to have_http_status(:forbidden)
      end

      it "does not allow a member to change is_locked" do
        patch tag_path(tag), params: { tag: { is_locked: true } }
        expect(tag.reload.is_locked).to be false
      end

      it "returns 204 No Content for JSON (respond_with default for PATCH)" do
        patch tag_path(tag, format: :json), params: { tag: { category: 1 } }
        expect(response).to have_http_status(:no_content)
      end
    end

    context "as an admin" do
      before { sign_in_as create(:admin_user) }

      it "allows setting is_locked to true" do
        patch tag_path(tag), params: { tag: { is_locked: true } }
        expect(tag.reload.is_locked).to be true
      end

      it "can update a locked tag" do
        patch tag_path(locked_tag), params: { tag: { category: 1 } }
        expect(locked_tag.reload.category).to eq(1)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # DELETE /tags/:id — destroy
  # ---------------------------------------------------------------------------

  describe "DELETE /tags/:id" do
    let(:tag) { create(:tag) }

    # Post.tag_match hits OpenSearch. Stub it in all destroy examples so tests
    # are self-contained without requiring an indexed search engine.
    # rubocop:disable RSpec/VerifiedDoubles
    let(:post_query_zero) { double(count_only: 0) }
    let(:post_query_one)  { double(count_only: 1) }
    # rubocop:enable RSpec/VerifiedDoubles

    before do
      allow(Post).to receive(:tag_match).and_return(post_query_zero)
    end

    context "as anonymous" do
      before do
        CurrentUser.user = nil
        CurrentUser.ip_addr = nil
      end

      it "redirects to login (non-GET access_denied for anonymous)" do
        delete tag_path(tag)
        expect(response).to redirect_to(new_session_path)
      end
    end

    context "as a member" do
      before { sign_in_as create(:user) }

      it "returns 403" do
        delete tag_path(tag)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a moderator" do
      before { sign_in_as create(:moderator_user) }

      it "returns 403" do
        delete tag_path(tag)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as an admin (bd_staff)" do
      before { sign_in_as create(:bd_staff_user) }

      it "destroys a clean tag and redirects to tags_path with notice" do
        delete tag_path(tag)
        expect(response).to redirect_to(tags_path)
        expect(flash[:notice]).to include("Tag destroyed")
        expect(Tag.find_by(id: tag.id)).to be_nil
      end

      it "removes the tag's subscriptions along with it" do
        sub = create(:tag_subscription, tag: tag)
        delete tag_path(tag)
        expect(Tag.find_by(id: tag.id)).to be_nil
        expect(TagSubscription.find_by(id: sub.id)).to be_nil
      end

      context "when the tag has posts" do
        before { allow(Post).to receive(:tag_match).and_return(post_query_one) }

        it "does not destroy the tag and includes the error in the notice" do
          delete tag_path(tag)
          expect(Tag.find_by(id: tag.id)).not_to be_nil
          expect(flash[:notice]).to include("Cannot delete tags that are present on posts")
        end
      end

      context "when the tag has an active alias" do
        before { create(:active_tag_alias, antecedent_name: tag.name) }

        it "does not destroy the tag and includes the error in the notice" do
          delete tag_path(tag)
          expect(Tag.find_by(id: tag.id)).not_to be_nil
          expect(flash[:notice]).to include("Cannot delete tags with active aliases")
        end
      end

      context "when the tag has an active implication" do
        before { create(:active_tag_implication, antecedent_name: tag.name) }

        it "does not destroy the tag and includes the error in the notice" do
          delete tag_path(tag)
          expect(Tag.find_by(id: tag.id)).not_to be_nil
          expect(flash[:notice]).to include("Cannot delete tags with active implications")
        end
      end

      context "when the tag has posts and an active alias" do
        before do
          allow(Post).to receive(:tag_match).and_return(post_query_one)
          create(:active_tag_alias, antecedent_name: tag.name)
        end

        it "includes both error messages joined by semicolons" do
          delete tag_path(tag)
          expect(flash[:notice]).to include("Cannot delete tags that are present on posts")
          expect(flash[:notice]).to include("Cannot delete tags with active aliases")
        end
      end
    end
  end

  # ---------------------------------------------------------------------------
  # POST /tags/preview — preview
  # ---------------------------------------------------------------------------

  describe "POST /tags/preview" do
    context "as anonymous" do
      it "redirects to login for HTML" do
        post preview_tags_path
        # POST is not a GET, so access_denied does not include the url param
        expect(response).to redirect_to(new_session_path)
      end
    end

    context "as a member" do
      before { sign_in_as create(:user) }

      it "returns 200 with application/json content type" do
        post preview_tags_path, params: { tags: "cat dog" }
        expect(response).to have_http_status(:ok)
        expect(response.content_type).to start_with("application/json")
      end

      it "returns valid JSON" do
        post preview_tags_path, params: { tags: "cat dog" }
        expect { response.parsed_body }.not_to raise_error
      end

      it "returns 200 with an empty tags param" do
        post preview_tags_path, params: { tags: "" }
        expect(response).to have_http_status(:ok)
        expect(response.content_type).to start_with("application/json")
      end
    end
  end
end
