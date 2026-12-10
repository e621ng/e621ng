# frozen_string_literal: true

require "rails_helper"

RSpec.describe TagBatchJob do
  include_context "as admin"

  def perform(antecedent = "old_tag", consequent = "new_tag")
    described_class.new.perform(antecedent, consequent, CurrentUser.id, CurrentUser.ip_addr)
  end

  describe "#perform" do
    context "when the antecedent contains multiple tags" do
      it "raises JobError" do
        expect { perform("old_tag extra_tag", "new_tag") }.to raise_error(ApplicationJob::JobError)
      end
    end

    context "when the consequent contains multiple tags" do
      it "raises JobError" do
        expect { perform("old_tag", "new_tag extra_tag") }.to raise_error(ApplicationJob::JobError)
      end
    end

    context "with a valid single-tag antecedent and consequent" do
      let!(:post)                { create(:post, tag_string: "old_tag other_tag") }
      let!(:user_with_blacklist) { create(:user, blacklisted_tags: "old_tag") }

      before { perform }

      it "adds the consequent tag to matching posts" do
        expect(post.reload.tag_string).to include("new_tag")
      end

      it "removes the antecedent tag from matching posts" do
        expect(post.reload.tag_string).not_to include("old_tag")
      end

      it "updates blacklists containing the antecedent" do
        expect(user_with_blacklist.reload.blacklisted_tags).to include("new_tag")
      end

      it "does not leave the antecedent in updated blacklists" do
        expect(user_with_blacklist.reload.blacklisted_tags).not_to include("old_tag")
      end

      it "logs a mass_update ModAction" do
        expect(ModAction.last.action).to eq("mass_update")
      end

      it "includes the antecedent and consequent in the ModAction values" do
        expect(ModAction.last[:values]).to include("antecedent" => "old_tag", "consequent" => "new_tag")
      end
    end
  end

  describe "#migrate_posts" do
    let(:job) { described_class.new }

    context "when posts exist with the antecedent tag" do
      let!(:matching_post) { create(:post, tag_string: "old_tag other_tag") }
      let!(:other_post)    { create(:post, tag_string: "unrelated_tag") }

      before { job.migrate_posts("old_tag", "new_tag") }

      it "adds the consequent tag to matching posts" do
        expect(matching_post.reload.tag_string).to include("new_tag")
      end

      it "removes the antecedent tag from matching posts" do
        expect(matching_post.reload.tag_string).not_to include("old_tag")
      end

      it "does not modify posts that do not carry the antecedent tag" do
        expect(other_post.reload.tag_string).to include("unrelated_tag")
        expect(other_post.reload.tag_string).not_to include("new_tag")
      end
    end

    context "when no posts carry the antecedent tag" do
      let!(:other_post) { create(:post, tag_string: "unrelated_tag") }

      it "does not modify any posts" do
        original = other_post.reload.tag_string
        job.migrate_posts("nonexistent_tag", "new_tag")
        expect(other_post.reload.tag_string).to eq(original)
      end
    end
  end

  describe "#migrate_blacklists" do
    let(:job) { described_class.new }

    context "when users have the antecedent in their blacklist" do
      let!(:user_with)    { create(:user, blacklisted_tags: "old_tag\nother_tag") }
      let!(:user_without) { create(:user, blacklisted_tags: "unrelated_tag") }

      before { job.migrate_blacklists("old_tag", "new_tag") }

      it "replaces the antecedent with the consequent in the matching user's blacklist" do
        expect(user_with.reload.blacklisted_tags).to include("new_tag")
        expect(user_with.reload.blacklisted_tags).not_to include("old_tag")
      end

      it "does not insert the consequent into blacklists that did not contain the antecedent" do
        expect(user_without.reload.blacklisted_tags).not_to include("new_tag")
      end

      it "preserves unrelated tags in the updated blacklist" do
        expect(user_with.reload.blacklisted_tags).to include("other_tag")
        expect(user_without.reload.blacklisted_tags).to include("unrelated_tag")
      end
    end

    context "when users have structured blacklist_rules" do
      let!(:user_with_rules) do
        create(
          :user,
          blacklist_rules: [
            { "name" => "Keep", "lines" => ["old_tag -solo", "other_tag"], "type" => "protected" },
          ],
        )
      end

      before { job.migrate_blacklists("old_tag", "new_tag") }

      it "rewrites the tag inside rules while keeping names and protection" do
        user_with_rules.reload
        expect(user_with_rules.blacklist_rules).to eq([
          { "name" => "Keep", "lines" => ["new_tag -solo", "other_tag"], "type" => "protected" },
        ])
        expect(user_with_rules.blacklisted_tags).to eq("new_tag -solo\nother_tag")
      end
    end
  end

  describe "index reconciliation" do
    let!(:post) { create(:post, tag_string: "old_tag other_tag") }

    it "enqueues the finalize job with the consequent and no stragglers" do
      expect { perform }.to enqueue_sidekiq_job(TagBatchFinalizeJob).with("new_tag", [])
    end

    it "does not enqueue the finalize job when the arguments are rejected" do
      expect { perform("old_tag extra_tag", "new_tag") }.to raise_error(ApplicationJob::JobError)
      expect(TagBatchFinalizeJob).not_to have_enqueued_sidekiq_job
    end

    it "still enqueues the finalize job when a post cannot be saved" do
      post.update_columns(rating: "x")
      expect { perform }.to raise_error(ApplicationJob::JobError)
      expect(TagBatchFinalizeJob).to have_enqueued_sidekiq_job
    end

    it "resolves the consequent through an active alias" do
      create(:tag_alias, antecedent_name: "new_tag", consequent_name: "final_tag", status: "active")
      expect { perform }.to enqueue_sidekiq_job(TagBatchFinalizeJob).with("final_tag", [])
      expect(post.reload.tag_array).to include("final_tag")
    end

    it "records posts the consequent did not survive on as stragglers" do
      post.update_columns(locked_tags: "-new_tag")
      expect { perform }.to enqueue_sidekiq_job(TagBatchFinalizeJob).with("new_tag", [post.id])
    end

    context "while migrating" do
      # Created before the client is stubbed so the double only sees writes from the loop.
      let(:client) { instance_double(OpenSearch::Client, index: { "result" => "updated" }) }

      before { allow(Post.document_store).to receive(:client).and_return(client) }

      it "does not write posts to the index one at a time" do
        described_class.new.migrate_posts("old_tag", "new_tag")
        expect(client).not_to have_received(:index)
      end
    end

    it "clears the suppression flag once migration succeeds" do
      described_class.new.migrate_posts("old_tag", "new_tag")
      expect(Thread.current[:skip_post_index_update]).to be false
    end

    it "clears the suppression flag when migration raises" do
      allow(Post).to receive(:sql_raw_tag_match).and_raise(RuntimeError, "boom")
      expect { described_class.new.migrate_posts("old_tag", "new_tag") }.to raise_error(RuntimeError, "boom")
      expect(Thread.current[:skip_post_index_update]).to be false
    end
  end

  describe "failure handling" do
    let!(:broken) { create(:post, tag_string: "old_tag").tap { |p| p.update_columns(rating: "x") } }

    it "migrates the posts after a failed one" do
      migrated = create(:post, tag_string: "old_tag")
      expect { perform }.to raise_error(ApplicationJob::JobError)
      expect(migrated.reload.tag_array).to include("new_tag")
    end

    it "leaves the failed post on the old tag so a retry can reattempt it" do
      expect { perform }.to raise_error(ApplicationJob::JobError)
      expect(broken.reload.tag_array).to include("old_tag")
    end

    it "raises a summary naming the skipped posts" do
      expect { perform }.to raise_error(ApplicationJob::JobError, /##{broken.id}/)
    end

    it "still migrates blacklists" do
      user = create(:user, blacklisted_tags: "old_tag")
      expect { perform }.to raise_error(ApplicationJob::JobError)
      expect(user.reload.blacklisted_tags).to include("new_tag")
    end

    it "does not log a ModAction while posts are failing" do
      expect { perform }.to raise_error(ApplicationJob::JobError)
      expect(ModAction.where(action: "mass_update")).not_to exist
    end

    it "fails fast once the failure limit is reached" do
      untouched = create(:post, tag_string: "old_tag")
      stub_const("TagBatchJob::FAILURE_LIMIT", 1)

      expect { perform }.to raise_error(ApplicationJob::JobError, /##{broken.id}/)
      expect(untouched.reload.tag_array).to include("old_tag")
    end
  end
end
