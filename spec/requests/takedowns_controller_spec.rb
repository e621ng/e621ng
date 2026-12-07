# frozen_string_literal: true

require "rails_helper"

RSpec.describe TakedownsController do
  include_context "as admin"

  let(:member)   { create(:user) }
  let(:bd_staff) { create(:bd_staff_user) }
  # Source must be non-nil: the show view calls source.match(...) without a nil guard.
  let(:takedown) { create(:takedown, source: "http://example.com") }

  # ---------------------------------------------------------------------------
  # GET /takedowns — index
  # ---------------------------------------------------------------------------

  describe "GET /takedowns" do
    it "returns 200 for anonymous" do
      get takedowns_path
      expect(response).to have_http_status(:ok)
    end

    it "returns a JSON array for anonymous" do
      get takedowns_path(format: :json)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to be_an(Array)
    end

    context "with takedowns of different statuses" do
      let!(:pending_takedown)  { create(:takedown) }
      let!(:approved_takedown) { create(:takedown).tap { |t| t.update_columns(status: "approved") } }

      it "filters by status=pending" do
        get takedowns_path(search: { status: "pending" }, format: :json)
        ids = response.parsed_body.pluck("id")
        expect(ids).to include(pending_takedown.id)
        expect(ids).not_to include(approved_takedown.id)
      end

      it "filters by status=approved" do
        get takedowns_path(search: { status: "approved" }, format: :json)
        ids = response.parsed_body.pluck("id")
        expect(ids).to include(approved_takedown.id)
        expect(ids).not_to include(pending_takedown.id)
      end
    end

    it "accepts moderator-level search params as bd_staff" do
      sign_in_as bd_staff
      get takedowns_path(search: { source: "http://example.com" }, format: :json)
      expect(response).to have_http_status(:ok)
    end
  end

  # ---------------------------------------------------------------------------
  # GET /takedowns/:id — show
  # ---------------------------------------------------------------------------

  describe "GET /takedowns/:id" do
    it "returns 200 for anonymous" do
      get takedown_path(takedown)
      expect(response).to have_http_status(:ok)
    end

    it "returns 200 when the vericode matches" do
      get takedown_path(takedown, code: takedown.vericode)
      expect(response).to have_http_status(:ok)
    end

    it "returns the takedown as JSON" do
      get takedown_path(takedown, format: :json)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to be_a(Hash)
      expect(response.parsed_body).to include("id" => takedown.id, "status" => "pending")
    end

    it "does not expose hidden attributes in JSON, even when the vericode matches" do
      get takedown_path(takedown, code: takedown.vericode, format: :json)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.keys).not_to include(
        "source", "vericode", "email", "reason", "instructions", "post_ids", "del_post_ids", "creator_id", "notes", "creator_ip_addr"
      )
    end

    it "renders an inactive takedown with its disputed posts when the vericode matches" do
      td = create(:takedown_with_post, source: "http://example.com")
      td.update_columns(status: "inactive")

      get takedown_path(td, code: td.vericode)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("marked as inactive")
      expect(response.body).to include("post ##{td.post_array.first}")
    end

    it "renders the post editor rows and row template for an admin" do
      td = create(:takedown_with_post, source: "http://example.com")
      post_id = td.post_array.first
      td.update_columns(del_post_ids: post_id.to_s)
      sign_in_as create(:admin_user)

      get takedown_path(td)

      page = Nokogiri::HTML(response.body)
      label = page.at_css("label[for='takedown_posts_#{post_id}']")
      expect(label[:class]).to include("takedown-post-delete")
      expect(label.at_css("span").text).to eq("Delete")
      expect(page.at_css("#takedown_posts_#{post_id}")[:checked]).to be_present
      expect(page.at_css("#takedown-post-template .takedown-post")).to be_present
    end
  end

  # ---------------------------------------------------------------------------
  # GET /takedowns/new — new
  # ---------------------------------------------------------------------------

  describe "GET /takedowns/new" do
    it "returns 200 for anonymous when takedowns are enabled" do
      get new_takedown_path
      expect(response).to have_http_status(:ok)
    end

    it "blocks access when takedowns are disabled" do
      allow(Security::Lockdown).to receive(:takedowns_disabled?).and_return(true)
      get new_takedown_path
      # Anonymous + HTML + GET → redirect to login
      expect(response).to redirect_to(new_session_path(url: new_takedown_path))
    end

    it "returns 403 for a signed-in member when takedowns are disabled" do
      sign_in_as member
      allow(Security::Lockdown).to receive(:takedowns_disabled?).and_return(true)
      get new_takedown_path
      expect(response).to have_http_status(:forbidden)
    end
  end

  # ---------------------------------------------------------------------------
  # GET /takedowns/:id/edit — edit
  # ---------------------------------------------------------------------------

  describe "GET /takedowns/:id/edit" do
    it "redirects anonymous to the login page" do
      get edit_takedown_path(takedown)
      expect(response).to redirect_to(new_session_path(url: edit_takedown_path(takedown)))
    end

    it "returns 403 for a member" do
      sign_in_as member
      get edit_takedown_path(takedown)
      expect(response).to have_http_status(:forbidden)
    end

    # FIXME: edit.html.erb does not exist — the action has no view template.
    # it "returns 200 for bd_staff" do
    #   sign_in_as bd_staff
    #   get edit_takedown_path(takedown)
    #   expect(response).to have_http_status(:ok)
    # end
  end

  # ---------------------------------------------------------------------------
  # POST /takedowns — create
  # ---------------------------------------------------------------------------

  describe "POST /takedowns" do
    let(:valid_params) do
      { takedown: { email: "dmca@example.com", reason: "This infringes my copyright.", instructions: "Remove all copies." } }
    end

    it "creates a takedown and redirects to show with the vericode" do
      expect { post takedowns_path, params: valid_params }.to change(Takedown, :count).by(1)
      expect(response).to redirect_to(takedown_path(id: Takedown.last.id, code: Takedown.last.vericode))
    end

    it "re-renders new when validation fails" do
      expect do
        post takedowns_path, params: { takedown: { email: "", reason: "", instructions: "" } }
      end.not_to change(Takedown, :count)
      expect(response).to have_http_status(:ok)
    end

    context "when takedowns are disabled" do
      before { allow(Security::Lockdown).to receive(:takedowns_disabled?).and_return(true) }

      it "redirects anonymous to login" do
        post takedowns_path, params: valid_params
        expect(response).to redirect_to(new_session_path)
      end

      it "returns 403 for a signed-in member" do
        sign_in_as member
        post takedowns_path, params: valid_params
        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # PATCH /takedowns/:id — update
  # ---------------------------------------------------------------------------

  describe "PATCH /takedowns/:id" do
    # takedown_posts intentionally omitted: passing "" raises because apply_posts calls #each on a String.
    let(:update_params) { { takedown: { notes: "Updated notes.", reason_hidden: false } } }

    context "as anonymous" do
      it "redirects HTML to the login page" do
        patch takedown_path(takedown), params: update_params
        expect(response).to redirect_to(new_session_path)
      end

      it "returns 403 for JSON" do
        patch takedown_path(takedown, format: :json), params: update_params
        expect(response).to have_http_status(:forbidden)
      end
    end

    it "returns 403 for a member" do
      sign_in_as member
      patch takedown_path(takedown), params: update_params
      expect(response).to have_http_status(:forbidden)
    end

    context "as bd_staff" do
      before { sign_in_as bd_staff }

      it "updates the takedown and sets a success flash" do
        patch takedown_path(takedown), params: update_params
        expect(takedown.reload.notes).to eq("Updated notes.")
        expect(flash[:notice]).to eq("Takedown request updated")
      end

      it "moves a pending takedown to inactive" do
        patch takedown_path(takedown), params: { takedown: update_params[:takedown].merge(status: "inactive") }
        expect(takedown.reload.status).to eq("inactive")
      end

      it "moves an inactive takedown back to pending" do
        takedown.update_columns(status: "inactive")
        patch takedown_path(takedown), params: { takedown: update_params[:takedown].merge(status: "pending") }
        expect(takedown.reload.status).to eq("pending")
      end

      it "ignores a status that is not pending or inactive" do
        patch takedown_path(takedown), params: { takedown: update_params[:takedown].merge(status: "approved") }
        expect(takedown.reload.status).to eq("pending")
      end

      it "does not reopen a completed takedown" do
        takedown.update_columns(status: "denied")
        patch takedown_path(takedown), params: { takedown: update_params[:takedown].merge(status: "pending") }
        expect(takedown.reload.status).to eq("denied")
      end

      it "enqueues a TakedownJob when process_takedown is truthy" do
        patch takedown_path(takedown), params: update_params.merge(process_takedown: "1", delete_reason: "DMCA")
        expect(TakedownJob).to have_enqueued_sidekiq_job
      end
    end
  end

  # ---------------------------------------------------------------------------
  # DELETE /takedowns/:id — destroy
  # ---------------------------------------------------------------------------

  describe "DELETE /takedowns/:id" do
    it "redirects anonymous to the login page" do
      delete takedown_path(takedown)
      expect(response).to redirect_to(new_session_path)
    end

    it "returns 403 for a member" do
      sign_in_as member
      delete takedown_path(takedown)
      expect(response).to have_http_status(:forbidden)
    end

    context "as bd_staff" do
      before { sign_in_as bd_staff }

      it "destroys the takedown" do
        td_id = takedown.id
        expect { delete takedown_path(takedown) }.to change(Takedown, :count).by(-1)
        expect(Takedown.find_by(id: td_id)).to be_nil
      end

      it "logs a ModAction" do
        td_id = takedown.id
        delete takedown_path(takedown)
        expect(ModAction.last.action).to eq("takedown_delete")
        expect(ModAction.last[:values]).to include("takedown_id" => td_id)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # POST /takedowns/:id/add_by_ids — add_by_ids
  # ---------------------------------------------------------------------------

  describe "POST /takedowns/:id/add_by_ids" do
    let(:post_record) { create(:post) }

    it "returns 403 for a member" do
      sign_in_as member
      post add_by_ids_takedown_path(takedown, format: :json), params: { post_ids: post_record.id.to_s }
      expect(response).to have_http_status(:forbidden)
    end

    it "returns JSON with added count for bd_staff" do
      sign_in_as bd_staff
      post add_by_ids_takedown_path(takedown, format: :json), params: { post_ids: post_record.id.to_s }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("added_count", "added_post_ids")
    end
  end

  # ---------------------------------------------------------------------------
  # POST /takedowns/:id/add_by_tags — add_by_tags
  # ---------------------------------------------------------------------------

  describe "POST /takedowns/:id/add_by_tags" do
    it "returns 403 for a member" do
      sign_in_as member
      post add_by_tags_takedown_path(takedown, format: :json), params: { post_tags: "tagme" }
      expect(response).to have_http_status(:forbidden)
    end

    it "returns JSON with added count for bd_staff" do
      sign_in_as bd_staff
      post add_by_tags_takedown_path(takedown, format: :json), params: { post_tags: "tagme" }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("added_count", "added_post_ids")
    end
  end

  # ---------------------------------------------------------------------------
  # POST /takedowns/count_matching_posts — count_matching_posts
  # ---------------------------------------------------------------------------

  describe "POST /takedowns/count_matching_posts" do
    it "returns 403 for a member" do
      sign_in_as member
      post count_matching_posts_takedowns_path(format: :json), params: { post_tags: "tagme" }
      expect(response).to have_http_status(:forbidden)
    end

    it "returns matched_post_count JSON for bd_staff" do
      sign_in_as bd_staff
      post count_matching_posts_takedowns_path(format: :json), params: { post_tags: "tagme" }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("matched_post_count")
    end

    it "excludes deleted posts, matching add_by_tags" do
      sign_in_as bd_staff
      query = instance_double(DocumentStore::Response, count_only: 7)
      allow(Post).to receive(:tag_match_system).and_return(query)
      post count_matching_posts_takedowns_path(format: :json), params: { post_tags: "tagme" }, as: :json
      expect(Post).to have_received(:tag_match_system).with("tagme -status:deleted")
      expect(response.parsed_body).to eq("matched_post_count" => 7)
    end
  end

  # ---------------------------------------------------------------------------
  # POST /takedowns/:id/remove_by_ids — remove_by_ids
  # ---------------------------------------------------------------------------

  describe "POST /takedowns/:id/remove_by_ids" do
    let(:td_with_post) { create(:takedown_with_post) }

    it "returns 403 for a member" do
      sign_in_as member
      post remove_by_ids_takedown_path(td_with_post, format: :json), params: { post_ids: "" }
      expect(response).to have_http_status(:forbidden)
    end

    it "returns 204 for bd_staff" do
      sign_in_as bd_staff
      post remove_by_ids_takedown_path(td_with_post, format: :json), params: { post_ids: "" }
      expect(response).to have_http_status(:no_content)
    end
  end

  # ---------------------------------------------------------------------------
  # POST /takedowns/:id/clear_posts — clear_posts
  # ---------------------------------------------------------------------------

  describe "POST /takedowns/:id/clear_posts" do
    let(:td_with_post) { create(:takedown_with_post) }

    it "returns 403 for a member" do
      sign_in_as member
      post clear_posts_takedown_path(td_with_post, format: :json)
      expect(response).to have_http_status(:forbidden)
      expect(td_with_post.reload.post_array).not_to be_empty
    end

    it "removes every post and returns the count for bd_staff" do
      sign_in_as bd_staff
      post clear_posts_takedown_path(td_with_post, format: :json)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("removed_count" => 1)
      expect(td_with_post.reload.post_array).to be_empty
    end
  end
end
