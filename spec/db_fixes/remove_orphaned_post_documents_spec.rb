# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/fixes/149_remove_orphaned_post_documents")

RSpec.describe Fixes::RemoveOrphanedPostDocuments do
  include_context "as admin"

  def run!
    Post.document_store.refresh_index!
    expect { described_class.run }.to output.to_stdout
    Post.document_store.refresh_index!
  end

  def indexed?(id)
    Post.document_store.client.exists(index: Post.document_store.index_name, id: id)
  end

  it "removes documents for posts missing from the database" do
    kept = create(:post)
    orphan = create(:post)
    # Skips callbacks, so the document stays behind.
    Post.where(id: orphan.id).delete_all
    expect(indexed?(orphan.id)).to be(true)
    expect(indexed?(kept.id)).to be(true)

    run!

    expect(indexed?(orphan.id)).to be(false)
    expect(indexed?(kept.id)).to be(true)
  end

  it "pages through more than one batch" do
    stub_const("#{described_class}::BATCH_SIZE", 1)
    orphans = create_list(:post, 3)
    Post.where(id: orphans.map(&:id)).delete_all

    run!

    orphans.each { |post| expect(indexed?(post.id)).to be(false) }
  end
end
