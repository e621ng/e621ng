# frozen_string_literal: true

require "rails_helper"

#              Prefix Verb   URI Pattern                    Controller#Action
#       revert_artist PUT    /artists/:id/revert(.:format)  artists#revert {:id=>/[^\/]+?/, :format=>/json|html/}
# show_or_new_artists GET    /artists/show_or_new(.:format) artists#show_or_new {:format=>/json|html/}
#             artists GET    /artists(.:format)             artists#index {:format=>/json|html/}
#                     POST   /artists(.:format)             artists#create {:format=>/json|html/}
#          new_artist GET    /artists/new(.:format)         artists#new {:format=>/json|html/}
#         edit_artist GET    /artists/:id/edit(.:format)    artists#edit {:id=>/[^\/]+?/, :format=>/json|html/}
#              artist GET    /artists/:id(.:format)         artists#show {:id=>/[^\/]+?/, :format=>/json|html/}
#                     PATCH  /artists/:id(.:format)         artists#update {:id=>/[^\/]+?/, :format=>/json|html/}
#                     PUT    /artists/:id(.:format)         artists#update {:id=>/[^\/]+?/, :format=>/json|html/}
#                     DELETE /artists/:id(.:format)         artists#destroy {:id=>/[^\/]+?/, :format=>/json|html/}
RSpec.describe ArtistsController do
  before { skip "Artists routes not available in this fork" unless Rails.application.routes.url_helpers.respond_to?(:artists_path) }

  let(:admin) { create(:admin_user, created_at: 2.weeks.ago) }
  let(:user) { create(:user, created_at: 2.weeks.ago) }
  let(:artist) { CurrentUser.scoped(user) { create(:artist, creator: user, name: "artist1", notes: "message") } }
  let(:masao) { CurrentUser.scoped(user) { create(:artist, creator: user, name: "masao", url_string: "http://www.pixiv.net/member.php?id=32777") } }
  let(:artgerm) { CurrentUser.scoped(user) { create(:artist, creator: user, name: "artgerm", url_string: "http://artgerm.deviantart.com/") } }

  describe "show action" do
    it "redirects to the short URL by id" do
      get artist_path(artist)
      expect(response).to have_http_status(:moved_permanently)
      expect(response).to redirect_to(short_artist_path(artist.name, redirect: "no"))
    end

    it "redirects to the short URL by name" do
      get artist_path(id: artist.name)
      expect(response).to have_http_status(:moved_permanently)
      expect(response).to redirect_to(short_artist_path(artist.name))
    end

    it "redirects unknown names to the short URL" do
      get artist_path(id: "nobody")
      expect(response).to redirect_to(short_artist_path("nobody"))
    end

    it "returns 404 for an unknown id" do
      get artist_path(id: 999_999)
      expect(response).to have_http_status(:not_found)
    end

    it "work (json)" do
      get artist_path(artist, format: :json)
      expect(response).to have_http_status(:success)
      expect(response.parsed_body).to include("name" => artist.name, "urls" => [], "domains" => [])
    end

    it "work with name (json)" do
      get artist_path(id: artist.name, format: :json)
      expect(response).to have_http_status(:success)
    end

    it "returns 404 for an unknown name (json)" do
      get artist_path(id: "nobody", format: :json)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "new action" do
    it "render" do
      sign_in_as user
      get new_artist_path
      expect(response).to have_http_status(:success)
    end
  end

  describe "show_or_new action" do
    it "redirects a nonexistent artist to the short URL" do
      get show_or_new_artists_path(name: "nobody")
      expect(response).to have_http_status(:moved_permanently)
      expect(response).to redirect_to(short_artist_path("nobody"))
    end

    it "redirects an existing artist to the short URL" do
      get show_or_new_artists_path(name: masao.name)
      expect(response).to redirect_to(short_artist_path(masao.name))
    end

    it "normalizes the name" do
      get show_or_new_artists_path(name: "Some Artist")
      expect(response).to redirect_to(short_artist_path("some_artist"))
    end

    it "returns 404 without a name" do
      get show_or_new_artists_path
      expect(response).to have_http_status(:not_found)
    end

    it "not crash when name is a hash" do
      get show_or_new_artists_path, params: { name: { "$eq" => "lillymoo" } }
      expect(response).to have_http_status(:moved_permanently)
    end

    it "returns the artist (json)" do
      get show_or_new_artists_path(name: masao.name, format: :json)
      expect(response.parsed_body).to include("id" => masao.id)
    end

    it "returns 404 for a nonexistent artist (json)" do
      get show_or_new_artists_path(name: "nobody", format: :json)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "edit action" do
    it "render" do
      sign_in_as user
      get edit_artist_path(artist)
      expect(response).to have_http_status(:success)
    end
  end

  describe "index action" do
    it "render" do
      get(artists_path)
      expect(response).to have_http_status(:success)
    end

    describe "json" do
      def make_artist(name)
        CurrentUser.scoped(user) { create(:artist, creator: user, name: name, notes: "#{name} notes", url_string: "http://example.com/#{name}") }
      end

      def count_queries(&)
        count = 0
        counter = ->(*, payload) { count += 1 unless %w[SCHEMA TRANSACTION CACHE].include?(payload[:name]) || payload[:cached] }
        ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &)
        count
      end

      it "returns artists with urls and notes" do
        artist = make_artist("artist_a")
        get artists_path(format: :json)

        expect(response).to have_http_status(:success)
        body = response.parsed_body
        expect(body.size).to eq(1)
        expect(body.first.keys).to eq(%w[id name creator_id is_active group_name created_at updated_at other_names linked_user_id is_locked notes urls])
        expect(body.first).to include("id" => artist.id, "name" => "artist_a", "notes" => "artist_a notes")
        expect(body.first["urls"]).to contain_exactly(include("artist_id" => artist.id, "url" => "http://example.com/artist_a"))
      end

      it "returns an empty array when nothing matches" do
        get artists_path(format: :json, search: { name: "nobody" })
        expect(response.parsed_body).to eq([])
      end

      it "does not query per artist" do
        make_artist("artist_a")
        baseline = count_queries { get artists_path(format: :json) }

        %w[artist_b artist_c artist_d].each { |name| make_artist(name) }
        expect(count_queries { get artists_path(format: :json) }).to eq(baseline)
        expect(response.parsed_body.size).to eq(4)
      end
    end

    describe "sortable list" do
      include_context "with tag categories"

      before { artist }

      def sort_link(column)
        response.parsed_body.at_css(".index-list-header a.al-#{column}")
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

      it "renders the artist's id, post count and update time" do
        Tag.find_by(name: artist.name).update_columns(post_count: 3)
        get artists_path
        item = response.parsed_body.at_css("li#artist-#{artist.id}.artist-list-item")
        expect(item.at_css(".al-id").text.strip).to eq("##{artist.id}")
        expect(item.at_css(".al-name a")["href"]).to eq(short_artist_path(artist.name, redirect: "no"))
        expect(item.at_css(".al-name")["class"].split).to include("category-#{artist_tag_category}")
        expect(item.at_css(".al-posts").text.strip).to eq("3 posts")
        expect(Time.zone.parse(item.at_css(".al-updated time")["datetime"])).to eq(artist.updated_at.change(sec: 0))
      end

      it "shows 0 posts for an artist without a tag" do
        Tag.where(name: artist.name).delete_all
        get artists_path
        item = response.parsed_body.at_css("li#artist-#{artist.id}")
        expect(item.at_css(".al-posts").text.strip).to eq("0 posts")
        expect(item.at_css(".al-name")["class"]).to eq("al-name")
      end

      it "marks the id column as sorted by default, and its link reverses the order" do
        get artists_path
        expect(sorted(:id)).to eq("descending")
        expect(sort_link_order(:id)).to eq("id_asc")
        expect(sorted(:name)).to be_nil
        expect(sort_link_order(:name)).to eq("name")
      end

      it "sorts by name from A to Z in the search form's plain Name option, as the header does" do
        get artists_path
        options = response.parsed_body.css("#search_order option").to_h { |option| [option.text, option["value"]] }
        expect(options).to include("Name" => "name", "Name (desc)" => "name_desc")
        expect(options["Name"]).to eq(sort_link_order(:name))
      end

      it "reverses the order of the sorted column" do
        get artists_path, params: { search: { order: "post_count" } }
        expect(sorted(:posts)).to eq("descending")
        expect(sort_link_order(:posts)).to eq("post_count_asc")
        expect(sorted(:id)).to be_nil
      end

      it "treats the created_at order as the id column sorted descending" do
        get artists_path, params: { search: { order: "created_at" } }
        expect(sorted(:id)).to eq("descending")
      end

      it "offers every sort link order in the search form" do
        get artists_path
        options = response.parsed_body.css("select#search_order option").pluck("value")
        expect(options).to include(*ArtistsHelper::ARTIST_INDEX_SORTS.values.flat_map(&:keys))
      end

      it "keeps the other search params and drops the page" do
        get artists_path, params: { search: { any_name_matches: "art*", order: "name" }, page: 2, limit: 10 }
        params = Rack::Utils.parse_nested_query(URI.parse(sort_link(:name)["href"]).query)
        expect(params).to eq("search" => { "any_name_matches" => "art*", "order" => "name_desc" }, "limit" => "10")
      end

      it "keeps the search form closed when the list is only sorted" do
        get artists_path, params: { search: { order: "name" } }
        expect(response.parsed_body.at_css("#searchform")["style"]).to include("display:none")
      end

      it "opens the search form when the list is also filtered" do
        get artists_path, params: { search: { order: "name", any_name_matches: "art*" } }
        expect(response.parsed_body.at_css("#searchform")["style"].to_s).not_to include("display:none")
      end
    end
  end

  describe "create action" do
    it "correctly creates the artist when using the API" do
      attributes = attributes_for(:artist)
      attributes.delete(:is_active)
      attributes.delete(:is_locked)
      attributes[:other_names] = attributes[:other_names].join(",")
      expect do
        sign_in_as user
        post artists_path(format: :json), params: { artist: attributes }
        expect(response).to have_http_status(:created)
      end.to change(Artist, :count).from(0).to(1)

      artist = Artist.named(attributes[:name])
      expect(artist).not_to be_nil
    end

    it "correctly redirects to the created artist's page" do
      attributes = attributes_for(:artist)
      attributes.delete(:is_active)
      attributes.delete(:is_locked)
      attributes[:other_names] = attributes[:other_names].join(",")
      expect do
        sign_in_as user
        post artists_path, params: { artist: attributes }
        expect(response).to have_http_status(:redirect)
      end.to change(Artist, :count).from(0).to(1)

      artist = Artist.named(attributes[:name])
      expect(artist).not_to be_nil
      expect(response).to redirect_to(short_artist_path(artist.name, redirect: "no"))
    end
  end

  describe "update action" do
    it "updates the artist's url_string" do
      expect(artist.url_string).to eq("")
      sign_in_as user
      put artist_path(artist), params: { artist: { url_string: "http://example.com" }, format: :json }
      expect(response).to have_http_status(:success)
      expect(artist.reload.url_string).to eq("http://example.com")
    end

    describe "with an artist that has notes" do
      let(:artist) { CurrentUser.scoped(admin) { create(:artist, creator: admin, name: "aaa", notes: "testing", url_string: "http://example.com") } }
      let(:wiki_page) { artist.wiki_page }

      # Ensure proper order of operations
      before { wiki_page }

      it "updates notes and urls and touches the wiki page timestamp" do
        old_timestamp = wiki_page.updated_at
        travel_to(1.minute.from_now) do
          sign_in_as user
          put artist_path(artist.id), params: { artist: { notes: "rex", url_string: "http://example.com\nhttp://monet.com" } }
        end
        artist.reload
        wiki_page = artist.wiki_page
        expect(artist.notes).to eq("rex")
        expect(wiki_page.updated_at).not_to eq(old_timestamp)
        assert_redirected_to(short_artist_path(artist.name, redirect: "no"))
      end

      it "sets the wiki page timestamp to the time of the update" do
        old_timestamp = wiki_page.updated_at
        frozen_at = 1.minute.since(old_timestamp)
        travel_to(frozen_at) do
          sign_in_as user
          put artist_path(artist.id), params: { artist: { notes: "rex", url_string: "http://example.com\nhttp://monet.com" } }
        end
        artist.reload
        wiki_page = artist.wiki_page
        expect(artist.notes).to eq("rex")
        expect(wiki_page.updated_at).to be_within(1.second).of(frozen_at)
        expect(response).to redirect_to(short_artist_path(artist.name, redirect: "no"))
      end

      it "not touch the updater_id and updated_at fields when nothing is changed" do
        old_timestamp = wiki_page.updated_at
        old_updater_id = wiki_page.updater_id

        travel_to(1.minute.from_now) do
          CurrentUser.scoped(create(:user)) { artist.update(notes: "testing") }
        end

        artist.reload
        wiki_page = artist.wiki_page
        expect(wiki_page.updated_at.to_i).to be_within(1).of(old_timestamp.to_i)
        expect(wiki_page.updater_id).to eq(old_updater_id)
      end

      describe "when renaming an artist" do
        it "automatically renames the artist's wiki page" do
          # Instatiate it first to ensure wiki page is properly created.
          artist
          expect(WikiPage.count).to be(1)
          sign_in_as user
          expect { put artist_path(artist.id), params: { artist: { name: "bbb", notes: "more testing" } } }.not_to change(WikiPage, :count)
          wiki_page.reload
          expect(wiki_page.title).to eq("bbb")
          expect(wiki_page.body).to eq("more testing")
          expect(response).to redirect_to(short_artist_path("bbb", redirect: "no"))
        end
      end
    end
  end

  describe "destroy action" do
    it "deletes the artist and logs a ModAction" do
      artist
      sign_in_as admin
      expect { delete artist_path(artist) }.to change(Artist, :count).by(-1) & change(ModAction, :count).by(1)
      assert_redirected_to(artists_path)
      assert_raises(ActiveRecord::RecordNotFound) { artist.reload }
    end
  end

  describe "revert action" do
    it "reverts the artist to the specified version" do
      CurrentUser.scoped(user) do
        artist.update(name: "xyz")
        artist.update(name: "abc")
      end
      version = artist.versions.first
      sign_in_as user
      put revert_artist_path(artist.id), params: { version_id: version.id }
      expect(artist.reload.name).to eq("artist1")
      assert_redirected_to(short_artist_path(artist.name, redirect: "no"))
    end

    it "not allow reverting to a previous version of another artist" do
      artist2 = CurrentUser.scoped(user) { create(:artist, creator: user) }
      sign_in_as user
      put artist_path(artist.id), params: { version_id: artist2.versions.first.id }
      artist.reload
      expect(artist2.name).not_to eq(artist.name)
      assert_redirected_to(short_artist_path(artist.name, redirect: "no"))
    end
  end

  describe "with a dnp entry" do
    let(:bd_user) { create(:bd_staff_user) }
    let(:avoid_posting) { CurrentUser.scoped(bd_user) { create(:avoid_posting, artist: artist) } }

    before do
      avoid_posting
    end

    it "not allow destroying" do
      assert_no_difference("Artist.count") do
        sign_in_as bd_user
        delete artist_path(artist)
      end
    end

    # technical restriction
    it "not allow destroying even if the dnp is inactive" do
      CurrentUser.scoped(bd_user) do
        avoid_posting.update(is_active: false)
        assert_no_difference("Artist.count") do
          sign_in_as bd_user
          delete artist_path(artist)
        end
      end
    end

    it "not allow editing protected properties" do
      janitor = create(:janitor_user)
      name = artist.name
      group_name = artist.group_name
      other_names = artist.other_names
      expect do
        CurrentUser.scoped(janitor) do
          sign_in_as janitor
          put artist_path(artist), params: { artist: { name: "another_name", group_name: "some_group", other_names: "some other names" } }
        end
        # TODO: Return an appropriate response code here
        expect(response).to have_http_status(:success)
      end.not_to change(ModAction, :count)

      artist.reload
      expect(artist.name).to eq(name)
      expect(artist.group_name).to eq(group_name)
      expect(artist.other_names).to eq(other_names)
      expect(artist.wiki_page.reload.title).to eq(name)
      expect(avoid_posting.reload.artist_name).to eq(name)
    end
  end
end
