# frozen_string_literal: true

require "rails_helper"

RSpec.describe ArtistBlueprint do
  let(:user) { create(:user) }
  let(:artist) { CurrentUser.scoped(user) { create(:artist, creator: user, notes: "notes", url_string: "http://example.com/a") } }

  def render(view: :default)
    JSON.parse(described_class.render_as_hash(artist, view: view).to_json)
  end

  it "keeps the legacy serializer's fields" do
    legacy = artist.as_json(include: [:urls])
    expect(render).to eq(JSON.parse(legacy.to_json))
  end

  it "adds domains in the with_domains view" do
    legacy = artist.as_json(methods: [:domains], include: [:urls])
    expect(render(view: :with_domains)).to eq(JSON.parse(legacy.to_json))
  end
end
