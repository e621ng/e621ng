# frozen_string_literal: true

require "rails_helper"

RSpec.describe TagTypeVersionsController do
  let(:user)  { create(:user) }
  let(:user2) { create(:user) }

  describe "#index" do
    let(:tag_a)     { create(:tag) }
    let(:tag_b)     { create(:tag) }
    let!(:version_a) { create(:tag_type_version, tag: tag_a, creator: user) }
    let!(:version_b) { create(:tag_type_version, tag: tag_b, creator: user2) }

    it "renders successfully as JSON" do
      get tag_type_versions_path(format: :json)
      expect(response).to have_http_status(:success)
      expect(response.parsed_body.pluck("id")).to include(version_a.id, version_b.id)
    end

    it "renders successfully as HTML" do
      sign_in_as user
      get tag_type_versions_path
      expect(response).to have_http_status(:success)
    end

    it "lists each change with its tag, types and plain column labels" do
      get tag_type_versions_path
      page = response.parsed_body
      item = page.at_css("li#r#{version_a.id}.tag-type-version-item")
      expect(item.at_css(".ttv-tag a")["href"]).to eq(edit_tag_path(tag_a))
      expect(item.at_css(".ttv-old").text.strip).to eq(Tag.category_for_value(version_a.old_type))
      expect(item.at_css(".ttv-new").text).to include(Tag.category_for_value(version_a.new_type))
      expect(page.css(".tag-type-version-list .index-sort-link")).to be_empty
      expect(item.at_css(".ttv-tag a")["class"]).to eq("tag-type-#{tag_a.category}")
    end

    it "shows whether each change locked the tag as a closed or an open lock" do
      version_b.update_columns(is_locked: true)
      get tag_type_versions_path
      page = response.parsed_body
      expect(page.at_css("li#r#{version_a.id} .ttv-lock")["aria-label"]).to eq("Not locked")
      expect(page.at_css("li#r#{version_a.id} .ttv-lock svg[name='lock_open']")).not_to be_nil
      expect(page.at_css("li#r#{version_b.id} .ttv-lock")["aria-label"]).to eq("Locked")
      expect(page.at_css("li#r#{version_b.id} .ttv-lock svg[name='lock']")).not_to be_nil
    end

    context "with tag param" do
      it "returns only versions for the given tag" do
        get tag_type_versions_path(format: :json, params: { search: { tag: tag_a.name } })
        expect(response.parsed_body.pluck("id")).to include(version_a.id)
        expect(response.parsed_body.pluck("id")).not_to include(version_b.id)
      end
    end

    context "with user_id param" do
      it "returns only versions created by the given user" do
        get tag_type_versions_path(format: :json, params: { search: { user_id: user2.id } })
        expect(response.parsed_body.pluck("id")).to include(version_b.id)
        expect(response.parsed_body.pluck("id")).not_to include(version_a.id)
      end
    end

    context "with user_name param" do
      it "returns only versions created by the named user" do
        get tag_type_versions_path(format: :json, params: { search: { user_name: user2.name } })
        expect(response.parsed_body.pluck("id")).to include(version_b.id)
        expect(response.parsed_body.pluck("id")).not_to include(version_a.id)
      end
    end
  end
end
