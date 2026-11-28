# frozen_string_literal: true

require "rails_helper"

RSpec.describe PostTranslationsController do
  let(:admin) { create(:admin_user) }
  let(:source_post) { CurrentUser.scoped(admin) { create(:post) } }
  let(:image) { Rack::Test::UploadedFile.new(Rails.root.join("spec/fixtures/files/sample.png"), "image/png") }

  after do
    PostTranslation.includes(:staff_file).find_each do |translation|
      Danbooru.config.storage_manager.delete_staff_file(translation.staff_file)
    end
  end

  it "publishes one image without creating a second Post or search result" do
    sign_in_as admin
    get post_path(source_post)
    expect(response.body).to include(new_post_translation_path(post_id: source_post.id))

    get new_post_translation_path(post_id: source_post.id)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.at_css("menu.nav-secondary a[href='#{posts_path}']")).to be_present

    post post_translations_path, params: {
      post_id: source_post.id, language: "RU", image: image,
      permission_reference: "Artist approval link", permission_confirmed: "1",
    }
    translation = PostTranslation.sole
    expect(response).to redirect_to(translated_post_path(post_id: source_post.id, language: "RU"))
    expect(translation).to be_published
    expect(Post.count).to eq(1)
    expect(translation.staff_file).to be_persisted
    expect(translation.staff_file.destroy).to be(false)

    post post_translations_path, params: {
      post_id: source_post.id, language: "RU", image: image,
      permission_reference: "Artist approval link", permission_confirmed: "1",
    }
    expect(response).to have_http_status(:unprocessable_content)
    expect(PostTranslation.count).to eq(1)
    expect(StaffFile.count).to eq(1)

    sign_in_as User.anonymous
    get translated_post_path(post_id: source_post.id, language: "RU")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Russian translation", "Original Post", "Rating")
    expect(response.parsed_body.at_css("#image-container img#image")).to be_present
    expect(response.parsed_body.at_css("menu.nav-secondary a[href='#{posts_path}']")).to be_present

    get post_path(source_post)
    expect(response.body).to include(translated_post_path(post_id: source_post.id, language: "RU"))
  end

  it "keeps publication under staff control and hides unpublished translations" do
    sign_in_as create(:user)
    get new_post_translation_path(post_id: source_post.id)
    expect(response).not_to have_http_status(:ok)
    post post_translations_path, params: { post_id: source_post.id, language: "RU", image: image }
    expect(PostTranslation.count).to eq(0)

    sign_in_as admin
    post post_translations_path, params: { post_id: source_post.id, language: "RU", image: image,
                                           permission_reference: "Artist approval link", }
    expect(response).to have_http_status(:unprocessable_content)
    expect(PostTranslation.count).to eq(0)

    post post_translations_path, params: { post_id: source_post.id, language: "RU", image: image,
                                           permission_reference: "Artist approval link", permission_confirmed: "1", }
    translation = PostTranslation.sole
    post unpublish_post_translation_path(translation)

    sign_in_as User.anonymous
    get translated_post_path(post_id: source_post.id, language: "RU")
    expect(response).to have_http_status(:not_found)
    get post_path(source_post)
    expect(response.body).not_to include(translated_post_path(post_id: source_post.id, language: "RU"))
  end
end
