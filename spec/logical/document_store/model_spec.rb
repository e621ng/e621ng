# frozen_string_literal: true

require "rails_helper"

RSpec.describe DocumentStore::Model do
  include_context "as admin"

  let(:rejected) { OpenSearch::Transport::Transport::Errors::TooManyRequests.new("cluster_block_exception") }
  let(:not_found) { OpenSearch::Transport::Transport::Errors::NotFound.new("not_found") }
  let(:client) { instance_double(OpenSearch::Client) }

  before { allow(Post.document_store).to receive(:client).and_return(client) }

  describe "after create" do
    context "when the index write is rejected with 429" do
      before { allow(client).to receive(:index).and_raise(rejected) }

      it "still creates the record" do
        expect { create(:post) }.to change(Post, :count).by(1)
      end

      it "retries the write later via IndexUpdateJob" do
        freeze_time do
          post = create(:post)
          expect(IndexUpdateJob).to have_enqueued_sidekiq_job("Post", post.id).in(DocumentStore::DEFERRED_WRITE_DELAY)
        end
      end
    end

    context "when the index write fails for another reason" do
      before { allow(client).to receive(:index).and_raise(OpenSearch::Transport::Transport::Errors::InternalServerError) }

      it "raises" do
        expect { create(:post) }.to raise_error(OpenSearch::Transport::Transport::Errors::InternalServerError)
      end
    end
  end

  describe "after destroy" do
    let!(:post) do
      allow(client).to receive(:index).and_return({ "result" => "created" })
      create(:post)
    end

    context "when the index delete is rejected with 429" do
      before { allow(client).to receive(:delete).and_raise(rejected) }

      it "still destroys the record" do
        expect { post.destroy! }.to change(Post, :count).by(-1)
      end

      it "retries the delete later via IndexDeleteJob" do
        freeze_time do
          post.destroy!
          expect(IndexDeleteJob).to have_enqueued_sidekiq_job("Post", post.id).in(DocumentStore::DEFERRED_WRITE_DELAY)
        end
      end
    end

    context "when the document is missing, e.g. its deferred create never succeeded" do
      before do
        allow(client).to receive(:delete).with(hash_including(ignore: 404)).and_return({ "result" => "not_found" })
        allow(client).to receive(:delete).with(hash_excluding(ignore: 404)).and_raise(not_found)
      end

      it "destroys the record without raising" do
        expect { post.destroy! }.not_to raise_error
      end
    end

    context "when the index delete fails for another reason" do
      before { allow(client).to receive(:delete).and_raise(OpenSearch::Transport::Transport::Errors::InternalServerError) }

      it "raises" do
        expect { post.destroy! }.to raise_error(OpenSearch::Transport::Transport::Errors::InternalServerError)
      end
    end
  end
end
