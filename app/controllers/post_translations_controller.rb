# frozen_string_literal: true

class PostTranslationsController < ApplicationController
  before_action :staff_only, except: :show

  def show
    @translation = PostTranslation.includes(:post, :staff_file).find_by!(post_id: params.expect(:post_id), language: params.expect(:language).upcase)
    raise ActiveRecord::RecordNotFound unless @translation.published? || CurrentUser.is_staff?

    @post = @translation.post
    raise User::PrivilegeError, "Post unavailable" unless Security::Lockdown.post_visible?(@post, CurrentUser.user)
    raise User::PrivilegeError, "Post unavailable" unless @post.visible?
  end

  def new
    @post = source_post!
    @translation = PostTranslation.new(post: @post)
  end

  def create
    @post = source_post!
    @translation = PostTranslation.new(post: @post, creator: CurrentUser.user,
                                       language: params[:language],
                                       permission_reference: params[:permission_reference],
                                       published_at: Time.current)
    @translation.errors.add(:base, "Confirm the artist's permission") unless params[:permission_confirmed] == "1"
    return render :new, status: 422 if @translation.errors.any?

    staff_file = nil
    begin
      PostTranslation.transaction do
        staff_file = StaffFileUploader.create!(file: params[:image], creator: CurrentUser.user)
        if staff_file.persisted?
          @translation.staff_file = staff_file
          @translation.save!
        else
          @translation.errors.add(:image, staff_file.errors.full_messages.to_sentence)
          raise ActiveRecord::Rollback
        end
      end
    rescue ActiveRecord::RecordInvalid
      # Keep validation errors on @translation for the form.
    ensure
      # A database rollback does not remove bytes already sent to file storage.
      if staff_file&.storage_id.present? && staff_file.file_ext.present? && !@translation.persisted?
        Danbooru.config.storage_manager.delete_staff_file(staff_file)
      end
    end

    if @translation.persisted?
      redirect_to translated_post_path(post_id: @post.id, language: @translation.language), notice: "Translation published"
    else
      render :new, status: 422
    end
  end

  def publish
    @translation = PostTranslation.find(params.expect(:id))
    @translation.update!(published_at: Time.current)
    redirect_to translated_post_path(post_id: @translation.post_id, language: @translation.language)
  end

  def unpublish
    @translation = PostTranslation.find(params.expect(:id))
    @translation.update!(published_at: nil)
    redirect_to translated_post_path(post_id: @translation.post_id, language: @translation.language)
  end

  private

  def source_post!
    post = Post.find(params.expect(:post_id))
    raise ActiveRecord::RecordNotFound unless post.is_image? && !post.is_deleted? && !post.is_pending?
    raise User::PrivilegeError, "Post unavailable" unless Security::Lockdown.post_visible?(post, CurrentUser.user)

    post
  end
end
