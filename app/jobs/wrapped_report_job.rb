# frozen_string_literal: true

class WrappedReportJob < ApplicationJob
  sidekiq_options queue: "low_prio", retry: false, lock: :until_executed, lock_args_method: :lock_args, lock_ttl: 1.hour.to_i

  def self.lock_args(args)
    [args[0], args[1]]
  end

  def perform(user_id, year)
    report = WrappedReport.find_by(user_id: user_id, year: year)
    return if report.nil? || report.fresh?

    report.generate!
  rescue StandardError => e
    # Re-raising keeps the until_executed lock for its full TTL (retry: false never unlocks),
    # so later enqueues would be dropped. generate! has already marked the report failed.
    DanbooruLogger.log(e)
  end
end
