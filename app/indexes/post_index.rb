# frozen_string_literal: true

module PostIndex
  class ImportError < StandardError; end

  # Offset `change_seq` past any old internal OpenSearch version so the first
  # external write always wins without a reindex.
  INDEX_VERSION_OFFSET = 2_000_000_000

  def self.included(base)
    base.document_store.index = {
      settings: {
        index: {
          number_of_shards: 5,
          number_of_replicas: 1,
          max_result_window: 250_000,
        },
      },
      mappings: {
        dynamic: false,
        properties: {
          created_at: { type: "date" },
          updated_at: { type: "date" },
          commented_at: { type: "date" },
          comment_bumped_at: { type: "date" },
          noted_at: { type: "date" },
          flagged_at: { type: "date" },
          deleted_at: { type: "date" },
          id: { type: "integer" },
          up_score: { type: "integer" },
          down_score: { type: "integer" },
          score: { type: "integer" },
          hotness: { type: "double" },
          fav_count: { type: "integer" },
          tag_count: { type: "integer" },
          change_seq: { type: "long" },

          tag_count_general: { type: "integer" },
          tag_count_artist: { type: "integer" },
          tag_count_contributor: { type: "integer" },
          tag_count_character: { type: "integer" },
          tag_count_copyright: { type: "integer" },
          tag_count_meta: { type: "integer" },
          tag_count_species: { type: "integer" },
          tag_count_invalid: { type: "integer" },
          tag_count_lore: { type: "integer" },
          comment_count: { type: "integer" },

          file_size: { type: "integer" },
          parent: { type: "integer" },
          pools: { type: "integer" },
          sets: { type: "integer" },
          commenters: { type: "integer" },
          noters: { type: "integer" },
          faves: { type: "integer" },
          upvotes: { type: "integer" },
          downvotes: { type: "integer" },
          children: { type: "integer" },
          uploader: { type: "integer" },
          approver: { type: "integer" },
          deleter: { type: "integer" },
          flagger: { type: "integer" },
          width: { type: "integer" },
          height: { type: "integer" },
          mpixels: { type: "float" },
          aspect_ratio: { type: "float" },
          duration: { type: "float" },

          tags: { type: "keyword" },
          md5: { type: "keyword" },
          rating: { type: "keyword" },
          file_ext: { type: "keyword" },
          source: { type: "keyword" },
          description: { type: "text" },
          notes: { type: "text" },
          del_reason: { type: "keyword" },
          flag_reason: { type: "keyword" },
          flag_note: { type: "keyword" },

          rating_locked: { type: "boolean" },
          note_locked: { type: "boolean" },
          status_locked: { type: "boolean" },
          flagged: { type: "boolean" },
          pending: { type: "boolean" },
          deleted: { type: "boolean" },
          has_children: { type: "boolean" },
          has_pending_replacements: { type: "boolean" },
          artverified: { type: "boolean" },
        },
      },
    }

    base.document_store.extend ClassMethods
  end

  module ClassMethods
    # Denormalizing the input can be made significantly more
    # efficient when processing large numbers of posts.
    def import(options = {})
      batch_size = options[:batch_size] || 1000

      relation = all
      relation = relation.where("id >= ?", options[:from]) if options[:from]
      relation = relation.where("id <= ?", options[:to])   if options[:to]
      relation = relation.where(options[:query])           if options[:query]

      # PG returns {array,results,like,this}, so we need to parse it
      array_parse = proc do |pid, array|
        [pid, array[1..-2].split(",")]
      end

      failures = []

      relation.find_in_batches(batch_size: batch_size) do |batch|
        post_ids = batch.map(&:id).join(",")

        comments_sql = <<-SQL
          SELECT post_id, count(*) FROM comments
          WHERE post_id IN (#{post_ids})
          GROUP BY post_id
        SQL
        pools_sql = <<-SQL
          SELECT post_id, ( SELECT COALESCE(array_agg(id), '{}'::int[]) FROM pools WHERE post_ids @> ('{}'::int[] || post_id) )
          FROM (SELECT unnest('{#{post_ids}}'::int[])) as input_list(post_id);
        SQL
        sets_sql = <<-SQL
          SELECT post_id, ( SELECT COALESCE(array_agg(id), '{}'::int[]) FROM post_sets WHERE post_ids @> ('{}'::int[] || post_id) )
          FROM (SELECT unnest('{#{post_ids}}'::int[])) as input_list(post_id);
        SQL
        commenter_sql = <<-SQL
          SELECT post_id, array_agg(distinct creator_id) FROM comments
          WHERE post_id IN (#{post_ids}) AND is_hidden = false
          GROUP BY post_id
        SQL
        noter_sql = <<-SQL
          SELECT post_id, array_agg(distinct creator_id) FROM notes
          WHERE post_id IN (#{post_ids}) AND is_active = true
          GROUP BY post_id
        SQL
        faves_sql = <<-SQL
          SELECT post_id, array_agg(user_id) FROM favorites
          WHERE post_id IN (#{post_ids})
          GROUP BY post_id
        SQL
        votes_sql = <<-SQL
          SELECT post_id, array_agg(user_id), array_agg(score) FROM post_votes
          WHERE post_id IN (#{post_ids})
          GROUP BY post_id
        SQL
        child_sql = <<-SQL
          SELECT parent_id, array_agg(id) FROM posts
          WHERE parent_id IN (#{post_ids})
          GROUP BY parent_id
        SQL
        note_sql = <<-SQL
          SELECT post_id, body FROM notes
          WHERE post_id IN (#{post_ids}) AND is_active = true
        SQL
        deletion_sql = <<-SQL
          SELECT post_id, deleter_id, LOWER(reason) as reason, created_at
          FROM post_deletions
          WHERE post_id IN (#{post_ids}) AND is_undeleted = false;
        SQL
        flag_sql = <<-SQL
          SELECT pf.post_id, pf.creator_id, LOWER(pf.reason) as reason, LOWER(pf.note) as note, pf.created_at FROM
            (SELECT MAX(id) as mid, post_id
             FROM post_flags
             WHERE post_id IN (#{post_ids}) AND is_resolved = false AND is_deletion = false
             GROUP BY post_id) pfi
          INNER JOIN post_flags pf ON pf.id = pfi.mid;
        SQL
        pending_replacements_sql = <<-SQL
          SELECT DISTINCT p.id, CASE WHEN pr.post_id IS NULL THEN false ELSE true END FROM posts p
            LEFT OUTER JOIN post_replacements2 pr ON p.id = pr.post_id AND pr.status = 'pending'
          WHERE p.id IN (#{post_ids})
        SQL
        verified_artists_sql = <<-SQL.squish
          SELECT name, linked_user_id FROM artists WHERE linked_user_id IS NOT NULL
        SQL
        fav_count_sql = <<-SQL
          SELECT post_id, count(*) FROM favorites
          WHERE post_id IN (#{post_ids})
          GROUP BY post_id
        SQL

        # Run queries
        conn = ApplicationRecord.connection
        deletions        = conn.execute(deletion_sql)
        # For deletions, we map `post_id`, `deleter_id`, `reason`, `created_at`
        deleter_ids      = deletions.values.map { |p, did, dr, dca| [p, did] }.to_h
        del_reasons      = deletions.values.map { |p, did, dr, dca| [p, dr] }.to_h
        del_dates        = deletions.values.map { |p, did, dr, dca| [p, dca] }.to_h
        flags            = conn.execute(flag_sql)
        # For flags, we map `post_id`, `creator_id`, `reason`, `note`, `created_at`
        flagger_ids      = flags.values.map { |p, fid, fr, fn, fca| [p, fid] }.to_h
        flag_reasons     = flags.values.map { |p, fid, fr, fn, fca| [p, fr] }.to_h
        flag_notes       = flags.values.map { |p, fid, fr, fn, fca| [p, fn] }.to_h
        flag_dates       = flags.values.map { |p, fid, fr, fn, fca| [p, fca] }.to_h
        comment_counts   = conn.execute(comments_sql).values.to_h
        pool_ids         = conn.execute(pools_sql).values.map(&array_parse).to_h
        set_ids          = conn.execute(sets_sql).values.map(&array_parse).to_h
        fave_ids         = conn.execute(faves_sql).values.map(&array_parse).to_h
        commenter_ids    = conn.execute(commenter_sql).values.map(&array_parse).to_h
        noter_ids        = conn.execute(noter_sql).values.map(&array_parse).to_h
        child_ids        = conn.execute(child_sql).values.map(&array_parse).to_h
        verified_artists = conn.execute(verified_artists_sql).values.to_h
        notes            = Hash.new { |h, k| h[k] = [] }
        conn.execute(note_sql).values.each { |p, b| notes[p] << b }
        pending_replacements = conn.execute(pending_replacements_sql).values.to_h
        fav_counts = conn.execute(fav_count_sql).values.to_h

        # Special handling for votes to do it with one query
        vote_ids = conn.execute(votes_sql).values.map do |pid, uids, scores|
          uids   = uids[1..-2].split(",").map(&:to_i)
          scores = scores[1..-2].split(",").map(&:to_i)
          [pid.to_i, uids.zip(scores)]
        end

        upvote_ids   = vote_ids.map { |pid, user| [pid, user.reject { |uid, s| s <= 0 }.map { |uid, _| uid }] }.to_h
        downvote_ids = vote_ids.map { |pid, user| [pid, user.reject { |uid, s| s >= 0 }.map { |uid, _| uid }] }.to_h

        empty = []
        batch.map! do |p|
          index_options = {
            comment_count:            comment_counts[p.id] || 0,
            pools:                    pool_ids[p.id]       || empty,
            sets:                     set_ids[p.id]        || empty,
            faves:                    fave_ids[p.id]       || empty,
            upvotes:                  upvote_ids[p.id]     || empty,
            downvotes:                downvote_ids[p.id]   || empty,
            children:                 child_ids[p.id]      || empty,
            commenters:               commenter_ids[p.id]  || empty,
            noters:                   noter_ids[p.id]      || empty,
            notes:                    notes[p.id]          || empty,
            deleter:                  deleter_ids[p.id]    || empty,
            del_reason:               del_reasons[p.id]    || empty,
            deleted_at:               del_dates[p.id],
            flagger:                  flagger_ids[p.id]    || empty,
            flag_reason:              flag_reasons[p.id]   || empty,
            flag_note:                flag_notes[p.id]     || empty,
            fav_count:                fav_counts[p.id]     || 0,
            flagged_at:               flag_dates[p.id],
            has_pending_replacements: pending_replacements[p.id],
            artverified:              p.tag_array.any? { |tag| verified_artists.key?(tag) && verified_artists[tag] == p.uploader_id },
          }

          meta = { _id: p.id, data: p.as_indexed_json(index_options) }
          if (version = p.index_version)
            meta[:version] = version
            meta[:version_type] = "external_gte"
          end

          { index: meta }
        end

        response = client.bulk({
          index: index_name,
          body:  batch,
        })

        next unless response["errors"]

        # A 409 means a newer document already won. Collect anything else and keep
        # going, so one bad document can't cost every later batch, then fail loudly.
        failures.concat(response["items"].filter_map do |item|
          result = item["index"]
          next if result["error"].nil? || result["status"] == 409

          "#{result['_id']}: #{result['error']['type']} (#{result['error']['reason']})"
        end)
      end

      raise ImportError, "Failed to index #{failures.size} post(s): #{failures.first(5).join('; ')}" if failures.any?
    end

    # An unversioned delete leaves a tombstone only one version past the document, so a write
    # that read the post before it was destroyed would bring the document back.
    # A fresh change_seq is higher than any version such a write could carry.
    def delete_document(id, refresh: "false")
      version = connection.select_value("SELECT nextval('posts_change_seq_seq')") + INDEX_VERSION_OFFSET
      client.delete(index: index_name, id: id, refresh: refresh, version: version, version_type: "external_gte", ignore: 404)
    end
  end

  def index_version
    # All parallel test workers share one `posts_test` index while keeping separate databases,
    # so their post ids and change_seqs collide with no ordering between them.
    return nil if Rails.env.test?

    change_seq + INDEX_VERSION_OFFSET
  end

  def as_indexed_json(options = {})
    flag = unless options.key?(:flagger) && options.key?(:flag_reason) && options.key?(:flag_note) && options.key?(:flagged_at)
             ::PostFlag.where(post_id: id, is_resolved: false).order(id: :desc).first
           end
    deletion = unless options.key?(:deleter) && options.key?(:del_reason) && options.key?(:deleted_at)
                 ::PostDeletion.current_for(self)
               end

    {
      created_at:               created_at,
      updated_at:               updated_at,
      commented_at:             last_commented_at,
      comment_bumped_at:        last_comment_bumped_at,
      noted_at:                 last_noted_at,
      id:                       id,
      up_score:                 up_score,
      down_score:               down_score,
      score:                    score,
      hotness:                  hotness,
      fav_count:                options.key?(:fav_count) ? options[:fav_count] : fav_count,
      tag_count:                tag_count,
      change_seq:               change_seq,

      tag_count_general:        tag_count_general,
      tag_count_artist:         tag_count_artist,
      tag_count_contributor:    tag_count_contributor,
      tag_count_character:      tag_count_character,
      tag_count_copyright:      tag_count_copyright,
      tag_count_meta:           tag_count_meta,
      tag_count_species:        tag_count_species,
      tag_count_invalid:        tag_count_invalid,
      tag_count_lore:           tag_count_lore,

      comment_count:            options[:comment_count] || comment_count,
      file_size:                file_size,
      parent:                   parent_id,
      pools:                    options[:pools]      || ::Pool.where("post_ids @> ARRAY[?]::int[]", id).pluck(:id),
      sets:                     options[:sets]       || ::PostSet.where("post_ids @> ARRAY[?]::int[]", id).pluck(:id),
      commenters:               options[:commenters] || ::Comment.undeleted.where(post_id: id).pluck(:creator_id),
      noters:                   options[:noters]     || ::Note.active.where(post_id: id).pluck(:creator_id),
      faves:                    options[:faves]      || ::Favorite.where(post_id: id).pluck(:user_id),
      upvotes:                  options[:upvotes]    || ::PostVote.where(post_id: id).where("score > 0").pluck(:user_id),
      downvotes:                options[:downvotes]  || ::PostVote.where(post_id: id).where("score < 0").pluck(:user_id),
      children:                 options[:children]   || ::Post.where(parent_id: id).pluck(:id),
      notes:                    options[:notes]      || ::Note.active.where(post_id: id).pluck(:body),
      uploader:                 uploader_id,
      approver:                 approver_id,
      deleter:                  options[:deleter]       || deletion&.deleter_id,
      del_reason:               options[:del_reason]    || deletion&.reason&.downcase,
      flagger:                  options[:flagger]       || flag&.creator_id,
      flag_reason:              options[:flag_reason]   || flag&.reason&.downcase,
      flag_note:                options[:flag_note]     || flag&.note&.downcase,
      width:                    image_width,
      height:                   image_height,
      mpixels:                  image_width && image_height ? (image_width.to_f * image_height / 1_000_000).round(2) : 0.0,
      aspect_ratio:             image_width && image_height ? (image_width.to_f / [image_height, 1].max).round(2) : 1.0,
      duration:                 duration,

      tags:                     tag_string.split,
      md5:                      md5,
      rating:                   rating,
      file_ext:                 file_ext,
      source:                   source_array,
      description:              description.presence,

      rating_locked:            is_rating_locked,
      note_locked:              is_note_locked,
      status_locked:            is_status_locked,
      flagged:                  is_flagged,
      pending:                  is_pending,
      deleted:                  is_deleted,
      has_children:             has_children,
      has_pending_replacements: options.key?(:has_pending_replacements) ? options[:has_pending_replacements] : replacements.pending.any?,
      artverified:              options.key?(:artverified) ? options[:artverified] : uploader_linked_artists.any?,

      flagged_at:               options.key?(:flagged_at) ? options[:flagged_at] : flag&.created_at,
      deleted_at:               options.key?(:deleted_at) ? options[:deleted_at] : deletion&.created_at,
    }
  end
end
