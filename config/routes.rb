# frozen_string_literal: true

id_name_constraint = { id: %r{[^/]+?}, format: /json|html/ }.freeze
Rails.application.routes.draw do
  if Danbooru.config.enable_oauth_provider?
    use_doorkeeper_openid_connect
    use_doorkeeper do
      controllers authorizations: "oauth_authorizations"
      skip_controllers :applications, :authorized_applications
    end
    resources :oauth_authorized_applications, path: "applications/authorized", controller: "oauth_authorized_applications", only: %i[index destroy]
    resources :oauth_applications, only: %i[index new create show edit update destroy], path: "applications" do
      collection { get :mine }
      member { post :regenerate_secret }
    end
  end
  require "sidekiq/web"
  require "sidekiq_unique_jobs/web"
  require "sidekiq/cron/web"

  mount Sidekiq::Web => "/sidekiq", constraints: AdminRouteConstraint.new, as: "sidekiq"
  # Admins whose login is too old to reach the mount above re-confirm their password.
  get "sidekiq(/*path)", constraints: AdminRouteConstraint.new(require_reauth: false),
                         to: redirect { |_params, req| Rails.application.routes.url_helpers.confirm_password_session_path(url: req.fullpath) }

  namespace :staff do
    # Staff wikis and files
    resources :files, only: %i[index show new create edit update destroy]
    resources :wikis do
      resources :references, only: %i[create destroy], controller: "wiki_refs" do
        collection { post :bulk_create }
      end
      member do
        put :revert
        post :claim
        post :unclaim
      end
    end
    resources :wiki_versions, only: %i[index show] do
      collection do
        get :diff
      end
    end

    # Automod
    resource :automod, only: [] do
      resources :rules, controller: "automod_rules", only: %i[index new create edit update destroy]
      resources :dmails, controller: "automod_dmails", only: %i[index show] do
        member do
          put :mark_as_read
          put :mark_as_unread
        end
      end
    end

    # Previously under /admin/
    resources :users, only: %i[edit update] do
      member do
        get :edit_blacklist
        post :update_blacklist
        get :request_password_reset
        post :password_reset
        post :totp_reset
        get :anonymize
        post :anonymize, action: :anonymize_confirm
      end
      resources :dmails, only: %i[index show]
    end
    resource :admin_dashboard, only: %i[show], controller: "admin_dashboards"
    resources :discord_reports, only: %i[index]
    resources :exceptions, only: %i[index show]
    resource :reowner, controller: "reowner", only: %i[new create]
    resource :stuck_dnp, controller: "stuck_dnp", only: %i[new create]
    resources :destroyed_posts, only: %i[index show update]
    resources :vote_trends, only: [:index]

    # Previously under /security/
    resources :security, only: %i[index] do
      collection do
        put :panic
        put :enact
        put :uploads_min_level
        put :uploads_hide_pending
        put :maintenance
      end
    end

    # Previously under /moderator/
    resource :moderator_dashboard, only: %i[show], controller: "moderator_dashboards"
    resource :post_diff, only: %i[show]
    resource :user_alts, only: %i[show]
    resources :ip_addrs, only: %i[index] do
      collection do
        get :export
      end
    end
    resources :user_cleanups, only: %i[show], param: :user_id do
      member do
        post :clear_avatar
        post :clear_profile
        post :hide_comments
        post :hide_forum_posts
        post :hide_blips
      end
    end
    namespace :post do
      resource :approval, only: %i[create destroy]
      resources :disapprovals, only: %i[create index]
      resources :posts, only: [] do
        member do
          get :confirm_delete
          post :expunge
          post :delete
          post :undelete
          get :confirm_move_favorites
          post :move_favorites
          get :confirm_ban
          post :ban
          post :unban
          post :regenerate_thumbnails
          post :regenerate_videos
          get :ai_check
          get :previous_owners
          post :reowner
        end
      end
    end
  end

  resources :edit_histories
  resources :popular, only: %i[index]
  resources :search_trends, only: %i[index] do
    collection do
      get :rising
      get :settings
      post :update_settings
      post :clear_cache
      get :track
      delete :purge
    end
  end
  resources :search_trend_hourlies, only: %i[index]
  namespace :maintenance do
    namespace :user do
      resource :count_fixes, only: %i[new create]
      resource :email_notification, only: %i[show destroy]
      resource :password_reset, only: %i[new create edit update]
      resource :login_reminder, only: %i[new create]
      resource :deletion, only: %i[show destroy]
      resource :email_change, only: %i[new create]
      resource :dmail_filter, only: %i[edit update]
      resource :avatar, only: %i[edit update]
    end
  end

  resources :api_keys, except: %i[edit update show] do
    member do
      post :regenerate
    end
  end
  resource :totp, only: %i[show new create destroy], controller: "totps" do
    post :regenerate_backup_codes, on: :collection
  end

  resources :avoid_postings, constraints: id_name_constraint do
    member do
      put :delete
      put :undelete
    end
  end

  resources :avoid_posting_versions, only: %i[index]

  resources :staff_notes, except: %i[destroy] do
    collection do
      get :search
    end
    member do
      put :delete
      put :undelete
    end
  end

  resources :tickets, except: %i[edit destroy] do
    member do
      post :claim
      post :unclaim
    end
  end

  resources :appeals, except: %i[edit destroy] do
    member do
      post :claim
      post :unclaim
    end
  end

  resources :takedowns do
    collection do
      post :count_matching_posts
    end
    member do
      post :add_by_ids
      post :add_by_tags
      post :remove_by_ids
      post :clear_posts
    end
  end

  resources :artists, constraints: id_name_constraint do
    member do
      put :revert
    end
    collection do
      get :show_or_new
    end
  end
  resources :artist_urls, only: %i[index]
  resources :artist_versions, only: %i[index] do
    collection do
      get :search
    end
  end
  resources :bans
  resources :bulk_update_requests do
    member do
      post :approve
    end
  end
  resources :comments do
    resource :votes, controller: "comment_votes", only: %i[create destroy]
    collection do
      get :search
    end
    member do
      post :hide
      post :unhide
      post :warning
    end
  end
  resources :comment_votes, only: %i[index] do
    collection do
      post :lock
      post :delete
    end
  end
  resources :dmails, only: %i[new create index show destroy] do
    member do
      put :mark_as_read
      put :mark_as_unread
      put :undelete
    end
    collection do
      put :mark_all_as_read
      put :bulk_delete
    end
  end
  resource :dtext_preview, only: %i[create]
  resources :db_exports, only: %i[index]
  resources :favorites, only: %i[index create destroy]
  resources :forum_posts do
    resource :votes, controller: "forum_post_votes", only: %i[show create destroy]
    member do
      post :hide
      post :unhide
      post :warning
    end
    collection do
      get :search
    end
  end
  resources :forum_topics do
    member do
      get :latest
      post :hide
      post :unhide
      post :subscribe
      post :unsubscribe
    end
    collection do
      post :mark_all_as_read
    end
    resource :visit, controller: "forum_topic_visits"
  end
  get "forum_topics/:id/posts/:post_id", to: "forum_topics#show_post", as: :forum_topic_post, constraints: { id: /\d+/, post_id: /\d+/ }
  resources :forum_categories
  resources :forums, only: %i[index show]
  resources :help_pages, controller: "help", path: "help" do
    collection do
      get :list
    end
  end
  resources :ip_bans
  resources :upload_whitelists, except: %i[show] do
    collection do
      get :is_allowed
    end
  end
  resources :upload_url_rules, except: %i[show] do
    collection do
      get :check
    end
  end
  resources :email_blacklists, only: %i[new create destroy index]
  resources :search_trend_blacklists, only: %i[index new create edit update destroy]
  resource :iqdb_queries, only: %i[show] do
    collection do
      post :show
    end
  end
  resources :mod_actions
  resources :news_updates
  resources :notes do
    collection do
      get :search
    end
    member do
      put :revert
    end
  end
  resources :note_versions, only: %i[index]
  resources :pools do
    member do
      put :revert
    end
    collection do
      get :gallery
    end
    resource :order, only: %i[edit], controller: "pool_orders"
  end
  resource :pool_element, only: %i[create destroy] do
    get :recent, on: :collection
  end
  resources :pool_versions, only: %i[index] do
    member do
      get :diff
    end
  end
  resources :post_replacements, only: %i[index new create destroy] do
    member do
      put :approve
      put :reject
      post :promote
      put :toggle_penalize
      put :transfer
    end
  end
  get "deleted_posts", to: redirect { |_params, request|
    user_id = request.params[:user_id]
    user_id.present? ? "/post_deletions?#{{ search: { uploader_id: user_id } }.to_query}" : "/post_deletions"
  }
  resources :p, only: %i[show], controller: "posts_short"
  get "/a/:name" => "artists_short#show", as: :short_artist, format: false, constraints: { name: /.+/ }
  resources :posts, only: %i[index show update] do
    resources :replacements, only: %i[index new create], controller: "post_replacements"
    resource :votes, controller: "post_votes", only: %i[create destroy]
    resource :flag, controller: "post_flags", only: %i[destroy]
    resources :favorites, controller: "post_favorites", only: %i[index]
    collection do
      get :random
      get :count
    end
    member do
      get :update_iqdb
      put :revert
      put :copy_notes
      get :show_seq
      put :mark_as_translated
      get :comments, to: "comments#for_post"
      resource :similar, only: [], controller: "post_recommendations" do
        get :artist
        get :tags
        get "", to: redirect { |params, req| "/iqdb_queries#{req.format.json? ? '.json' : ''}?post_id=#{params[:id]}" }
      end
    end
  end
  resources :post_votes, only: %i[index], as: :index_post_votes do
    collection do
      post :lock
      post :delete
    end
  end
  resources :post_events, only: :index
  resources :post_flags, except: %i[destroy] do
    member do
      post :clear_note
    end
  end
  resources :post_deletions, only: %i[index show]
  resources :post_approvals, only: %i[index]
  resources :post_versions, only: %i[index] do
    member do
      put :undo
      put :hide
      put :unhide
    end
  end
  resource :related_tag, only: %i[show update]
  match "related_tag/bulk", to: "related_tags#bulk", via: %i[get post]
  resource :session, only: %i[new create destroy] do
    collection do
      get :confirm_password
      get :totp
      post :verify_totp
    end
  end
  resources :user_sessions, path: "session/active", only: %i[index destroy] do
    collection do
      delete :revoke_others
    end
  end
  resources :stats, only: %i[index]
  get "wrapped/:year", to: "wrapped_reports#show", as: :wrapped_report, defaults: { format: :json }, constraints: { year: /\d+/ }
  resources :tags, constraints: id_name_constraint do
    resource :correction, only: %i[new create show], controller: "tag_corrections"
    collection do
      post :preview
    end
  end
  resources :tag_type_versions
  resources :tag_aliases do
    member do
      post :approve
      post :undo
    end
  end
  resource :tag_alias_request, only: %i[new create] do
    get :check
  end
  resources :tag_implications do
    member do
      post :approve
      post :undo
    end
  end
  resource :tag_implication_request, only: %i[new create] do
    get :check
  end
  resources :upload_karma_events, only: :index
  resources :uploads do
    collection do
      get :preview
    end
  end
  resources :users do
    resource :password, only: %i[edit], controller: "maintenance/user/passwords"

    member do
      get :upload_limit
      get :toggle_uploads
      get :toggle_karma_free
      post :disable_uploads
      post :disable_karma_free
      post :flush_favorites
      get :fix_counts
      get "/api_key", to: redirect("/api_keys")
    end

    collection do
      get :home
      get :search
      get :custom_style
      get :settings
      get :me

      get :avatar_menu
      get :upload_tags
    end
  end
  resources :user_feedbacks do
    collection do
      get :search
    end
    member do
      put :delete
      put :undelete
    end
  end
  resources :user_name_change_requests
  resource :user_revert, only: %i[new create]
  resources :wiki_pages, constraints: id_name_constraint do
    member do
      put :revert
    end
    collection do
      get :search
      get :show_or_new
    end
  end
  resources :wiki_page_versions, only: %i[index show] do
    collection do
      get :diff
    end
  end
  resources :blips do
    member do
      post :delete
      post :undelete
      post :warning
    end
  end
  resources :post_report_reasons
  resources :post_flag_reasons do
    collection do
      post :clear_cache
      post :set_ai_flag_reason
    end
  end
  resources :post_sets do
    collection do
      get :for_select
    end
    member do
      get :maintainers
      get :post_list
      post :update_posts
      post :add_posts
      post :remove_posts
    end
  end
  resources :saved_searches do
    collection do
      get :badge
      post :mark_all_seen
    end
    member do
      get :visit
    end
  end
  resources :tag_subscriptions, only: %i[index create destroy] do
    collection do
      get :visit
    end
  end
  resources :post_set_maintainers do
    member do
      get :approve
      get :block
      get :deny
    end
  end
  resource :email do
    collection do
      get :activate_user
      get :resend_confirmation
    end
  end
  resources :mascots, only: %i[index new create edit update destroy]

  resource :terms_of_use, only: %i[show] do
    collection do
      post :accept
      post :clear_cache
      post :bump_version
    end
  end

  resource :auth, only: [] do
    collection do
      get :login
      get :totp
    end
  end

  # Resource Shorthand
  resources :wpages, controller: "wiki_pages"
  resources :ftopics, controller: "forum_topics"
  resources :fposts, controller: "forum_posts"

  # Legacy aliases
  get "/artist" => redirect { |_params, req| "/artists?page=#{req.params[:page]}&search[name]=#{CGI.escape(req.params[:name].to_s)}" }
  get "/artist/index" => redirect { |_params, req| "/artists?page=#{req.params[:page]}" }
  get "/artist/show/:id" => redirect("/artists/%{id}")
  get "/artist/show" => redirect { |_params, req| "/artists?name=#{CGI.escape(req.params[:name].to_s)}" }
  get "/artist/history/:id" => redirect("/artist_versions?search[artist_id]=%{id}")
  get "/artist/recent_changes" => redirect("/artist_versions")

  get "/comment" => redirect { |_params, req| "/comments?page=#{req.params[:page]}" }
  get "/comment/index" => redirect { |_params, req| "/comments?page=#{req.params[:page]}" }
  get "/comment/show/:id" => redirect("/comments/%{id}")
  get "/comment/new" => redirect("/comments")
  get("/comment/search" => redirect do |_params, req|
    if req.params[:query] =~ /^user:(.+)/i
      "/comments?group_by=comment&search[creator_name]=#{CGI.escape($1)}"
    else
      "/comments/search"
    end
  end)

  get "/favorite" => redirect { |_params, req| "/favorites?page=#{req.params[:page]}" }
  get "/favorite/index" => redirect { |_params, req| "/favorites?page=#{req.params[:page]}" }

  get "/forum" => redirect("/forums")
  get "/forum/index" => redirect("/forums")
  get "/forum/show/:id" => redirect { |_params, req| "/forum_posts/#{req.params[:id]}?page=#{req.params[:page]}" }
  get "/forum/search" => redirect("/forum_posts/search")

  get "/help/show/:title" => redirect("/help/%{title}")

  get "/note" => redirect { |_params, req| "/notes?page=#{req.params[:page]}" }
  get "/note/index" => redirect { |_params, req| "/notes?page=#{req.params[:page]}" }
  get "/note/history" => redirect { |_params, req| "/note_versions?search[updater_id]=#{req.params[:user_id]}" }

  get "/pool" => redirect { |_params, req| "/pools?page=#{req.params[:page]}" }
  get "/pool/index" => redirect { |_params, req| "/pools?page=#{req.params[:page]}" }
  get "/pool/show/:id" => redirect("/pools/%{id}")
  get "/pool/history/:id" => redirect("/pool_versions?search[pool_id]=%{id}")
  get "/pool/recent_changes" => redirect("/pool_versions")

  get "/post/index/:page/:tags" => redirect { |params, _req| "/posts?tags=#{CGI.escape(params[:tags].to_s)}&page=#{params[:page].to_i}" }
  get "/post/index/:page" => redirect { |params, _req| "/posts?tags=&page=#{params[:page].to_i}" }
  get "/post/index" => redirect { |_params, req| "/posts?tags=#{CGI.escape(req.params[:tags].to_s)}&page=#{req.params[:page]}" }
  get "/post" => redirect { |_params, req| "/posts?tags=#{CGI.escape(req.params[:tags].to_s)}&page=#{req.params[:page]}" }
  get "/post/upload" => redirect("/uploads/new")
  get "/post/atom" => redirect { |_params, req| "/posts.atom?tags=#{CGI.escape(req.params[:tags].to_s)}" }
  get "/post/atom.feed" => redirect { |_params, req| "/posts.atom?tags=#{CGI.escape(req.params[:tags].to_s)}" }
  get "/post/popular_by_day" => redirect("/popular")
  get "/post/popular_by_week" => redirect("/popular")
  get "/post/popular_by_month" => redirect("/popular")
  # This redirect preserves all query parameters and the request format
  get "/explore/posts/popular(*all)" => redirect(path: "/popular%{all}"), defaults: { all: "" }
  get "/post/show/:id/:tag_title" => redirect("/posts/%{id}")
  get "/post/show/:id" => redirect("/posts/%{id}")
  get "/post/show" => redirect { |_params, req| "/posts?md5=#{req.params[:md5]}" }
  get "/post/view/:id/:tag_title" => redirect("/posts/%{id}")
  get "/post/view/:id" => redirect("/posts/%{id}")
  get "/post/flag/:id" => redirect("/posts/%{id}")

  get("/post_tag_history" => redirect do |_params, req|
    page = req.params[:before_id].present? ? "b#{req.params[:before_id]}" : req.params[:page]
    "/post_versions?page=#{page}&search[updater_id]=#{req.params[:user_id]}"
  end)
  get "/post_tag_history/index" => redirect { |_params, req| "/post_versions?page=#{req.params[:page]}&search[post_id]=#{req.params[:post_id]}" }

  get "/tag" => redirect { |_params, req| "/tags?page=#{req.params[:page]}&search[name_matches]=#{CGI.escape(req.params[:name].to_s)}&search[order]=#{req.params[:order]}&search[category]=#{req.params[:type]}" }
  get "/tag/index" => redirect { |_params, req| "/tags?page=#{req.params[:page]}&search[name_matches]=#{CGI.escape(req.params[:name].to_s)}&search[order]=#{req.params[:order]}" }

  get "/tag_implication" => redirect { |_params, req| "/tag_implications?search[name_matches]=#{CGI.escape(req.params[:query].to_s)}" }
  get "/tag_alias" => redirect { |_params, req| "/tag_aliases?search[antecedent_name]=#{CGI.escape(req.params[:query].to_s)}&search[consequent_name]=#{CGI.escape(req.params[:aliased_to].to_s)}" }

  get "/takedown/show/:id" => redirect("/takedowns/%{id}")

  get "/user" => redirect { |_params, req| "/users?page=#{req.params[:page]}" }
  get "/user/index" => redirect { |_params, req| "/users?page=#{req.params[:page]}" }
  get "/user/show/:id" => redirect("/users/%{id}")
  get "/user/login" => redirect("/session/new")
  get "/user_record" => redirect { |_params, req| "/user_feedbacks?search[user_id]=#{req.params[:user_id]}" }

  get "/wiki" => redirect { |_params, req| "/wiki_pages?page=#{req.params[:page]}" }
  get "/wiki/index" => redirect { |_params, req| "/wiki_pages?page=#{req.params[:page]}" }
  get "/wiki/rename" => redirect("/wiki_pages")
  get "/wiki/show/:title" => redirect("/wiki_pages/%{title}")
  get "/wiki/show" => redirect { |_params, req| "/wiki_pages?title=#{CGI.escape(req.params[:title].to_s)}" }
  get "/wiki/recent_changes" => redirect { |_params, req| "/wiki_page_versions?search[updater_id]=#{req.params[:user_id]}" }
  get "/wiki/history/:title" => redirect("/wiki_page_versions?title=%{title}")

  # Static controller routes
  get "/static/keyboard_shortcuts" => redirect("/users/settings?tab=shortcuts", status: 301)
  get "/static/site_map" => "static#site_map", :as => "site_map"
  get "/static/privacy" => "static#privacy", as: "privacy_policy"
  get "/static/privacy/discordbot" => "static#privacy_discordbot", as: "privacy_discordbot"
  get "/static/code_of_conduct" => "static#code_of_conduct", as: "code_of_conduct"
  get "/static/takedown" => "static#takedown", as: "takedown_static"
  get "/static/terms_of_service" => redirect("/terms_of_use")
  get "/static/contact" => "static#contact", :as => "contact"
  get "/static/discord" => "static#discord", as: "discord_get"
  post "/static/discord" => "static#discord", as: "discord_post"
  get "/static/toggle_mobile_mode" => "static#disable_mobile_mode", as: "disable_mobile_mode"
  get "/static/theme" => redirect("/users/settings?tab=appearance", status: 301)
  get "/static/avoid_posting" => "static#avoid_posting", as: "avoid_posting_static"
  get "/static/furid" => "static#furid", as: "furid"
  get "/meta_searches/tags" => "meta_searches#tags", :as => "meta_searches_tags"
  get "/robots.txt" => "static#robots", as: :robots
  get "/sitemap.xml.gz" => "sitemaps#index", as: :sitemap, format: false
  get "/sitemaps/static.xml.gz" => "sitemaps#static", as: :static_sitemap, format: false
  get "/sitemaps/forum_topics/:chunk.xml.gz" => "sitemaps#forum_topics", as: :forum_topics_sitemap, format: false, constraints: { chunk: /\d{1,6}/ }

  # Load balancer health checks
  get "status" => "rails/health#show", as: :rails_health_check
  get "health" => "health#index", as: :health_check

  # Path before [#2116](https://github.com/e621ng/e621ng/pull/2116)
  get "/db_export", to: redirect("/db_exports")

  # Staff route consolidation.
  # The admin/moderator/security namespaces were merged into /staff/.
  # These GET redirects keep old bookmarks working; POST/PUT endpoints are intentionally skipped.
  get "/admin/dashboard", to: redirect("/staff/admin_dashboard")
  get "/admin/automod_rules", to: redirect("/staff/automod/rules")
  get "/admin/automod_dmails", to: redirect("/staff/automod/dmails")
  get "/admin/*path", to: redirect("/staff/%{path}")
  get "/moderator/dashboard", to: redirect("/staff/moderator_dashboard")
  get "/moderator/*path", to: redirect("/staff/%{path}")
  get "/security", to: redirect("/staff/security")
  get "/security/dashboard", to: redirect("/staff/security")
  get "/security/*path", to: redirect("/staff/%{path}")

  root to: "static#home"

  get "*other", to: "static#not_found"
end
