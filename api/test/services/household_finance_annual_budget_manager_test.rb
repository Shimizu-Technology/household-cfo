require "test_helper"

class HouseholdFinanceAnnualBudgetManagerTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  test "annual outlook identifies a future expense spike and its expected sinking-fund driver" do
    travel_to Date.new(2026, 7, 12) do
      household = create_household
      household.income_sources.create!(label: "Primary", source_type: "job", amount_cents: 500_000, cadence: "monthly")
      household.expense_items.create!(label: "Fixed essentials", stack_key: "non_discretionary", amount_cents: 100_000, cadence: "monthly")
      manager = HouseholdFinance::AnnualBudgetManager.new(household, year: 2026)
      category = manager.create_category!(name: "Holiday travel", stack_key: "sinking_expected", monthly_amount: 0)
      december = manager.ensure_plan!.budget_periods.find_by!(starts_on: Date.new(2026, 12, 1))
      allocation = BudgetAllocation.find_by!(budget_category: category, budget_period: december)
      manager.update_allocation!(allocation, 3_000)

      plan = manager.plan_data
      outlook = plan.fetch(:annual_outlook)

      assert_equal 1_000, outlook.fetch(:typical_monthly_outflow)
      assert_equal [ "Dec" ], outlook.fetch(:upcoming_spikes).map { |month| month.fetch(:label) }
      assert_equal 3_000, outlook.fetch(:upcoming_spikes).first.fetch(:amount_above_typical)
      assert_equal "Dec", outlook.fetch(:next_irregular_month).fetch(:label)
      assert_equal [ { name: "Holiday travel", amount: 3_000.0 } ], outlook.fetch(:next_irregular_month).fetch(:expected_contributors)
    end
  end

  test "annual outlook reconciles editable categories with required debt minimums" do
    travel_to Date.new(2026, 1, 15) do
      household = create_household
      household.income_sources.create!(label: "Primary", source_type: "job", amount_cents: 720_000, cadence: "monthly")
      household.expense_items.create!(label: "Fixed essentials", stack_key: "non_discretionary", amount_cents: 310_000, cadence: "monthly")
      household.expense_items.create!(label: "Flexible spending", stack_key: "discretionary", amount_cents: 120_000, cadence: "monthly")
      household.debts.create!(label: "Visa", debt_type: "credit_card", balance_cents: 500_000, minimum_payment_cents: 17_500)

      plan = HouseholdFinance::AnnualBudgetManager.new(household, year: 2026).plan_data
      january = plan.fetch(:annual_outlook).fetch(:months).first

      assert_equal 175, plan.fetch(:monthly_debt_minimums)
      assert_equal 4_300, january.fetch(:category_plan)
      assert_equal 175, january.fetch(:debt_minimums)
      assert_equal 4_475, january.fetch(:planned_outflow)
      assert_equal 2_725, january.fetch(:baseline_surplus)
    end
  end

  test "setup-sourced allocations stay frozen after their budget month has passed" do
    travel_to Date.new(2026, 8, 25) do
      household = create_household
      expense = household.expense_items.create!(
        label: "Fixed essentials",
        stack_key: "non_discretionary",
        amount_cents: 100_000,
        cadence: "monthly"
      )
      manager = HouseholdFinance::AnnualBudgetManager.new(household, year: 2026)
      manager.plan_data

      expense.update!(amount_cents: 125_000)
      refreshed = HouseholdFinance::AnnualBudgetManager.new(household, year: 2026).plan_data
      row = refreshed.fetch(:rows).find { |candidate| candidate.fetch(:name) == "Fixed essentials" }

      assert_equal [ 1_000.0 ] * 7, row.fetch(:months).first(7).pluck(:planned)
      assert_equal [ 1_250.0 ] * 5, row.fetch(:months).last(5).pluck(:planned)
    end
  end

  test "annual rows and outlook add penny values without floating-point drift" do
    household = create_household
    household.income_sources.create!(label: "Primary", source_type: "job", amount_cents: 100, cadence: "monthly")
    household.expense_items.create!(label: "First penny plan", stack_key: "discretionary", amount_cents: 10, cadence: "monthly")
    household.expense_items.create!(label: "Second penny plan", stack_key: "discretionary", amount_cents: 20, cadence: "monthly")

    plan = HouseholdFinance::AnnualBudgetManager.new(household, year: Date.current.year).plan_data
    january = plan.fetch(:annual_outlook).fetch(:months).first

    assert_equal 0.3, january.fetch(:category_plan)
    assert_equal 0.3, january.fetch(:planned_outflow)
    assert_equal 0.7, january.fetch(:baseline_surplus)
    assert_equal [ 1.2, 2.4 ], plan.fetch(:rows).pluck(:planned_total).sort
  end

  test "annual cadence amounts reconcile exactly across all twelve budget months" do
    travel_to Date.new(2026, 1, 15) do
      household = create_household
      household.income_sources.create!(label: "Annual stipend", source_type: "job", amount_cents: 10_000, cadence: "annual")
      household.expense_items.create!(label: "Annual fee", stack_key: "sinking_expected", amount_cents: 10_000, cadence: "annual")

      plan = HouseholdFinance::AnnualBudgetManager.new(household, year: Date.current.year).plan_data
      row = plan.fetch(:rows).find { |candidate| candidate.fetch(:name) == "Annual fee" }
      january = plan.fetch(:months).first
      workspace = HouseholdFinance::DataPresenter.new(household).app_data

      assert_equal 100.0, plan.fetch(:monthly_income).values.sum
      assert_equal 100.0, row.fetch(:planned_total)
      assert_equal 100.0, row.fetch(:months).sum { |month| month.fetch(:planned) }
      assert_equal 8.34, plan.fetch(:monthly_income).fetch(january.fetch(:id))
      assert_equal 8.34, workspace.dig(:dashboard, :summary, :monthly_income)
      assert_equal 8.34, workspace.dig(:workspace, :setup_values, :primary_income)
      assert_equal 8.34, workspace.dig(:workspace, :setup_values, :expected_sinking_fund)
      assert_equal 8.34, workspace.dig(:profile, :sections).find { |section| section.fetch(:label) == "Expenses" }.fetch(:items).first.fetch(:amount)
    end
  end

  test "plan data keeps pending transaction drafts visible across budget years" do
    household = create_household
    household.transaction_drafts.create!(
      occurred_on: Date.new(2026, 7, 1),
      merchant: "Current Cafe",
      total_amount_cents: 1_100,
      source_type: "manual_chat",
      status: "pending",
      raw_input: "I spent $11 at Current Cafe"
    )
    prior_draft = household.transaction_drafts.create!(
      occurred_on: Date.new(2025, 7, 1),
      merchant: "Prior Cafe",
      total_amount_cents: 1_200,
      source_type: "manual_chat",
      status: "pending",
      raw_input: "I spent $12 at Prior Cafe"
    )

    prior_manager = HouseholdFinance::AnnualBudgetManager.new(household, year: 2025)
    category = prior_manager.create_category!(name: "Cafe", stack_key: "discretionary", monthly_amount: 20)
    transaction = household.household_transactions.create!(
      budget_period: prior_manager.current_period_for(prior_draft.occurred_on),
      occurred_on: prior_draft.occurred_on, merchant: prior_draft.merchant,
      total_amount_cents: 1_200, source_type: "manual_ui", status: "confirmed"
    )
    transaction.transaction_splits.create!(budget_category: category, amount_cents: 1_200)
    match = prior_draft.transaction_draft_matches.create!(household_transaction: transaction, confidence: 0.99, status: "proposed", match_reason: "same purchase")

    current_plan = HouseholdFinance::AnnualBudgetManager.new(household, year: 2026).plan_data
    prior_plan = HouseholdFinance::AnnualBudgetManager.new(household, year: 2025).plan_data

    assert_equal [ "Prior Cafe", "Current Cafe" ], current_plan.fetch(:pending_transaction_drafts).map { |draft| draft.fetch(:merchant) }
    assert_equal [ "Prior Cafe", "Current Cafe" ], prior_plan.fetch(:pending_transaction_drafts).map { |draft| draft.fetch(:merchant) }
    prior_in_current = current_plan.fetch(:pending_transaction_drafts).find { |draft| draft.fetch(:id) == prior_draft.id }
    assert_equal match.id, prior_in_current.fetch(:matches).first.fetch(:id)
    assert_equal "proposed", prior_in_current.fetch(:matches).first.fetch(:status)
    assert_equal 2, current_plan.fetch(:pending_transaction_drafts_meta).fetch(:total_count)
  end

  test "plan data discloses when the pending transaction queue is capped" do
    household = create_household
    timestamp = Time.current
    TransactionDraft.insert_all!(
      501.times.map do |index|
        {
          household_id: household.id,
          occurred_on: Date.new(2026, 7, 1),
          merchant: "Queue Merchant #{index}",
          total_amount_cents: 100 + index,
          source_type: index.even? ? "receipt" : "manual_chat",
          status: "pending",
          raw_input: "Queue fixture #{index}",
          created_at: timestamp + index.seconds,
          updated_at: timestamp + index.seconds
        }
      end
    )

    plan = HouseholdFinance::AnnualBudgetManager.new(household, year: 2026).plan_data

    assert_equal 500, plan.fetch(:pending_transaction_drafts).length
    assert_equal(
      { total_count: 501, returned_count: 500, limit: 500, truncated: true },
      plan.fetch(:pending_transaction_drafts_meta)
    )
    assert_equal "Queue Merchant 500", plan.fetch(:pending_transaction_drafts).first.fetch(:merchant)
  end

  test "household reviews stay visible across budget years while plan-specific reviews stay scoped" do
    household = create_household
    user = household.created_by_user
    household_review = household.mia_action_drafts.create!(
      requested_by_user: user,
      draft_type: "household_setup",
      status: "pending",
      year: 2026,
      title: "Update emergency fund",
      summary: "Review the approved household value."
    )
    household.mia_action_drafts.create!(
      requested_by_user: user,
      draft_type: "budget_edit",
      status: "pending",
      year: 2026,
      title: "Update the 2026 plan",
      summary: "Review the budget value."
    )
    household.mia_action_drafts.create!(
      requested_by_user: user,
      draft_type: "income_schedule",
      status: "pending",
      year: 2026,
      title: "Update 2026 income",
      summary: "Review the income schedule."
    )

    plan = HouseholdFinance::AnnualBudgetManager.new(household, year: 2027).plan_data

    assert_equal [ household_review.id ], plan.fetch(:pending_mia_action_drafts).map { |draft| draft.fetch(:id) }
  end

  test "plan data returns more than twenty pending statement drafts for paginated review" do
    household = create_household
    25.times do |index|
      household.transaction_drafts.create!(
        occurred_on: Date.new(2026, 7, (index % 28) + 1),
        merchant: "Statement Merchant #{index + 1}",
        total_amount_cents: (index + 1) * 100,
        source_type: "statement",
        status: "pending",
        raw_input: "Statement row #{index + 1}"
      )
    end

    plan = HouseholdFinance::AnnualBudgetManager.new(household, year: 2026).plan_data

    assert_equal 25, plan.fetch(:pending_transaction_drafts).length
    assert_equal "Statement Merchant 25", plan.fetch(:pending_transaction_drafts).first.fetch(:merchant)
  end

  test "plan data keeps year-independent action plans visible in other budget years" do
    household = create_household
    user = household.created_by_user
    account_plan = household.mia_action_drafts.create!(
      requested_by_user: user, draft_type: "action_plan", status: "pending", year: 2026,
      title: "Update account and goal", summary: "Review household records"
    )
    account_plan.mia_action_items.create!(
      position: 0, action_type: "update_account", operation_key: "account.record.update", operation_version: 1,
      prepared_operation: { "operation_key" => "account.record.update" }, prepared_operation_fingerprint: "account-plan",
      label: "Update checking", payload: {}, before_snapshot: {}, after_snapshot: {}
    )
    budget_plan = household.mia_action_drafts.create!(
      requested_by_user: user, draft_type: "action_plan", status: "pending", year: 2026,
      title: "Update budget", summary: "Review a 2026 budget change"
    )
    budget_plan.mia_action_items.create!(
      position: 0, action_type: "update_allocation", operation_key: "budget.allocation.set", operation_version: 1,
      prepared_operation: { "operation_key" => "budget.allocation.set" }, prepared_operation_fingerprint: "budget-plan",
      label: "Update dining", payload: {}, before_snapshot: {}, after_snapshot: {}
    )

    ids = HouseholdFinance::AnnualBudgetManager.new(household, year: 2027).plan_data
      .fetch(:pending_mia_action_drafts).pluck(:id)

    assert_includes ids, account_plan.id
    refute_includes ids, budget_plan.id
  end

  test "budget allocation upsert recovers from uniqueness races" do
    household = create_household
    manager = HouseholdFinance::AnnualBudgetManager.new(household)
    budget_year = manager.ensure_plan!
    period = budget_year.budget_periods.order(:starts_on).first
    category = household.budget_categories.create!(name: "Race Category", stack_key: "discretionary", sort_order: 1)
    allocation = BudgetAllocation.create!(budget_period: period, budget_category: category, planned_amount_cents: 100, source: "manual")
    original_find_or_initialize_by = BudgetAllocation.method(:find_or_initialize_by)
    calls = 0

    BudgetAllocation.define_singleton_method(:find_or_initialize_by) do |*args, **kwargs|
      calls += 1
      raise ActiveRecord::RecordNotUnique, "simulated allocation race" if calls == 1

      original_find_or_initialize_by.call(*args, **kwargs)
    end

    manager.send(:upsert_budget_allocation!, period, category, 12_345, "manual")

    assert_equal 12_345, allocation.reload.planned_amount_cents
  ensure
    if defined?(original_find_or_initialize_by) && original_find_or_initialize_by
      BudgetAllocation.define_singleton_method(:find_or_initialize_by) do |*args, **kwargs|
        original_find_or_initialize_by.call(*args, **kwargs)
      end
    end
  end

  test "current period heals a missing period from a memoized manager" do
    household = create_household
    manager = HouseholdFinance::AnnualBudgetManager.new(household, year: 2026)
    budget_year = manager.ensure_plan!
    july = budget_year.budget_periods.find_by!(starts_on: Date.new(2026, 7, 1))
    july.destroy!

    repaired = manager.current_period_for(Date.new(2026, 7, 15))

    assert_equal Date.new(2026, 7, 1), repaired.starts_on
    assert_equal Date.new(2026, 7, 31), repaired.ends_on
  end

  test "plan data degrades gracefully when a memoized manager sees a missing allocation" do
    household = create_household
    household.expense_items.create!(label: "Dining out", stack_key: "discretionary", amount_cents: 25_000, cadence: "monthly")
    manager = HouseholdFinance::AnnualBudgetManager.new(household)
    plan = manager.plan_data
    row = plan.fetch(:rows).find { |candidate| candidate.fetch(:name) == "Dining out" }
    first_month = row.fetch(:months).first

    BudgetAllocation.find(first_month.fetch(:allocation_id)).destroy!

    repaired_plan = manager.plan_data
    repaired_row = repaired_plan.fetch(:rows).find { |candidate| candidate.fetch(:name) == "Dining out" }
    repaired_month = repaired_row.fetch(:months).find { |month| month.fetch(:period_id) == first_month.fetch(:period_id) }

    assert_equal 12, repaired_row.fetch(:months).length
    assert_nil repaired_month.fetch(:allocation_id)
    assert_equal true, repaired_month.fetch(:allocation_missing)
    assert_equal 0, repaired_month.fetch(:planned)
  end

  test "archived actual history without allocations does not emit missing allocation warnings" do
    household = create_household
    manager = HouseholdFinance::AnnualBudgetManager.new(household, year: 2026)
    period = manager.current_period_for(Date.new(2026, 7, 15))
    category = household.budget_categories.create!(name: "Archived History", stack_key: "discretionary", active: false, sort_order: 1)
    transaction = household.household_transactions.create!(
      budget_period: period,
      occurred_on: Date.new(2026, 7, 15),
      merchant: "Legacy Cafe",
      total_amount_cents: 1_200,
      source_type: "manual_ui",
      status: "confirmed"
    )
    transaction.transaction_splits.create!(budget_category: category, amount_cents: 1_200)
    fake_logger = Class.new do
      attr_reader :warnings

      def initialize
        @warnings = []
      end

      def warn(message)
        @warnings << message
      end

      def method_missing(*)
        nil
      end

      def respond_to_missing?(*alt)
        true
      end
    end.new
    original_logger = Rails.logger
    Rails.logger = fake_logger

    plan = manager.plan_data

    assert_empty fake_logger.warnings
    archived_row = plan.fetch(:rows).find { |row| row.fetch(:name) == "Archived History" }
    assert_equal false, archived_row.fetch(:active)
    assert_equal 12, archived_row.fetch(:actual_total)
  ensure
    Rails.logger = original_logger if defined?(original_logger) && original_logger
  end

  test "read only plan preserves approved cents income dates and the December spike without locks or writes" do
    travel_to Date.new(2026, 10, 15) do
      household = create_household
      income = household.income_sources.create!(label: "Pay", source_type: "job", amount_cents: 500_001, cadence: "monthly", starts_on: Date.new(2026, 1, 1))
      income.income_schedule_entries.create!(entry_type: "recurring_change", amount_cents: 550_003, cadence: "monthly", effective_on: Date.new(2026, 11, 1))
      manager = HouseholdFinance::AnnualBudgetManager.new(household, year: 2026)
      category = manager.create_category!(name: "Holiday", stack_key: "sinking_expected", monthly_amount: 0)
      december = manager.ensure_plan!.budget_periods.find_by!(starts_on: Date.new(2026, 12, 1))
      manager.update_allocation!(BudgetAllocation.find_by!(budget_category: category, budget_period: december), "1800.01")
      expected = manager.plan_data
      sql = []
      subscriber = ->(_name, _start, _finish, _id, payload) { sql << payload[:sql] unless payload[:name] == "SCHEMA" }
      actual = nil
      ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
        actual = HouseholdFinance::AnnualBudgetManager.new(household, year: 2026).read_only_plan_data
      end
      assert_equal expected, actual
      assert_equal 5000.01, actual[:monthly_income].values[9]
      assert_equal 5500.03, actual[:monthly_income].values[10]
      assert_equal "Dec", actual.dig(:annual_outlook, :next_irregular_month, :label)
      assert_equal 1800.01, actual.dig(:annual_outlook, :next_irregular_month, :category_plan)
      assert_equal 1, sql.count { |statement| statement.match?(/SELECT.*FROM "budget_periods"/) }
      refute sql.any? { |statement| statement.match?(/FOR UPDATE|\A\s*(?:INSERT|UPDATE|DELETE)\b/i) }, sql.join("\n")
    end
  end

  test "missing plan preview is read only and explicit initialization is idempotent" do
    travel_to Date.new(2026, 11, 15) do
      household = create_household
      household.income_sources.create!(label: "Pay", source_type: "job", amount_cents: 123_456, cadence: "monthly")
      manager = HouseholdFinance::AnnualBudgetManager.new(household)
      assert_no_difference([ "BudgetYear.count", "BudgetPeriod.count", "BudgetAllocation.count" ]) do
        preview = manager.read_only_plan_data
        assert_equal false, preview[:plan_available]
        assert_equal 12, preview[:months].length
        assert_equal [ nil, 1234.56 ], preview[:monthly_income].values.uniq
      end
      first = HouseholdFinance::AnnualBudgetManager.new(household).ensure_plan!
      assert_no_difference([ "BudgetYear.count", "BudgetPeriod.count", "BudgetAllocation.count" ]) do
        assert_equal first.id, HouseholdFinance::AnnualBudgetManager.new(household).ensure_plan!.id
      end
      assert_equal true, HouseholdFinance::AnnualBudgetManager.new(household).read_only_plan_data[:plan_available]
    end
  end

  test "incomplete read only plan keeps saved actuals manual allocations and pending reviews visible" do
    household = create_household
    household.expense_items.create!(label: "Food", stack_key: "discretionary", amount_cents: 10_000, cadence: "monthly")
    manager = HouseholdFinance::AnnualBudgetManager.new(household)
    year = manager.ensure_plan!
    january = year.budget_periods.find_by!(starts_on: Date.new(Date.current.year, 1, 1))
    category = household.budget_categories.find_by!(name: "Food")
    BudgetAllocation.find_by!(budget_category: category, budget_period: january).update!(planned_amount_cents: 12_345, source: "manual")
    transaction = household.household_transactions.create!(budget_period: january, occurred_on: january.starts_on, merchant: "Market", total_amount_cents: 1234, source_type: "manual_ui", status: "confirmed")
    transaction.transaction_splits.create!(budget_category: category, amount_cents: 1234)
    draft = household.transaction_drafts.create!(occurred_on: january.starts_on, merchant: "Pending Market", total_amount_cents: 2345, source_type: "manual_ui", status: "pending")
    year.budget_periods.find_by!(starts_on: Date.new(Date.current.year, 12, 1)).destroy!
    assert_no_difference([ "BudgetPeriod.count", "BudgetAllocation.count" ]) do
      plan = HouseholdFinance::AnnualBudgetManager.new(household).read_only_plan_data
      assert_equal false, plan[:plan_available]
      assert_equal 12, plan[:months].size
      row = plan[:rows].find { |item| item[:id] == category.id }
      assert_equal 123.45, row[:months].first[:planned]
      assert_equal 12.34, row[:months].first[:actual]
      assert_equal 12.34, row[:actual_total]
      assert_equal [ draft.id ], plan[:pending_transaction_drafts].pluck(:id)
      assert_equal [ transaction.id ], plan[:recent_transactions].pluck(:id)
    end
  end

  test "plan creation falls back to the unique persisted row without aborting its transaction" do
    household = create_household
    manager = HouseholdFinance::AnnualBudgetManager.new(household)
    year = manager.ensure_plan!
    period = year.budget_periods.first
    scope = year.budget_periods
    original = scope.method(:create!)
    # A real duplicate INSERT (validations skipped, as when a concurrent writer
    # commits first) makes PostgreSQL reject the row. Only the savepoint keeps
    # the caller's transaction usable for the fallback read.
    scope.define_singleton_method(:create!) { |attributes| scope.new(attributes).save!(validate: false) }
    existing = ApplicationRecord.transaction do
      manager.send(:create_plan_record!, scope, { starts_on: period.starts_on }, ends_on: period.ends_on, status: "open")
    end
    assert_equal period.id, existing.id
    assert_equal 12, BudgetPeriod.where(budget_year: year).count
  ensure
    scope&.define_singleton_method(:create!, original) if original
  end

  test "plan creation falls back only for a uniqueness validation race" do
    household = create_household
    manager = HouseholdFinance::AnnualBudgetManager.new(household)
    year = manager.ensure_plan!
    period = year.budget_periods.first
    scope = year.budget_periods
    original = scope.method(:create!)
    taken = BudgetPeriod.new(starts_on: period.starts_on).tap { |record| record.errors.add(:starts_on, :taken) }
    scope.define_singleton_method(:create!) { |_attributes| raise ActiveRecord::RecordInvalid, taken }
    assert_equal period.id, manager.send(:create_plan_record!, scope, { starts_on: period.starts_on }, ends_on: period.ends_on, status: "open").id

    invalid = BudgetPeriod.new(starts_on: period.starts_on).tap { |record| record.errors.add(:ends_on, :blank) }
    scope.define_singleton_method(:create!) { |_attributes| raise ActiveRecord::RecordInvalid, invalid }
    assert_raises(ActiveRecord::RecordInvalid) do
      manager.send(:create_plan_record!, scope, { starts_on: period.starts_on }, ends_on: nil, status: "open")
    end
  ensure
    scope&.define_singleton_method(:create!, original) if original
  end

  private

  def create_household
    user = User.create!(
      clerk_id: "clerk_#{SecureRandom.hex(6)}",
      email: "#{SecureRandom.hex(6)}@example.com",
      role: "participant",
      invitation_status: "accepted"
    )
    Household.create!(
      created_by_user: user,
      name: "Test household",
      primary_goal: "Build a clear monthly money rhythm."
    ).tap do |household|
      household.household_memberships.create!(user: user, role: "owner")
    end
  end
end
