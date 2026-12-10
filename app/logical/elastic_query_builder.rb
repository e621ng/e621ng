# frozen_string_literal: true

class ElasticQueryBuilder
  # Milliseconds. Kept apart from the Postgres statement timeout: the search cluster has its own load profile.
  SEARCH_TIMEOUT = 3_000

  attr_accessor :q, :must, :must_not, :should, :order
  attr_reader :has_invalid_input

  def initialize(query)
    @q = query
    # These terms are ANDed together
    @must = []
    # These terms are NOT ANDed together
    @must_not = []
    # These terms are ORed together
    @should = []
    @order = []
    @function_score = nil
    @has_invalid_input = false
    build
  end

  # Constructs the `query` field of the hash sent to `model_class.document_store.search` to perform a search using opensearch. Can be used as a recursive subquery.
  # ### Parameters
  # * `return_nil_if_empty` [`true`]: If all are empty, return `nil` or return a properly
  # constructed empty query hash?
  #
  # ### Side-effects
  # If `return_nil_if_empty` is true, and
  # * if `must.empty?`, must will have `{ match_all: {} }` pushed onto it.
  # * if `@function_score.present?`, `@function_score[:query]` will be overwritten.
  def create_query_obj(return_nil_if_empty: true)
    return if return_nil_if_empty && must.empty? && must_not.empty? && should.empty?
    if must.empty?
      must.push({ match_all: {} })
    end

    query = {
      bool: {
        must: must,
        must_not: must_not,
        should: should,
      },
    }

    if @minimum_should_match.present?
      query[:bool][:minimum_should_match] = @minimum_should_match
    elsif should.any?
      query[:bool][:minimum_should_match] = 1
    end

    if @function_score.present?
      @function_score[:query] = query
      query = { function_score: @function_score }
    end
    query
  end

  def search
    # Return empty result set if invalid input was detected (e.g., dates with years outside 0-9999)
    if @has_invalid_input
      search_body = {
        query: { match_none: {} },
        sort: order,
        _source: false,
      }
      return model_class.document_store.search(search_body)
    end

    query = create_query_obj(return_nil_if_empty: false)

    search_body = {
      query: query,
      sort: order,
      _source: false,
      timeout: "#{SEARCH_TIMEOUT}ms",
    }

    model_class.document_store.search(search_body)
  end

  def match_any(*args)
    # Explicitly set minimum should match, even though it may not be required in this context.
    { bool: { minimum_should_match: 1, should: args } }
  end

  def match_none(*args)
    { bool: { must_not: args } }
  end

  def range_relation(arr, field)
    return if arr.nil?
    return if arr.size < 2
    return if arr[1].nil?

    case arr[0]
    when :eq
      if arr[1].is_a?(Time)
        { range: { field => { gte: arr[1].beginning_of_day, lte: arr[1].end_of_day } } }
      else
        { term: { field => arr[1] } }
      end
    when :gt
      { range: { field => { gt: arr[1] } } }
    when :gte
      { range: { field => { gte: arr[1] } } }
    when :lt
      { range: { field => { lt: arr[1] } } }
    when :lte
      { range: { field => { lte: arr[1] } } }
    when :in
      return if arr[1].is_a?(Array) && arr[1].any?(&:nil?) # malformed input

      { terms: { field => arr[1] } }
    when :between
      return if arr[1].nil? || arr[2].nil? # malformed input

      { range: { field => { gte: arr[1], lte: arr[2] } } }
    end
  end

  def add_array_range_relation(key, index_field)
    if q[key]
      relations = q[key].map { |x| range_relation(x, index_field) }
      @has_invalid_input = true if relations.any?(&:nil?)
      must.concat(relations.compact)
    end

    if q[:"#{key}_must_not"]
      relations = q[:"#{key}_must_not"].map { |x| range_relation(x, index_field) }
      @has_invalid_input = true if relations.any?(&:nil?)
      must_not.concat(relations.compact)
    end

    if q[:"#{key}_should"]
      relations = q[:"#{key}_should"].map { |x| range_relation(x, index_field) }
      @has_invalid_input = true if relations.any?(&:nil?)
      should.concat(relations.compact)
    end
  end

  def add_array_relation(key, index_field, any_none_key: nil, action: :term)
    if q[key]
      must.concat(q[key].map { |x| { action => { index_field => x } } })
    end

    if q[:"#{key}_must_not"]
      must_not.concat(q[:"#{key}_must_not"].map { |x| { action => { index_field => x } } })
    end

    if q[:"#{key}_should"]
      should.concat(q[:"#{key}_should"].map { |x| { action => { index_field => x } } })
    end

    if q[any_none_key] == "any"
      must.push({ exists: { field: index_field } })
    elsif q[any_none_key] == "none"
      must_not.push({ exists: { field: index_field } })
    end

    if q[:"#{any_none_key}_should"] == "any"
      should.push({ exists: { field: index_field } })
    elsif q[:"#{any_none_key}_should"] == "none"
      should.push(match_none({ exists: { field: index_field } }))
    end
  end

  def add_boolean_match(key, index_field)
    return if q[key].blank?
    if q[key].to_s.truthy?
      must.push({ term: { index_field => true } })
    elsif q[key].to_s.falsy?
      must.push({ term: { index_field => false } })
    else
      @has_invalid_input = true
    end
  end

  def add_range_relation(key, index_field, type: :integer)
    if q[key].present?
      relation = range_relation(ParseValue.range(q[key], type), index_field)
      must.push(relation) if relation.present?
    end
  end

  def add_text_match(key, index_field)
    value = q[key]
    return if value.blank?
    must.push(match: { index_field => value })
  end

  def apply_basic_order(key: :order)
    case q[key]
    when "id_asc"
      order.push({ id: { order: "asc" } })
    when "id_desc"
      order.push({ id: { order: "desc" } })
    else
      apply_default_order
    end
  end

  def apply_default_order
    order.push({ id: { order: "desc" } })
  end
end
