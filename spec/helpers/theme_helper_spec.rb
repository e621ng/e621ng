# frozen_string_literal: true

require "rails_helper"

RSpec.describe ThemeHelper do
  describe "#early_settings_manifest" do
    subject(:manifest) { helper.early_settings_manifest }

    it "flattens every entry with a storage key and attribute name" do
      expect(manifest.size).to eq(12)
      expect(manifest).to all(include("key" => be_present, "attr" => be_present, "default" => anything))
    end

    it "uses unique attribute names" do
      expect(manifest.pluck("attr")).to eq(manifest.pluck("attr").uniq)
    end

    it "does not ship the option lists" do
      expect(manifest).to all(satisfy { |entry| !entry.key?("options") })
    end

    def default_for(key)
      helper.early_settings_manifest.find { |entry| entry["key"] == key }["default"]
    end

    it "applies the primary site's theme_defaults" do
      allow(Danbooru.config.custom_configuration).to receive(:theme_defaults).and_return({ logo: "default" })

      expect(default_for("theme-logo")).to eq("default")
      expect(default_for("theme")).to eq("hexagon")
    end

    context "with a site profile overriding theme_defaults" do
      include_context "with tag-locked site profile"

      let(:mlp_profile) do
        {
          hosts: %w[mlp.example],
          safe_mode: false,
          required_tags: %w[my_little_pony],
          overrides: { theme_defaults: { main: "pony", extra: "none" } },
        }
      end

      it "uses the current site's defaults" do
        expect(default_for("theme")).to eq("hexagon")
        CurrentSite.with("mlp") do
          expect(default_for("theme")).to eq("pony")
          expect(default_for("theme-extra")).to eq("none")
          expect(default_for("theme-logo")).to eq("pride")
        end
      end
    end
  end

  describe "theme option lists" do
    let(:template) { Nokogiri::HTML5.fragment(render(partial: "users/partials/edit/appearance")) }

    Danbooru::EnvironmentConfiguration::THEME_DEFAULT_ENTRIES.each do |name, path|
      it "lists every #{name} choice from the appearance settings" do
        options = template.css("[data-local-setting='Theme.#{path.last}'] option").pluck("value")
        expect(options).not_to be_empty
        expect(ThemeHelper::EARLY_SETTINGS_JSON.dig(*path, "options")).to match_array(options)
      end
    end
  end

  describe "layouts/_theme_include" do
    it "embeds the manifest on the inline script" do
      allow(view).to receive_messages(controller_name: "posts", action_name: "index")
      render partial: "layouts/theme_include"

      settings = Nokogiri::HTML5.fragment(rendered).at_css("script")["data-settings"]
      expect(JSON.parse(settings)).to eq(helper.early_settings_manifest)
      expect(rendered).to include("const isStaticHome = false;")
      expect(Nokogiri::HTML5.fragment(rendered).at_css("script")["id"]).to eq("early-settings")
    end

    it "flags the static homepage" do
      allow(view).to receive_messages(controller_name: "static", action_name: "home")
      render partial: "layouts/theme_include"

      expect(rendered).to include("const isStaticHome = true;")
    end
  end
end
