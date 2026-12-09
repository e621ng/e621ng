# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApplicationRecord do
  let(:conn) { Post.connection }

  def current_timeout
    conn.select_value("SHOW statement_timeout")
  end

  before do
    # The helpers are no-ops in test; run them for real here.
    allow(Rails.env).to receive(:test?).and_return(false)
    conn.execute("SET statement_timeout = '7s'")
  end

  describe ".without_timeout" do
    it "disables the timeout inside the block" do
      expect(Post.without_timeout { current_timeout }).to eq("0")
    end

    it "restores the previous timeout instead of a fixed default" do
      Post.without_timeout { nil }
      expect(current_timeout).to eq("7s")
    end

    it "restores the previous timeout when the block raises" do
      expect { Post.without_timeout { raise "boom" } }.to raise_error("boom")
      expect(current_timeout).to eq("7s")
    end
  end

  describe ".with_timeout" do
    it "applies the given timeout inside the block" do
      expect(Post.with_timeout(500) { current_timeout }).to eq("500ms")
    end

    it "restores the previous timeout" do
      Post.with_timeout(500) { nil }
      expect(current_timeout).to eq("7s")
    end

    it "restores the outer timeout when nested" do
      inner = Post.with_timeout(500) do
        Post.without_timeout { nil }
        current_timeout
      end
      expect(inner).to eq("500ms")
    end

    it "returns the default value on a statement error" do
      expect(Post.with_timeout(500, :fallback) { raise ActiveRecord::StatementInvalid, "x" }).to eq(:fallback)
      expect(current_timeout).to eq("7s")
    end
  end
end
