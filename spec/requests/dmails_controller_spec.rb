# frozen_string_literal: true

require "rails_helper"

RSpec.describe DmailsController do
  include_context "as admin"

  let(:sender)    { create(:user) }
  let(:recipient) { create(:user) }
  let(:other)     { create(:user) }
  let(:janitor) { create(:janitor_user) }
  let(:moderator) { create(:moderator_user) }
  let(:admin)     { create(:admin_user) }

  # recipient's copy (owner_id == to_id by factory default)
  let(:dmail) { create(:dmail, from: sender, to: recipient) }

  # ---------------------------------------------------------------------------
  # GET /dmails — index
  # ---------------------------------------------------------------------------

  describe "GET /dmails" do
    it "redirects anonymous to the login page" do
      get dmails_path
      expect(response).to redirect_to(new_session_path(url: dmails_path))
    end

    it "returns 200 for a signed-in member" do
      sign_in_as recipient
      get dmails_path
      expect(response).to have_http_status(:ok)
    end

    it "returns a JSON array" do
      sign_in_as recipient
      get dmails_path(format: :json)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to be_an(Array)
    end

    it "includes dmails owned by the current user" do
      id = dmail.id # force creation before the request resets CurrentUser
      sign_in_as recipient
      get dmails_path(format: :json)
      expect(response.parsed_body.pluck("id")).to include(id)
    end

    it "does not include dmails owned by another user" do
      id = dmail.id # force creation before the request resets CurrentUser
      sign_in_as other
      get dmails_path(format: :json)
      expect(response.parsed_body.pluck("id")).not_to include(id)
    end

    it "sets the dmail_folder cookie when folder and set_default_folder params are given" do
      sign_in_as recipient
      get dmails_path, params: { folder: "sent", set_default_folder: "1" }
      expect(response.cookies["dmail_folder"]).to eq("sent")
    end
  end

  # ---------------------------------------------------------------------------
  # GET /dmails/new — new
  # ---------------------------------------------------------------------------

  describe "GET /dmails/new" do
    it "redirects anonymous to the login page" do
      get new_dmail_path
      expect(response).to redirect_to(new_session_path(url: new_dmail_path))
    end

    it "returns 200 for a signed-in member" do
      sign_in_as sender
      get new_dmail_path
      expect(response).to have_http_status(:ok)
    end

    context "with respond_to_id" do
      it "returns 200 when the user owns the parent dmail" do
        sign_in_as recipient
        get new_dmail_path, params: { respond_to_id: dmail.id }
        expect(response).to have_http_status(:ok)
      end

      it "returns 403 when the user does not own the parent dmail" do
        sign_in_as other
        get new_dmail_path, params: { respond_to_id: dmail.id }
        expect(response).to have_http_status(:forbidden)
      end

      it "returns 200 for a forward" do
        sign_in_as recipient
        get new_dmail_path, params: { respond_to_id: dmail.id, forward: true }
        expect(response).to have_http_status(:ok)
      end

      context "keyed access" do
        it "returns 200 for a staff member with the correct key" do
          dmail_from_staff = create(:dmail, from: moderator, to: recipient, owner_id: recipient.id)
          sign_in_as janitor
          get new_dmail_path, params: { respond_to_id: dmail_from_staff.id, key: dmail_from_staff.generate_key }
          expect(response).to have_http_status(:ok)
        end

        it "returns 403 for a staff member with an incorrect key" do
          dmail_from_staff = create(:dmail, from: moderator, to: recipient, owner_id: recipient.id)
          sign_in_as janitor
          get new_dmail_path, params: { respond_to_id: dmail_from_staff.id, key: "v1:YouGetNothing!GoodDaySir!" }
          expect(response).to have_http_status(:forbidden)
        end

        it "returns 403 for a non-staff member with the correct key" do
          dmail_from_staff = create(:dmail, from: moderator, to: recipient, owner_id: recipient.id)
          sign_in_as other
          get new_dmail_path, params: { respond_to_id: dmail_from_staff.id, key: dmail_from_staff.generate_key }
          expect(response).to have_http_status(:forbidden)
        end
      end

      context "staff system access" do
        it "returns 200 for a janitor when the recipient is the system user" do
          dmail_to_system = create(:dmail, from: sender, to: User.system, owner_id: User.system.id)
          sign_in_as janitor
          get new_dmail_path, params: { respond_to_id: dmail_to_system.id }
          expect(response).to have_http_status(:ok)
        end

        it "returns 403 for a different user when the recipient is the system user" do
          dmail_to_system = create(:dmail, from: sender, to: User.system, owner_id: User.system.id)
          sign_in_as other
          get new_dmail_path, params: { respond_to_id: dmail_to_system.id }
          expect(response).to have_http_status(:forbidden)
        end

        it "returns 200 for a forward for a janitor when the recipient is the system user" do
          dmail_to_system = create(:dmail, from: sender, to: User.system, owner_id: User.system.id)
          sign_in_as janitor
          get new_dmail_path, params: { respond_to_id: dmail_to_system.id, forward: true }
          expect(response).to have_http_status(:ok)
        end

        it "returns 403 for a forward for a different user when the recipient is the system user" do
          dmail_to_system = create(:dmail, from: sender, to: User.system, owner_id: User.system.id)
          sign_in_as other
          get new_dmail_path, params: { respond_to_id: dmail_to_system.id, forward: true }
          expect(response).to have_http_status(:forbidden)
        end
      end
    end
  end

  # ---------------------------------------------------------------------------
  # POST /dmails — create
  # ---------------------------------------------------------------------------

  describe "POST /dmails" do
    let(:valid_params) { { dmail: { title: "Hello", body: "Test body.", to_name: recipient.name } } }

    it "redirects anonymous to the login page" do
      post dmails_path, params: valid_params
      expect(response).to redirect_to(new_session_path)
    end

    context "as a member" do
      before { sign_in_as sender }

      it "creates two dmail records on success (split for sender and recipient)" do
        expect { post dmails_path, params: valid_params }.to change(Dmail, :count).by(2)
      end

      it "redirects after a successful create" do
        post dmails_path, params: valid_params
        expect(response).to be_redirect
      end

      it "does not create a dmail when title is blank" do
        expect do
          post dmails_path, params: { dmail: { title: "", body: "Body.", to_name: recipient.name } }
        end.not_to change(Dmail, :count)
      end

      it "does not create a dmail when body is blank" do
        expect do
          post dmails_path, params: { dmail: { title: "Title", body: "", to_name: recipient.name } }
        end.not_to change(Dmail, :count)
      end

      # FIXME: disable_user_dmails is not a regular DB column (likely a rails-settings-cached
      # field), so update_columns cannot set it. A different mechanism is needed to test this path.
      # it "does not create a dmail when the recipient has disabled dmails" do
      #   recipient.update_columns(disable_user_dmails: true)
      #   expect { post dmails_path, params: valid_params }.not_to change(Dmail, :count)
      # end
    end
  end

  # ---------------------------------------------------------------------------
  # GET /dmails/:id — show
  # ---------------------------------------------------------------------------

  describe "GET /dmails/:id" do
    it "redirects anonymous to the login page" do
      get dmail_path(dmail)
      expect(response).to redirect_to(new_session_path(url: dmail_path(dmail)))
    end

    it "returns 200 for the owner (HTML)" do
      sign_in_as recipient
      get dmail_path(dmail)
      expect(response).to have_http_status(:ok)
    end

    it "returns 200 for the owner (JSON)" do
      sign_in_as recipient
      get dmail_path(dmail, format: :json)
      expect(response).to have_http_status(:ok)
    end

    it "returns 403 for a non-owner member" do
      sign_in_as other
      get dmail_path(dmail)
      expect(response).to have_http_status(:forbidden)
    end

    it "marks an unread dmail as read on HTML show" do
      dmail.update_columns(is_read: false)
      sign_in_as recipient
      get dmail_path(dmail)
      expect(dmail.reload.is_read).to be true
    end

    it "does not toggle is_read when the dmail is already read" do
      dmail.update_columns(is_read: true)
      sign_in_as recipient
      expect { get dmail_path(dmail) }.not_to(change { dmail.reload.is_read })
    end

    context "keyed access" do
      it "returns 200 for a staff member with the correct key" do
        dmail_from_staff = create(:dmail, from: moderator, to: recipient, owner_id: recipient.id)
        sign_in_as janitor
        get dmail_path(dmail_from_staff), params: { key: dmail_from_staff.generate_key }
        expect(response).to have_http_status(:ok)
      end

      it "returns 200 for a staff member with the correct key even if the other user is no longer staff" do
        former_moderator = create(:moderator_user)
        dmail_from_former_moderator = create(:dmail, from: former_moderator, to: recipient, owner_id: recipient.id)
        key = dmail_from_former_moderator.generate_key
        former_moderator.update_columns(level: UserLevel::MEMBER)

        sign_in_as janitor
        get dmail_path(dmail_from_former_moderator), params: { key: key }
        expect(response).to have_http_status(:ok)
      end

      it "returns 403 for a staff member with an incorrect key" do
        dmail_from_staff = create(:dmail, from: moderator, to: recipient, owner_id: recipient.id)
        sign_in_as janitor
        get dmail_path(dmail_from_staff), params: { key: "v1:YouGetNothing!GoodDaySir!" }
        expect(response).to have_http_status(:forbidden)
      end

      it "returns 403 for a non-staff member with the correct key" do
        dmail_from_staff = create(:dmail, from: moderator, to: recipient, owner_id: recipient.id)
        sign_in_as other
        get dmail_path(dmail_from_staff), params: { key: dmail_from_staff.generate_key }
        expect(response).to have_http_status(:forbidden)
      end

      it "does not mark the dmail as read when viewed by a non-owner with the correct key" do
        dmail_from_staff = create(:dmail, from: moderator, to: recipient, owner_id: recipient.id)
        dmail_from_staff.update_columns(is_read: false)
        sign_in_as janitor
        get dmail_path(dmail_from_staff), params: { key: dmail_from_staff.generate_key }
        expect(response).to have_http_status(:ok)
        expect(dmail_from_staff.reload.is_read).to be false
      end
    end

    context "staff system access" do
      it "returns 200 for a janitor viewing a system-received dmail" do
        dmail_to_system = create(:dmail, from: recipient, to: User.system)
        sign_in_as janitor
        get dmail_path(dmail_to_system)
        expect(response).to have_http_status(:ok)
      end

      it "returns 200 for a janitor viewing a system-sent dmail" do
        system_dmail = create(:dmail, from: User.system, to: recipient)
        sign_in_as janitor
        get dmail_path(system_dmail)
        expect(response).to have_http_status(:ok)
      end

      it "returns 403 for a different user viewing a system-received dmail" do
        dmail_to_system = create(:dmail, from: recipient, to: User.system)
        sign_in_as other
        get dmail_path(dmail_to_system)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "moderator ticket access" do
      it "returns 200 for a moderator viewing a dmail with an associated ticket" do
        ticket = create(:ticket, :dmail_type)
        dmail = Dmail.find(ticket.disp_id)

        sign_in_as moderator
        get dmail_path(dmail)
        expect(response).to have_http_status(:ok)
      end

      it "does not mark the dmail as read when viewed by a moderator via a ticket" do
        ticket = create(:ticket, :dmail_type)
        dmail = Dmail.find(ticket.disp_id)
        dmail.update_columns(is_read: false)

        sign_in_as moderator
        get dmail_path(dmail)
        expect(response).to have_http_status(:ok)
        expect(dmail.reload.is_read).to be false
      end

      it "returns 403 for a moderator viewing a dmail without an associated ticket" do
        dmail_without_ticket = create(:dmail, from: sender, to: recipient)
        sign_in_as moderator
        get dmail_path(dmail_without_ticket)
        expect(response).to have_http_status(:forbidden)
      end

      it "returns 403 for a different user viewing a dmail with an associated ticket" do
        dmail_with_ticket = create(:dmail, from: sender, to: recipient)
        create(:ticket, :dmail_type, disp_id: dmail_with_ticket.id)
        sign_in_as other
        get dmail_path(dmail_with_ticket)
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "admin access" do
      it "returns 200 for an admin viewing a dmail where the sender is an admin" do
        admin_dmail = create(:dmail, from: admin, to: recipient)
        sign_in_as admin
        get dmail_path(admin_dmail)
        expect(response).to have_http_status(:ok)
      end

      it "returns 200 for an admin viewing a dmail where the recipient is an admin" do
        admin_dmail = create(:dmail, from: sender, to: admin)
        sign_in_as admin
        get dmail_path(admin_dmail)
        expect(response).to have_http_status(:ok)
      end

      it "returns 403 for an admin viewing a dmail where neither party is an admin" do
        non_admin_dmail = create(:dmail, from: sender, to: recipient)
        sign_in_as admin
        get dmail_path(non_admin_dmail)
        expect(response).to have_http_status(:forbidden)
      end

      it "returns 403 for a different user viewing a dmail where the recipient is an admin" do
        admin_dmail = create(:dmail, from: sender, to: admin)
        sign_in_as other
        get dmail_path(admin_dmail)
        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # DELETE /dmails/:id — destroy
  # ---------------------------------------------------------------------------

  describe "DELETE /dmails/:id" do
    it "redirects anonymous to the login page" do
      delete dmail_path(dmail)
      expect(response).to redirect_to(new_session_path)
    end

    it "soft-deletes the dmail and redirects with a notice for the owner" do
      sign_in_as recipient
      expect { delete dmail_path(dmail) }.to change { dmail.reload.is_deleted }.from(false).to(true)
      expect(response).to redirect_to(dmails_path)
      expect(flash[:notice]).to eq("Message deleted")
    end

    it "returns 403 for a non-owner member" do
      sign_in_as other
      delete dmail_path(dmail)
      expect(response).to have_http_status(:forbidden)
    end

    it "returns 204 for the owner (JSON)" do
      sign_in_as recipient
      delete dmail_path(dmail, format: :json)
      expect(response).to have_http_status(:no_content)
    end

    it "returns 403 for a moderator with ticket access" do
      ticket = create(:ticket, :dmail_type)
      dmail = Dmail.find(ticket.disp_id)
      sign_in_as moderator
      delete dmail_path(dmail, format: :json)
      expect(response).to have_http_status(:forbidden)
      expect(dmail.reload.is_deleted).to be false
    end
  end

  # ---------------------------------------------------------------------------
  # PUT /dmails/:id/mark_as_read — mark_as_read
  # ---------------------------------------------------------------------------

  describe "PUT /dmails/:id/mark_as_read" do
    before { dmail.update_columns(is_read: false) }

    it "redirects anonymous to the login page" do
      put mark_as_read_dmail_path(dmail)
      expect(response).to redirect_to(new_session_path)
    end

    it "marks the dmail as read for the owner (HTML)" do
      sign_in_as recipient
      put mark_as_read_dmail_path(dmail)
      expect(dmail.reload.is_read).to be true
    end

    it "marks the dmail as read for the owner (JSON)" do
      sign_in_as recipient
      put mark_as_read_dmail_path(dmail, format: :json)
      expect(dmail.reload.is_read).to be true
    end

    it "returns 403 for a non-owner member" do
      sign_in_as other
      put mark_as_read_dmail_path(dmail, format: :json)
      expect(response).to have_http_status(:forbidden)
    end

    it "returns 403 for a moderator with ticket access" do
      ticket = create(:ticket, :dmail_type)
      dmail = Dmail.find(ticket.disp_id)
      dmail.update_columns(is_read: false)
      sign_in_as moderator
      put mark_as_read_dmail_path(dmail, format: :json)
      expect(response).to have_http_status(:forbidden)
      expect(dmail.reload.is_read).to be false
    end
  end

  # ---------------------------------------------------------------------------
  # PUT /dmails/:id/mark_as_unread — mark_as_unread
  # ---------------------------------------------------------------------------

  describe "PUT /dmails/:id/mark_as_unread" do
    before { dmail.update_columns(is_read: true) }

    it "redirects anonymous to the login page" do
      put mark_as_unread_dmail_path(dmail)
      expect(response).to redirect_to(new_session_path)
    end

    it "marks the dmail as unread and redirects with a notice for the owner (HTML)" do
      sign_in_as recipient
      put mark_as_unread_dmail_path(dmail)
      expect(dmail.reload.is_read).to be false
      expect(response).to redirect_to(dmails_path)
      expect(flash[:notice]).to eq("Message marked as unread")
    end

    it "marks the dmail as unread for the owner (JSON)" do
      sign_in_as recipient
      put mark_as_unread_dmail_path(dmail, format: :json)
      expect(dmail.reload.is_read).to be false
    end

    it "returns 403 for a non-owner member" do
      sign_in_as other
      put mark_as_unread_dmail_path(dmail, format: :json)
      expect(response).to have_http_status(:forbidden)
    end

    it "returns 403 for a moderator with ticket access" do
      ticket = create(:ticket, :dmail_type)
      dmail = Dmail.find(ticket.disp_id)
      dmail.update_columns(is_read: false)
      sign_in_as moderator
      put mark_as_unread_dmail_path(dmail, format: :json)
      expect(response).to have_http_status(:forbidden)
      expect(dmail.reload.is_read).to be false
    end
  end

  # ---------------------------------------------------------------------------
  # PUT /dmails/mark_all_as_read — mark_all_as_read (collection)
  # ---------------------------------------------------------------------------

  describe "PUT /dmails/mark_all_as_read" do
    it "redirects anonymous to the login page" do
      put mark_all_as_read_dmails_path
      expect(response).to redirect_to(new_session_path)
    end

    context "as a member with unread dmails" do
      before do
        dmail.update_columns(is_read: false)
        recipient.update_columns(unread_dmail_count: 1)
        sign_in_as recipient
      end

      it "marks all owned dmails as read" do
        put mark_all_as_read_dmails_path
        expect(dmail.reload.is_read).to be true
      end

      it "resets unread_dmail_count to 0 on the user" do
        put mark_all_as_read_dmails_path
        expect(recipient.reload.unread_dmail_count).to eq(0)
      end

      it "redirects to dmails_path with a notice" do
        put mark_all_as_read_dmails_path
        expect(response).to redirect_to(dmails_path)
        expect(flash[:notice]).to eq("All messages marked as read")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # PUT /dmails/bulk_delete — bulk_delete (collection)
  # ---------------------------------------------------------------------------

  describe "PUT /dmails/bulk_delete" do
    let(:dmail2) { create(:dmail, from: other, to: recipient) }
    let(:foreign) { create(:dmail, from: recipient, to: other) } # other's copy

    it "redirects anonymous to the login page" do
      put bulk_delete_dmails_path, params: { ids: [dmail.id] }
      expect(response).to redirect_to(new_session_path)
      expect(dmail.reload.is_deleted).to be false
    end

    context "as the owner" do
      before { sign_in_as recipient }

      it "soft-deletes and marks as read every selected dmail" do
        put bulk_delete_dmails_path, params: { ids: [dmail.id, dmail2.id] }
        [dmail, dmail2].each do |d|
          d.reload
          expect(d.is_deleted).to be true
          expect(d.is_read).to be true
        end
      end

      it "leaves unselected dmails alone" do
        dmail2
        put bulk_delete_dmails_path, params: { ids: [dmail.id] }
        expect(dmail2.reload.is_deleted).to be false
      end

      it "leaves the sender's copy alone" do
        sender_copy = create(:dmail, from: sender, to: recipient, owner: sender, is_read: true)
        put bulk_delete_dmails_path, params: { ids: [dmail.id] }
        expect(sender_copy.reload.is_deleted).to be false
      end

      it "ignores dmails owned by someone else" do
        put bulk_delete_dmails_path, params: { ids: [dmail.id, foreign.id] }
        expect(dmail.reload.is_deleted).to be true
        expect(foreign.reload.is_deleted).to be false
      end

      it "deletes filtered dmails too" do
        DmailFilter.create!(user: recipient, words: "spam")
        filtered = create(:dmail, from: other, to: recipient, title: "spam offer")
        put bulk_delete_dmails_path, params: { ids: [filtered.id] }
        expect(filtered.reload.is_deleted).to be true
      end

      it "recalculates the unread count" do
        dmail.update_columns(is_read: false)
        dmail2.update_columns(is_read: false)
        recipient.update_columns(unread_dmail_count: 2)
        put bulk_delete_dmails_path, params: { ids: [dmail.id] }
        expect(recipient.reload.unread_dmail_count).to eq(1)
      end

      it "redirects back with a count notice" do
        put bulk_delete_dmails_path, params: { ids: [dmail.id, dmail2.id] }, headers: { "Referer" => dmails_path(page: 2) }
        expect(response).to redirect_to(dmails_path(page: 2))
        expect(flash[:notice]).to eq("2 messages deleted")
      end

      it "falls back to dmails_path without a referrer" do
        put bulk_delete_dmails_path, params: { ids: [dmail.id] }
        expect(response).to redirect_to(dmails_path)
        expect(flash[:notice]).to eq("1 message deleted")
      end

      it "handles an empty selection" do
        put bulk_delete_dmails_path
        expect(response).to redirect_to(dmails_path)
        expect(flash[:notice]).to eq("0 messages deleted")
      end

      it "ignores malformed ids" do
        dmail
        put bulk_delete_dmails_path, params: { ids: { "a" => "b" } }
        expect(response).to redirect_to(dmails_path)
        expect(dmail.reload.is_deleted).to be false
      end

      it "accepts a comma-separated list and returns the count (JSON)" do
        put bulk_delete_dmails_path(format: :json), params: { ids: "#{dmail.id},#{dmail2.id},#{foreign.id}" }
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to eq("deleted" => 2)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Deleted dmails — staff-only access, undelete
  # ---------------------------------------------------------------------------

  describe "deleted dmails" do
    let(:deleted)       { create(:dmail, from: sender, to: recipient, is_deleted: true, is_read: true) }
    let(:staff_deleted) { create(:dmail, from: sender, to: janitor, is_deleted: true, is_read: true) }
    let(:staff_active)  { create(:dmail, from: sender, to: janitor) }

    describe "GET /dmails" do
      it "lists only the staff member's own deleted dmails when requested" do
        ids = [staff_deleted.id, staff_active.id, deleted.id]
        sign_in_as janitor
        get dmails_path(format: :json), params: { search: { is_deleted: true } }
        expect(response.parsed_body.pluck("id")).to eq([ids[0]])
      end

      it "excludes deleted dmails for staff by default" do
        ids = [staff_deleted.id, staff_active.id]
        sign_in_as janitor
        get dmails_path(format: :json)
        expect(response.parsed_body.pluck("id")).to eq([ids[1]])
      end

      it "renders the deleted folder for staff" do
        staff_deleted
        sign_in_as janitor
        get dmails_path(search: { is_deleted: true }, folder: "deleted")
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Deleted Messages", undelete_dmail_path(staff_deleted))
      end

      it "never returns deleted dmails to a member" do
        deleted
        sign_in_as recipient
        get dmails_path(format: :json), params: { search: { is_deleted: true } }
        expect(response.parsed_body).to be_empty
      end
    end

    describe "GET /dmails/:id" do
      it "returns 404 for a member owner (HTML)" do
        sign_in_as recipient
        get dmail_path(deleted)
        expect(response).to have_http_status(:not_found)
      end

      it "returns 404 for a member owner (JSON)" do
        sign_in_as recipient
        get dmail_path(deleted, format: :json)
        expect(response).to have_http_status(:not_found)
      end

      it "returns 200 for a staff owner" do
        sign_in_as janitor
        get dmail_path(staff_deleted)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("This message has been deleted.", undelete_dmail_path(staff_deleted))
      end

      it "returns 200 for a moderator via a ticket" do
        ticket = create(:ticket, :dmail_type)
        reported = Dmail.find(ticket.disp_id)
        reported.update_columns(is_deleted: true)
        sign_in_as moderator
        get dmail_path(reported)
        expect(response).to have_http_status(:ok)
      end
    end

    describe "GET /dmails/new with respond_to_id" do
      it "returns 404 for a member owner" do
        sign_in_as recipient
        get new_dmail_path, params: { respond_to_id: deleted.id }
        expect(response).to have_http_status(:not_found)
      end

      it "returns 200 for a staff owner" do
        sign_in_as janitor
        get new_dmail_path, params: { respond_to_id: staff_deleted.id }
        expect(response).to have_http_status(:ok)
      end
    end

    describe "owner actions on a deleted dmail" do
      it "returns 404 for DELETE by a member owner" do
        sign_in_as recipient
        delete dmail_path(deleted, format: :json)
        expect(response).to have_http_status(:not_found)
      end

      it "returns 404 for mark_as_read by a member owner" do
        sign_in_as recipient
        put mark_as_read_dmail_path(deleted, format: :json)
        expect(response).to have_http_status(:not_found)
      end

      it "rejects mark_as_unread by a staff owner" do
        janitor.update_columns(unread_dmail_count: 0)
        sign_in_as janitor
        put mark_as_unread_dmail_path(staff_deleted, format: :json)
        expect(response).to have_http_status(:forbidden)
        expect(staff_deleted.reload.is_read).to be true
        expect(janitor.reload.unread_dmail_count).to eq(0)
      end
    end

    describe "PUT /dmails/:id/undelete" do
      it "redirects anonymous to the login page" do
        put undelete_dmail_path(staff_deleted)
        expect(response).to redirect_to(new_session_path)
        expect(staff_deleted.reload.is_deleted).to be true
      end

      it "restores the dmail for a staff owner (HTML)" do
        sign_in_as janitor
        put undelete_dmail_path(staff_deleted)
        expect(response).to redirect_to(dmail_path(staff_deleted))
        expect(flash[:notice]).to eq("Message restored")
        staff_deleted.reload
        expect(staff_deleted.is_deleted).to be false
        expect(staff_deleted.is_read).to be true
      end

      it "restores the dmail for a staff owner (JSON)" do
        sign_in_as janitor
        put undelete_dmail_path(staff_deleted, format: :json)
        expect(response).to have_http_status(:no_content)
        expect(staff_deleted.reload.is_deleted).to be false
      end

      it "recounts unread dmails when restoring an unread dmail" do
        staff_deleted.update_columns(is_read: false)
        janitor.update_columns(unread_dmail_count: 0)
        sign_in_as janitor
        put undelete_dmail_path(staff_deleted, format: :json)
        expect(janitor.reload.unread_dmail_count).to eq(1)
      end

      it "returns 404 for a member owner" do
        sign_in_as recipient
        put undelete_dmail_path(deleted, format: :json)
        expect(response).to have_http_status(:not_found)
        expect(deleted.reload.is_deleted).to be true
      end

      it "returns 403 for a staff member who does not own the dmail" do
        sign_in_as moderator
        put undelete_dmail_path(staff_deleted, format: :json)
        expect(response).to have_http_status(:forbidden)
        expect(staff_deleted.reload.is_deleted).to be true
      end
    end
  end
end
