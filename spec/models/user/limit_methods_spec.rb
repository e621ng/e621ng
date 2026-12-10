# frozen_string_literal: true

require "rails_helper"

RSpec.describe User do
  describe "#statement_timeout" do
    it "reports the web statement timeout from the config" do
      allow(Danbooru.config.custom_configuration).to receive(:statement_timeout).and_return(4_321)
      expect(build(:user).statement_timeout).to eq(4_321)
    end

    it "is the same for every level" do
      expect(build(:admin_user).statement_timeout).to eq(User.anonymous.statement_timeout)
    end
  end
end
