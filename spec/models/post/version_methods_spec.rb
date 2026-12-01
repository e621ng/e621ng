# frozen_string_literal: true

require "rails_helper"

RSpec.describe Post do
  include_context "as admin"

  describe "VersionMethods" do
    describe "#create_version (via after_save)" do
      it "creates a PostVersion record when a new post is saved" do
        expect { create(:post) }.to change(PostVersion, :count).by(1)
      end

      it "creates an additional PostVersion when watched attributes change" do
        post = create(:post)
        expect { post.update!(rating: "e") }.to change(PostVersion, :count).by(1)
      end

      it "does not create a PostVersion when only unwatched attributes change" do
        post = create(:post)
        # fav_count is not a watched attribute
        expect { post.update_columns(fav_count: 99) }.not_to change(PostVersion, :count)
      end

      it "skips versioning when do_not_version_changes is set" do
        post = create(:post)
        post.do_not_version_changes = true
        expect { post.update!(description: "changed") }.not_to change(PostVersion, :count)
      end
    end

    describe "original tags" do
      it "stores the submitted tags on the first version" do
        post = create(:post, tag_string: "tagme foo")
        expect(post.versions.last.original_tags).to match_array(%w[tagme foo])
      end

      it "stores only the tags that were added on a tag_string edit" do
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.update!(tag_string: "tagme foo bar")
        expect(post.versions.last.original_tags).to eq(%w[bar])
      end

      it "stores removals as negated tags on a tag_string edit" do
        post = Post.find(create(:post, tag_string: "tagme foo bar").id)
        post.update!(tag_string: "tagme foo baz")
        expect(post.versions.last.original_tags).to contain_exactly("baz", "-bar")
      end

      it "stores removals made through the edit form" do
        post = Post.find(create(:post, tag_string: "tagme foo bar").id)
        post.update!(old_tag_string: "tagme foo bar", tag_string: "tagme foo")
        expect(post.versions.last.original_tags).to eq(%w[-bar])
      end

      it "does not store a removal when an existing tag is resubmitted in a different case" do
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.update!(old_tag_string: "tagme foo", tag_string: "tagme Foo bar")
        expect(post.tag_array).to include("foo")
        expect(post.versions.last.original_tags).to eq(%w[bar])
      end

      it "does not attribute a concurrent edit to the user" do
        post = create(:post, tag_string: "tagme foo")
        Post.find(post.id).update!(tag_string: "tagme foo other")

        post = Post.find(post.id)
        post.update!(old_tag_string: "tagme foo", tag_string: "tagme foo bar")
        expect(post.tag_array).to include("other", "bar")
        expect(post.versions.last.original_tags).to eq(%w[bar])
      end

      it "stores only the added tags on an additive edit" do
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.update!(old_tag_string: "", tag_string: "baz")
        expect(post.tag_array).to include("foo", "baz")
        expect(post.versions.last.original_tags).to eq(%w[baz])
      end

      it "does not store a removal when a category prefix is added to an existing tag" do
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.update!(tag_string: "tagme artist:foo")
        expect(post.tags_before_parse).to eq([])
      end

      it "stores the raw tag_string_diff on a diff edit" do
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.tag_string_diff = "bar -foo"
        post.save!
        expect(post.versions.last.original_tags).to eq(%w[bar -foo])
      end

      it "strips post metatags and category prefixes" do
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.tag_string_diff = "fav:me artist:bar_artist baz"
        post.save!
        expect(post.versions.last.original_tags).to match_array(%w[bar_artist baz])
      end

      it "keeps whitelisted metatags" do
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.tag_string_diff = 'rating:e -parent:none locked:rating source:"a b" +source:c baz'
        post.save!
        expect(post.versions.last.original_tags).to contain_exactly("rating:e", "-parent:none", "locked:rating", 'source:"a b"', "+source:c", "baz")
      end

      it "strips non-whitelisted metatags" do
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.tag_string_diff = "set:1 -fav:me upvote:me downvote:me baz"
        post.save!
        expect(post.versions.last.original_tags).to eq(%w[baz])
      end

      it "strips category prefixes regardless of case" do
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.tag_string_diff = "Artist:bar_artist ART:baz_artist"
        post.save!
        expect(post.tag_array).to include("bar_artist", "baz_artist")
        expect(post.versions.last.original_tags).to match_array(%w[bar_artist baz_artist])
      end

      it "strips category prefixes from negated tags while keeping the sign" do
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.tag_string_diff = "-art:foo bar"
        post.save!
        expect(post.versions.last.original_tags).to match_array(%w[-foo bar])
      end

      it "does not strip tags that only start with a category name" do
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.tag_string_diff = "general_store"
        post.save!
        expect(post.versions.last.original_tags).to eq(%w[general_store])
      end

      it "keeps aliased tags as typed instead of resolving them" do
        create(:active_tag_alias, antecedent_name: "old_name", consequent_name: "new_name")
        post = create(:post, tag_string: "tagme old_name")
        version = post.versions.last
        expect(post.tag_array).to include("new_name")
        expect(version.original_tags).to include("old_name")
        expect(version.original_tags).not_to include("new_name")
      end

      it "keeps aliased tags as typed on a tag_string_diff edit" do
        create(:active_tag_alias, antecedent_name: "old_name", consequent_name: "new_name")
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.tag_string_diff = "old_name"
        post.save!
        expect(post.tag_array).to include("new_name")
        expect(post.versions.last.original_tags).to eq(%w[old_name])
      end

      it "does not include tags added by implications" do
        create(:active_tag_implication, antecedent_name: "child_tag", consequent_name: "parent_tag")
        post = create(:post, tag_string: "tagme child_tag")
        version = post.versions.last
        expect(post.tag_array).to include("child_tag", "parent_tag")
        expect(version.original_tags).to include("child_tag")
        expect(version.original_tags).not_to include("parent_tag")
      end

      it "does not include tags added by implications on an edit" do
        create(:active_tag_implication, antecedent_name: "child_tag", consequent_name: "parent_tag")
        post = Post.find(create(:post, tag_string: "tagme foo").id)
        post.update!(tag_string: "tagme foo child_tag")
        expect(post.tag_array).to include("parent_tag")
        expect(post.versions.last.original_tags).to eq(%w[child_tag])
      end

      it "is empty when the tags did not change" do
        post = Post.find(create(:post).id)
        post.update!(rating: "e")
        expect(post.versions.last.original_tags).to eq([])
      end

      it "prefers the submitted tag string over the tag string when set" do
        post = create(:post, tag_string: "tagme foo auto_tag", submitted_tag_string: "tagme foo")
        expect(post.versions.last.original_tags).to match_array(%w[tagme foo])
      end

      it "does not reuse the submitted tag string on a later edit" do
        post = create(:post, tag_string: "tagme foo auto_tag", submitted_tag_string: "tagme foo")
        post.update!(tag_string: "tagme foo auto_tag bar")
        expect(post.versions.last.original_tags).to eq(%w[bar])
      end

      it "does not carry over to a later non-tag edit on the same instance" do
        post = create(:post, tag_string: "tagme foo")
        post.update!(tag_string: "tagme foo new_tag")
        expect(post.versions.last.original_tags).to eq(%w[new_tag])

        post.update!(rating: "e")
        expect(post.versions.last.original_tags).to eq([])
      end

      it "does not carry over to a later tag_string_diff edit on the same instance" do
        post = create(:post, tag_string: "tagme foo")
        post.tag_string_diff = "first_tag"
        post.save!
        expect(post.versions.last.original_tags).to eq(%w[first_tag])

        post.tag_string_diff = "second_tag"
        post.save!
        expect(post.versions.last.original_tags).to eq(%w[second_tag])
      end
    end

    describe "#saved_change_to_watched_attributes?" do
      it "returns true after a rating change" do
        post = create(:post, rating: "s")
        post.update!(rating: "e")
        expect(post.saved_change_to_watched_attributes?).to be true
      end

      it "returns true after a source change" do
        post = create(:post, source: "https://old.example.com")
        post.update!(source: "https://new.example.com")
        expect(post.saved_change_to_watched_attributes?).to be true
      end

      it "returns true after a tag_string change" do
        post = create(:post)
        new_tag = create(:tag)
        post.update!(tag_string: post.tag_string + " #{new_tag.name}")
        expect(post.saved_change_to_watched_attributes?).to be true
      end

      it "returns true after a description change" do
        post = create(:post, description: "original")
        post.update!(description: "updated")
        expect(post.saved_change_to_watched_attributes?).to be true
      end

      it "returns true after a parent_id change" do
        parent = create(:post)
        post = create(:post)
        post.update!(parent_id: parent.id)
        expect(post.saved_change_to_watched_attributes?).to be true
      end
    end

    describe "#revert_to" do
      it "raises RevertError when the target version belongs to a different post" do
        post_a = create(:post)
        post_b = create(:post)
        version = post_a.versions.last

        expect { post_b.revert_to(version) }.to raise_error(Post::RevertError)
      end

      it "restores tag_string from the target version" do
        post = create(:post)
        original_tags = post.tag_string
        new_tag = create(:tag)
        post.update!(tag_string: post.tag_string + " #{new_tag.name}")
        old_version = post.versions.first

        post.revert_to(old_version)
        expect(post.tag_string).to eq(original_tags)
      end

      it "restores rating from the target version" do
        post = create(:post, rating: "s")
        post.update!(rating: "e")
        old_version = post.versions.first

        post.revert_to(old_version)
        expect(post.rating).to eq("s")
      end
    end

    describe "#revert_to!" do
      it "persists the revert" do
        post = create(:post, rating: "s")
        post.update!(rating: "e")
        old_version = post.versions.first

        post.revert_to!(old_version)
        expect(post.reload.rating).to eq("s")
      end
    end

    describe "#queue_tag_vandalism_check" do
      let(:post) { create(:post) }

      it "enqueues a check for the version created by the current user" do
        post.update!(tag_string: "tagme")
        expect { post.queue_tag_vandalism_check }
          .to enqueue_sidekiq_job(PostTagVandalismCheckJob).with(post.versions.last.id)
      end

      it "does not enqueue when the tags were not changed" do
        post.update!(rating: "e")
        expect { post.queue_tag_vandalism_check }.not_to enqueue_sidekiq_job(PostTagVandalismCheckJob)
      end

      it "does not enqueue when the latest version belongs to another user" do
        CurrentUser.scoped(create(:user)) { post.update!(tag_string: "tagme") }
        expect { post.queue_tag_vandalism_check }.not_to enqueue_sidekiq_job(PostTagVandalismCheckJob)
      end

      it "does not enqueue when the check is disabled" do
        allow(Danbooru.config.custom_configuration).to receive(:tag_vandalism_check_enabled?).and_return(false)
        post.update!(tag_string: "tagme")
        expect { post.queue_tag_vandalism_check }.not_to enqueue_sidekiq_job(PostTagVandalismCheckJob)
      end
    end
  end
end
