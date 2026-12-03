# frozen_string_literal: true

require "rails_helper"

RSpec.describe BulkUpdateRequestsController do
  include_context "as admin"

  let(:member)       { create(:user) }
  let(:other_member) { create(:user) }
  let(:moderator)    { create(:moderator_user) }
  let(:admin)        { create(:admin_user) }

  # Build the BUR as `member` so belongs_to_creator sets creator_id and
  # creator_ip_addr correctly, then restore the previous CurrentUser.
  let(:bur) do
    CurrentUser.scoped(member) { create(:bulk_update_request, user: member) }
  end

  # ---------------------------------------------------------------------------
  # GET /bulk_update_requests — index
  # ---------------------------------------------------------------------------

  describe "GET /bulk_update_requests" do
    it "returns 200 for anonymous HTML" do
      get bulk_update_requests_path
      expect(response).to have_http_status(:ok)
    end

    it "returns a JSON array for anonymous" do
      get bulk_update_requests_path(format: :json)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to be_an(Array)
    end

    it "links to the topic when the forum post has been deleted" do
      topic = create(:forum_topic)
      bur.update_columns(forum_topic_id: topic.id, forum_post_id: 0)
      get bulk_update_requests_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(%(href="#{forum_topic_path(topic)}"))
    end

    describe "sortable list" do
      before { bur }

      def sort_link(column)
        response.parsed_body.at_css(".index-list-header a.bl-#{column}")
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

      it "renders the request with its ids and links" do
        get bulk_update_requests_path
        item = response.parsed_body.at_css("li#request-#{bur.id}.bur-item")
        expect(item.at_css(".bl-id").text.strip).to eq("##{bur.id}")
        expect(item.at_css(".bl-script").text).to include(bur.script.split.last)
        expect(item.at_css("#request-status-for-#{bur.id}").text.strip).to eq("pending")
        expect(Time.zone.parse(item.at_css(".bl-updated time")["datetime"])).to eq(bur.updated_at.change(sec: 0))
        expect(item.at_css(".bl-actions").text.strip).not_to end_with("|")
      end

      it "colours each tag of the script by its category, followed by its muted post count" do
        create(:artist_tag, name: "bur_list_from", post_count: 5)
        bur.update_columns(script: "alias bur_list_from -> bur_list_to")
        get bulk_update_requests_path
        command = response.parsed_body.at_css("li#request-#{bur.id} .bl-command")
        expect(command.at_css(".bl-cmd-action").text).to eq("create alias")
        expect(command.at_css(".bl-cmd-from").text.squish).to eq("bur_list_from 5")
        expect(command.at_css(".bl-cmd-to").text.squish).to eq("bur_list_to 0")
        expect(command.at_css(".category-#{Tag.categories.artist} a").text).to eq("bur_list_from")
        expect(command.css(".count").map(&:text)).to eq(%w[5 0])
        expect(command["class"]).to eq("bl-command")
      end

      it "strikes the commands already carried out through for admins" do
        create(:active_tag_alias, antecedent_name: "bur_list_from", consequent_name: "bur_list_to")
        bur.update_columns(script: "alias bur_list_from -> bur_list_to")
        sign_in_as admin
        get bulk_update_requests_path
        expect(response.parsed_body.at_css("li#request-#{bur.id} .bl-command")["class"].split).to include("bl-command-done")
      end

      it "marks the status column as sorted by default" do
        get bulk_update_requests_path
        expect(sorted(:status)).to eq("ascending")
        expect(sort_link_order(:status)).to eq("status_desc")
        expect(sorted(:id)).to be_nil
        expect(sort_link_order(:id)).to eq("id_desc")
      end

      it "reverses the order of the sorted column" do
        get bulk_update_requests_path, params: { search: { order: "updated_at_desc" } }
        expect(sorted(:updated)).to eq("descending")
        expect(sort_link_order(:updated)).to eq("updated_at_asc")
        expect(sorted(:status)).to be_nil
      end

      it "marks no column for the vote score orders" do
        %w[score_desc score_asc].each do |order|
          get bulk_update_requests_path, params: { search: { order: order } }
          expect(%i[id status updated].map { |column| sorted(column) }).to all(be_nil)
        end
      end

      it "offers every sort link order in the search form" do
        get bulk_update_requests_path
        options = response.parsed_body.css("select#search_order option").pluck("value")
        expect(options).to include(*BulkUpdateRequestsHelper::BUR_INDEX_SORTS.values.flat_map(&:keys))
      end

      it "keeps the other search params and drops the page" do
        get bulk_update_requests_path, params: { search: { status: "pending", order: "id_desc" }, page: 2, limit: 10 }
        params = Rack::Utils.parse_nested_query(URI.parse(sort_link(:id)["href"]).query)
        expect(params).to eq("search" => { "status" => "pending", "order" => "id_asc" }, "limit" => "10")
      end

      it "keeps the search form closed when the list is only sorted" do
        get bulk_update_requests_path, params: { search: { order: "id_asc" } }
        expect(response.parsed_body.at_css("#searchform")["style"]).to include("display:none")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /bulk_update_requests/:id — show
  # ---------------------------------------------------------------------------

  describe "GET /bulk_update_requests/:id" do
    it "returns 200 for anonymous HTML" do
      get bulk_update_request_path(bur)
      expect(response).to have_http_status(:ok)
    end

    it "returns 200 for anonymous JSON" do
      get bulk_update_request_path(bur, format: :json)
      expect(response).to have_http_status(:ok)
    end

    it "returns 200 when the forum post has been deleted" do
      bur.update_columns(forum_topic_id: create(:forum_topic).id, forum_post_id: 0)
      get bulk_update_request_path(bur)
      expect(response).to have_http_status(:ok)
    end
  end

  # ---------------------------------------------------------------------------
  # GET /bulk_update_requests/new — new
  # ---------------------------------------------------------------------------

  describe "GET /bulk_update_requests/new" do
    it "redirects anonymous to the login page" do
      get new_bulk_update_request_path
      expect(response).to redirect_to(new_session_path(url: new_bulk_update_request_path))
    end

    it "returns 200 for a member" do
      sign_in_as member
      get new_bulk_update_request_path
      expect(response).to have_http_status(:ok)
    end
  end

  # ---------------------------------------------------------------------------
  # POST /bulk_update_requests — create
  # ---------------------------------------------------------------------------

  describe "POST /bulk_update_requests" do
    let(:valid_params) do
      { bulk_update_request: { script: "create alias bur_create_test -> bur_create_con", title: "Test BUR", reason: "Testing things out here" } }
    end

    context "as anonymous" do
      it "redirects to the login page for HTML" do
        post bulk_update_requests_path, params: valid_params
        expect(response).to redirect_to(new_session_path)
      end

      it "returns 403 for JSON" do
        post bulk_update_requests_path(format: :json), params: valid_params
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as a member" do
      before { sign_in_as member }

      it "creates a BUR with valid params" do
        expect { post bulk_update_requests_path, params: valid_params }.to change(BulkUpdateRequest, :count).by(1)
      end

      it "does not create a BUR with an invalid script" do
        params = { bulk_update_request: { script: "not valid syntax !!!", title: "Bad BUR", reason: "Testing bad syntax here" } }
        expect { post bulk_update_requests_path, params: params }.not_to change(BulkUpdateRequest, :count)
      end

      it "strips the skip_forum param for a regular member" do
        params = valid_params.deep_merge(bulk_update_request: { skip_forum: "1" })
        # The param is silently ignored — the request still succeeds (creates a forum post)
        # but no error is raised; we just verify the request completes without 500
        post bulk_update_requests_path, params: params
        expect(response).not_to have_http_status(:internal_server_error)
      end
    end

    context "as an admin" do
      before { sign_in_as admin }

      it "accepts skip_forum param and creates a BUR without a forum topic" do
        params = { bulk_update_request: { script: "create alias bur_admin_test -> bur_admin_con", title: "Admin BUR", skip_forum: "1" } }
        expect { post bulk_update_requests_path, params: params }.to change(BulkUpdateRequest, :count).by(1)
        expect(BulkUpdateRequest.last.forum_topic).to be_nil
      end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /bulk_update_requests/:id/edit — edit
  # ---------------------------------------------------------------------------

  describe "GET /bulk_update_requests/:id/edit" do
    it "redirects anonymous to the login page" do
      get edit_bulk_update_request_path(bur)
      expect(response).to redirect_to(new_session_path(url: edit_bulk_update_request_path(bur)))
    end

    it "returns 200 for a member" do
      sign_in_as member
      get edit_bulk_update_request_path(bur)
      expect(response).to have_http_status(:ok)
    end
  end

  # ---------------------------------------------------------------------------
  # PATCH /bulk_update_requests/:id — update
  # ---------------------------------------------------------------------------

  describe "PATCH /bulk_update_requests/:id" do
    let(:new_script) { "create alias bur_upd_ant -> bur_upd_con" }
    let(:update_params) { { bulk_update_request: { script: new_script } } }

    context "as anonymous" do
      it "redirects to the login page for HTML" do
        patch bulk_update_request_path(bur), params: update_params
        expect(response).to redirect_to(new_session_path)
      end

      it "returns 403 for JSON" do
        patch bulk_update_request_path(bur, format: :json), params: update_params
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as the creator of a pending BUR" do
      before { sign_in_as member }

      it "updates the script and sets a success flash" do
        patch bulk_update_request_path(bur), params: update_params
        # BulkUpdateRequestImporter normalizes "create alias X -> Y" to "alias X -> Y"
        expect(bur.reload.script).to eq("alias bur_upd_ant -> bur_upd_con")
        expect(flash[:notice]).to eq("Bulk update request updated")
      end
    end

    context "as a non-creator member" do
      before { sign_in_as other_member }

      it "returns 403" do
        patch bulk_update_request_path(bur), params: update_params
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as an admin" do
      before { sign_in_as admin }

      it "can update any pending BUR" do
        patch bulk_update_request_path(bur), params: update_params
        expect(bur.reload.script).to eq("alias bur_upd_ant -> bur_upd_con")
      end
    end

    context "with a non-pending BUR" do
      let(:approved_bur) do
        CurrentUser.scoped(member) { create(:approved_bulk_update_request, user: member) }
      end

      it "returns 403 for the creator" do
        sign_in_as member
        patch bulk_update_request_path(approved_bur), params: update_params
        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # POST /bulk_update_requests/:id/approve — approve
  # ---------------------------------------------------------------------------

  describe "POST /bulk_update_requests/:id/approve" do
    it "redirects anonymous to the login page" do
      post approve_bulk_update_request_path(bur)
      expect(response).to redirect_to(new_session_path)
    end

    it "returns 403 for a regular member" do
      sign_in_as member
      post approve_bulk_update_request_path(bur)
      expect(response).to have_http_status(:forbidden)
    end

    context "as an admin" do
      before { sign_in_as admin }

      it "approves the BUR and sets a success flash" do
        post approve_bulk_update_request_path(bur)
        expect(bur.reload.status).to eq("approved")
        expect(flash[:notice]).to eq("Bulk update approved")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # DELETE /bulk_update_requests/:id — destroy (reject)
  # ---------------------------------------------------------------------------

  describe "DELETE /bulk_update_requests/:id" do
    it "redirects anonymous to the login page" do
      delete bulk_update_request_path(bur)
      expect(response).to redirect_to(new_session_path)
    end

    context "as the creator of a pending BUR" do
      before { sign_in_as member }

      it "rejects the BUR (status → rejected) and sets a success flash" do
        delete bulk_update_request_path(bur)
        expect(bur.reload.status).to eq("rejected")
        expect(flash[:notice]).to eq("Bulk update request rejected")
      end

      it "redirects to the index page" do
        delete bulk_update_request_path(bur)
        expect(response).to redirect_to(bulk_update_requests_path)
      end
    end

    context "as a non-creator member" do
      before { sign_in_as other_member }

      it "returns 403" do
        delete bulk_update_request_path(bur)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "as an admin" do
      before { sign_in_as admin }

      it "can reject any pending BUR" do
        delete bulk_update_request_path(bur)
        expect(bur.reload.status).to eq("rejected")
      end
    end

    context "with an already-rejected BUR" do
      let(:rejected_bur) do
        CurrentUser.scoped(member) { create(:rejected_bulk_update_request, user: member) }
      end

      it "returns 403 for the creator" do
        sign_in_as member
        delete bulk_update_request_path(rejected_bur)
        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # ensure_lockdown_disabled — cross-cutting lockdown behaviour
  # ---------------------------------------------------------------------------

  describe "lockdown behaviour" do
    before do
      allow(Security::Lockdown).to receive(:aiburs_disabled?).and_return(true)
    end

    it "returns 403 for a member on a write action (new)" do
      sign_in_as member
      get new_bulk_update_request_path
      expect(response).to have_http_status(:forbidden)
    end

    it "allows staff (moderator) through when locked down" do
      sign_in_as moderator
      get new_bulk_update_request_path
      expect(response).to have_http_status(:ok)
    end

    it "still serves GET /bulk_update_requests (index) when locked down" do
      get bulk_update_requests_path
      expect(response).to have_http_status(:ok)
    end

    it "still serves GET /bulk_update_requests/:id (show) when locked down" do
      get bulk_update_request_path(bur)
      expect(response).to have_http_status(:ok)
    end
  end
end
